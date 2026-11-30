import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inksync/src/library/page_bookmarks.dart';
import 'package:inksync/src/model/ink_document.dart';
import 'package:inksync/src/model/notebook_library.dart';
import 'package:inksync/src/search/notebook_search_service.dart';
import 'package:inksync/src/storage/notebook_storage.dart';
import 'package:inksync/src/sync/notebook_snapshot_merge.dart';

void main() {
  late Directory directory;
  late NotebookStorage storage;
  late InkNotebook notebook;

  setUp(() async {
    directory =
        await Directory.systemTemp.createTemp('inksync-bookmarks-test-');
    storage =
        NotebookStorage(documentsDirectoryProvider: () async => directory);
    notebook = (await storage.loadLibrary()).notebooks.single;
  });

  tearDown(() async {
    for (int attempt = 0; attempt < 10; attempt++) {
      try {
        if (await directory.exists()) await directory.delete(recursive: true);
        break;
      } on FileSystemException {
        if (attempt == 9) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }
  });

  test('bibliotecas antigas abrem sem favoritos', () {
    final Map<String, Object> legacy = notebook.pages.single.toJson()
      ..remove('isFavorite')
      ..remove('bookmarkLabel')
      ..remove('bookmarkUpdatedAt');
    final InkPageSummary page = InkPageSummary.fromJson(legacy);
    expect(page.isFavorite, isFalse);
    expect(page.bookmarkLabel, isEmpty);
    expect(page.bookmarkUpdatedAt, isNull);
  });

  test('salva, renomeia e remove favorito sem alterar o conteúdo', () async {
    final InkPageSummary original = notebook.pages.single;
    final String content = (await storage.loadPage(original.id)).encode();
    await storage.setPageBookmark(notebook.id, original.id,
        isFavorite: true, label: '  Revisar  ');
    final NotebookStorage reopened =
        NotebookStorage(documentsDirectoryProvider: () async => directory);
    InkPageSummary page =
        (await reopened.loadLibrary()).notebooks.single.pages.single;
    expect(page.isFavorite, isTrue);
    expect(page.bookmarkLabel, 'Revisar');
    expect(page.updatedAt, original.updatedAt);
    expect(page.title, original.title);
    final DateTime markedAt = page.bookmarkUpdatedAt!;

    await storage.setPageBookmark(notebook.id, page.id,
        isFavorite: true, label: 'Exercícios');
    final NotebookSnapshot snapshot = normalizeNotebookSnapshot(
        NotebookSnapshot.decode(await storage.exportSnapshot()));
    expect(snapshot.library.notebooks.single.pages.single.bookmarkLabel,
        'Exercícios');
    await storage.setPageBookmark(notebook.id, page.id, isFavorite: false);
    page = (await storage.loadLibrary()).notebooks.single.pages.single;
    expect(page.isFavorite, isFalse);
    expect(page.bookmarkLabel, isEmpty);
    expect(page.bookmarkUpdatedAt!.isAfter(markedAt), isTrue);
    expect((await storage.loadPage(page.id)).encode(), content);
  });

  test('gravação simultânea de conteúdo não apaga favorito', () async {
    final String id = notebook.pages.single.id;
    await Future.wait<void>(<Future<void>>[
      storage.savePage(
          notebook.id,
          InkDocument(
            id: id,
            title: 'Anotações novas',
            strokes: const <InkStroke>[],
            plainText: 'Texto novo',
            updatedAt: DateTime.now().toUtc(),
          )),
      storage.setPageBookmark(notebook.id, id,
          isFavorite: true, label: 'Revisar'),
    ]);
    final InkPageSummary page =
        (await storage.loadLibrary()).notebooks.single.pages.single;
    expect(page.isFavorite, isTrue);
    expect(page.bookmarkLabel, 'Revisar');
    expect(page.title, 'Anotações novas');
    expect((await storage.loadPage(id)).plainText, 'Texto novo');
  });

  test(
      'marcadores de páginas diferentes não se apagam em gravações simultâneas',
      () async {
    final InkPageSummary second = await storage.createPage(notebook.id);
    await Future.wait<void>(<Future<void>>[
      storage.setPageBookmark(notebook.id, notebook.pages.single.id,
          isFavorite: true, label: 'Primeiro'),
      storage.setPageBookmark(notebook.id, second.id,
          isFavorite: true, label: 'Segundo'),
    ]);
    final pages = (await storage.loadLibrary()).notebooks.single.pages;
    expect(pages.where((page) => page.isFavorite), hasLength(2));
    expect(pages.map((page) => page.bookmarkLabel).toSet(),
        {'Primeiro', 'Segundo'});
  });

  test('excluir página remove o favorito sem recriar a página', () async {
    final String id = notebook.pages.single.id;
    await storage.setPageBookmark(notebook.id, id,
        isFavorite: true, label: 'Revisar');
    await storage.deletePage(notebook.id, id);
    final pages = (await storage.loadLibrary()).notebooks.single.pages;
    expect(pages.any((page) => page.id == id || page.isFavorite), isFalse);
    await expectLater(
        storage.setPageBookmark(notebook.id, id, isFavorite: true),
        throwsStateError);
  });

  test('pesquisa geral encontra o nome do marcador', () async {
    await storage.setPageBookmark(notebook.id, notebook.pages.single.id,
        isFavorite: true, label: 'Revisão de anatomia');
    final index =
        await NotebookSearchIndex.build(storage, await storage.loadLibrary());
    expect(index.search('revisao').single.pageId, notebook.pages.single.id);
  });

  test('mescla favorito e conteúdo editados em aparelhos diferentes', () {
    final DateTime time = DateTime.utc(2026, 10, 10);
    final base = _snapshot(time);
    final local = _snapshot(time,
        favorite: true,
        label: 'Capítulo 3',
        bookmarkTime: time.add(const Duration(hours: 1)));
    final cloud = _snapshot(time,
        text: 'Anotação do Windows',
        contentTime: time.add(const Duration(hours: 2)));
    for (final merged in [
      mergeNotebookSnapshots(base: base, local: local, cloud: cloud),
      mergeNotebookSnapshots(base: base, local: cloud, cloud: local),
    ]) {
      final page = merged.library.notebooks.single.pages.single;
      expect(page.isFavorite, isTrue);
      expect(page.bookmarkLabel, 'Capítulo 3');
      expect(merged.pages['page-main']!.plainText, 'Anotação do Windows');
    }
  });

  test(
      'remoção de favorito vence marcador antigo e edições mais recentes do texto',
      () {
    final DateTime time = DateTime.utc(2026, 10, 10);
    final base =
        _snapshot(time, favorite: true, label: 'Revisar', bookmarkTime: time);
    final local =
        _snapshot(time, bookmarkTime: time.add(const Duration(hours: 1)));
    final cloud = _snapshot(time,
        favorite: true,
        label: 'Revisar',
        bookmarkTime: time,
        text: 'Editado depois',
        contentTime: time.add(const Duration(hours: 2)));
    final merged =
        mergeNotebookSnapshots(base: base, local: local, cloud: cloud);
    expect(merged.library.notebooks.single.pages.single.isFavorite, isFalse);
    expect(merged.library.notebooks.single.pages.single.bookmarkLabel, isEmpty);
    expect(merged.pages['page-main']!.plainText, 'Editado depois');
    final repeated =
        mergeNotebookSnapshots(base: base, local: cloud, cloud: merged);
    expect(repeated.library.notebooks.single.pages.single.isFavorite, isFalse);
  });

  test('empate de marcadores converge e prioriza remoção', () {
    final DateTime time = DateTime.utc(2026, 10, 10);
    final a = _snapshot(time, favorite: true, label: 'A', bookmarkTime: time);
    final b = _snapshot(time, favorite: true, label: 'B', bookmarkTime: time);
    final first = mergeNotebookSnapshots(local: a, cloud: b);
    final second = mergeNotebookSnapshots(local: b, cloud: a);
    expect(first.library.notebooks.single.pages.single.bookmarkLabel, 'B');
    expect(second.library.notebooks.single.pages.single.bookmarkLabel, 'B');
    final removed = _snapshot(time, bookmarkTime: time);
    for (final merged in [
      mergeNotebookSnapshots(local: a, cloud: removed),
      mergeNotebookSnapshots(local: removed, cloud: a),
    ]) {
      expect(merged.library.notebooks.single.pages.single.isFavorite, isFalse);
    }
  });

  test('marcar depois da exclusão em outro aparelho não ressuscita a página',
      () {
    final DateTime time = DateTime.utc(2026, 10, 10);
    final base = _snapshot(time);
    final marked = _snapshot(time,
        favorite: true,
        label: 'Revisar',
        bookmarkTime: time.add(const Duration(hours: 2)));
    final deleted = NotebookSnapshot(
      library: InkLibrary(notebooks: [
        base.library.notebooks.single.copyWith(
          pages: [],
          updatedAt: time.add(const Duration(hours: 1)),
        )
      ], updatedAt: time.add(const Duration(hours: 1))),
      pages: {},
      deletedPageIds: {'page-main'},
      deletedPageTimes: {'page-main': time.add(const Duration(hours: 1))},
    );
    final merged =
        mergeNotebookSnapshots(base: base, local: marked, cloud: deleted);
    expect(merged.library.notebooks.single.pages, isEmpty);
    expect(merged.pages, isEmpty);
  });

  test('favorito não restaura caderno excluído em outro aparelho', () {
    final DateTime time = DateTime.utc(2026, 10, 10);
    final base = _snapshot(time);
    final marked = _snapshot(time,
        favorite: true,
        label: 'Revisar',
        bookmarkTime: time.add(const Duration(hours: 2)));
    final deleted = NotebookSnapshot(
      library: InkLibrary(
          notebooks: [], updatedAt: time.add(const Duration(hours: 1))),
      pages: {},
      deletedNotebookIds: {'notebook-main'},
    );
    for (final merged in [
      mergeNotebookSnapshots(base: base, local: marked, cloud: deleted),
      mergeNotebookSnapshots(base: base, local: deleted, cloud: marked),
    ]) {
      expect(merged.library.notebooks, isEmpty);
      expect(merged.pages, isEmpty);
    }
  });

  test('importação atrasada preserva a remoção local de favorito', () async {
    final String id = notebook.pages.single.id;
    await storage.setPageBookmark(notebook.id, id,
        isFavorite: true, label: 'Antigo');
    final String staleSnapshot = await storage.exportSnapshot();
    await storage.setPageBookmark(notebook.id, id, isFavorite: false);
    await storage.importSnapshot(staleSnapshot);
    final InkPageSummary page =
        (await storage.loadLibrary()).notebooks.single.pages.single;
    expect(page.isFavorite, isFalse);
    expect(page.bookmarkLabel, isEmpty);
  });

  testWidgets('estrela adiciona, edita, cancela e remove o marcador',
      (tester) async {
    int changes = 0;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: PageBookmarkButton(
      storage: storage,
      notebookId: notebook.id,
      pageId: notebook.pages.single.id,
      onChanged: () => changes++,
    ))));
    await _pumpUntil(
        tester,
        () =>
            tester.widget<IconButton>(find.byType(IconButton)).onPressed !=
            null);
    await tester.tap(find.byType(IconButton));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Revisar');
    await tester.tap(find.text('Salvar'));
    await _pumpUntil(
        tester,
        () =>
            changes == 1 &&
            find.byIcon(Icons.star_rounded).evaluate().isNotEmpty);
    expect(find.byIcon(Icons.star_rounded), findsOneWidget);

    await tester.tap(find.byType(IconButton));
    await tester.pumpAndSettle();
    expect(find.text('Revisar'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Capítulo 3');
    await tester.tap(find.text('Salvar'));
    await _pumpUntil(
        tester,
        () =>
            changes == 2 &&
            find
                .byTooltip('Editar favorito: Capítulo 3')
                .evaluate()
                .isNotEmpty);
    await tester.tap(find.byType(IconButton));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Não salvar');
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(changes, 2);

    await tester.tap(find.byType(IconButton));
    await tester.pumpAndSettle();
    expect(find.text('Capítulo 3'), findsOneWidget);
    await tester.tap(find.text('Remover favorito'));
    await _pumpUntil(
        tester,
        () =>
            changes == 3 &&
            find.byIcon(Icons.star_outline_rounded).evaluate().isNotEmpty);
    expect(tester.takeException(), isNull);
    await _disposeWidgets(tester);
  });

  testWidgets('favoritos reúne pastas e PDFs e retorna a página escolhida',
      (tester) async {
    late InkPageSummary folderPage;
    late InkPageSummary pdfPage;
    await tester.runAsync(() async {
      final folder = await storage.createFolder(notebook.id, 'Matérias');
      folderPage = await storage.createPage(notebook.id, folderId: folder.id);
      pdfPage = (await storage.createPdfPages(notebook.id, backgrounds: const [
        PdfPageBackground(
            assetId: 'pdf-bookmark-123',
            pageNumber: 3,
            pageWidth: 595,
            pageHeight: 842,
            sourceName: 'Livro.pdf'),
      ]))
          .single;
      await storage.setPageBookmark(notebook.id, folderPage.id,
          isFavorite: true, label: 'Exercícios');
      await storage.setPageBookmark(notebook.id, pdfPage.id,
          isFavorite: true, label: 'Capítulo 3');
    });
    FavoritePageLocation? selected;
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (context) => Scaffold(
                  body: TextButton(
                      onPressed: () async {
                        selected = await Navigator.of(context)
                            .push<FavoritePageLocation>(MaterialPageRoute(
                          builder: (_) => PageFavoritesScreen(
                              storage: storage,
                              onLocalChanged: () {},
                              onAutoSync: () async => null),
                        ));
                      },
                      child: const Text('Abrir favoritos')),
                ))));
    await tester.tap(find.text('Abrir favoritos'));
    await _pumpUntil(
        tester, () => find.text('Exercícios').evaluate().isNotEmpty);
    expect(find.text('Capítulo 3'), findsOneWidget);
    expect(find.textContaining('Matérias'), findsOneWidget);
    expect(find.byKey(ValueKey('favorite-${notebook.pages.single.id}')),
        findsNothing);
    await tester.enterText(find.byType(TextField), 'capítulo');
    await tester.pump();
    expect(find.text('Exercícios'), findsNothing);
    await tester.tap(find.text('Capítulo 3'));
    await tester.pumpAndSettle();
    expect(selected?.notebookId, notebook.id);
    expect(selected?.pageId, pdfPage.id);
    expect(tester.takeException(), isNull);
    await _disposeWidgets(tester);
  });

  testWidgets(
      'favoritos atualiza com importação e não mistura filtro de caderno',
      (tester) async {
    late InkNotebook other;
    await tester.runAsync(() async {
      other =
          await storage.createNotebook(title: 'Outro', colorValue: 0xFF6750A4);
      await storage.setPageBookmark(other.id, other.pages.single.id,
          isFavorite: true, label: 'Outro favorito');
    });
    await tester.pumpWidget(MaterialApp(
        home: PageFavoritesScreen(
      storage: storage,
      notebookId: notebook.id,
      onLocalChanged: () {},
      onAutoSync: () async => null,
    )));
    await _pumpUntil(tester,
        () => find.text('Nenhuma página favorita').evaluate().isNotEmpty);
    expect(find.text('Outro favorito'), findsNothing);
    await tester.runAsync(() async {
      final source = NotebookSnapshot.decode(await storage.exportSnapshot());
      final DateTime changedAt = DateTime.now().toUtc();
      final remote = NotebookSnapshot(
        library: InkLibrary(
            updatedAt: changedAt,
            notebooks: source.library.notebooks
                .map((entry) => entry.id != notebook.id
                    ? entry
                    : entry.copyWith(
                        pages: entry.pages
                            .map((page) => page.copyWith(
                                  isFavorite: true,
                                  bookmarkLabel: 'Meu favorito',
                                  bookmarkUpdatedAt: changedAt,
                                ))
                            .toList(),
                        updatedAt: changedAt,
                      ))
                .toList()),
        pages: source.pages,
      );
      await storage.importSnapshot(remote.encode());
    });
    await _pumpUntil(
        tester, () => find.text('Meu favorito').evaluate().isNotEmpty);
    expect(find.text('Outro favorito'), findsNothing);
    await tester.runAsync(
        () => storage.deletePage(notebook.id, notebook.pages.single.id));
    await _pumpUntil(tester,
        () => find.text('Nenhuma página favorita').evaluate().isNotEmpty);
    expect(tester.takeException(), isNull);
    await _disposeWidgets(tester);
  });

  testWidgets(
      'trocar a página ativa não muda o destino de um marcador em edição',
      (tester) async {
    final InkPageSummary second =
        (await tester.runAsync(() => storage.createPage(notebook.id)))!;
    final ValueNotifier<String> active =
        ValueNotifier<String>(notebook.pages.single.id);
    int changes = 0;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: ValueListenableBuilder<String>(
      valueListenable: active,
      builder: (_, pageId, __) => PageBookmarkButton(
        storage: storage,
        notebookId: notebook.id,
        pageId: pageId,
        onChanged: () => changes++,
      ),
    ))));
    await _pumpUntil(
        tester,
        () =>
            tester.widget<IconButton>(find.byType(IconButton)).onPressed !=
            null);
    await tester.tap(find.byType(IconButton));
    await tester.pumpAndSettle();
    active.value = second.id;
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'Primeira página');
    await tester.tap(find.text('Salvar'));
    await _pumpUntil(
        tester,
        () =>
            changes == 1 &&
            find.byIcon(Icons.star_outline_rounded).evaluate().isNotEmpty);
    final library = (await tester.runAsync(storage.loadLibrary))!;
    expect(library.notebooks.single.pages.first.isFavorite, isTrue);
    expect(library.notebooks.single.pages.last.isFavorite, isFalse);
    await _disposeWidgets(tester);
    active.dispose();
  });
}

Future<void> _pumpUntil(WidgetTester tester, bool Function() ready) async {
  for (int attempt = 0; attempt < 80; attempt++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 30));
    if (ready()) return;
  }
  expect(ready(), isTrue, reason: 'A interface não ficou pronta a tempo.');
}

Future<void> _disposeWidgets(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  // Complete native file reads started by change listeners before cleanup.
  for (int attempt = 0; attempt < 20; attempt++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 50));
  }
}

NotebookSnapshot _snapshot(
  DateTime time, {
  bool favorite = false,
  String label = '',
  DateTime? bookmarkTime,
  String text = '',
  DateTime? contentTime,
}) {
  final document = InkDocument(
      id: 'page-main',
      title: 'Página 1',
      strokes: const [],
      plainText: text,
      updatedAt: contentTime ?? time);
  final page = InkPageSummary(
      id: document.id,
      title: document.title,
      createdAt: time,
      updatedAt: document.updatedAt,
      isFavorite: favorite,
      bookmarkLabel: label,
      bookmarkUpdatedAt: bookmarkTime);
  return NotebookSnapshot(
      library: InkLibrary(notebooks: [
        InkNotebook(
          id: 'notebook-main',
          title: 'Caderno',
          colorValue: 0xFF6750A4,
          createdAt: time,
          updatedAt: contentTime ?? bookmarkTime ?? time,
          pages: [page],
        )
      ], updatedAt: contentTime ?? bookmarkTime ?? time),
      pages: {document.id: document});
}
