import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart' as rx;
import 'package:inksync/src/editor/reading_tools.dart';
import 'package:inksync/src/editor/notebook_ink_editor_screen.dart';
import 'package:inksync/src/editor/continuous_notebook_editor_screen.dart';
import 'package:inksync/src/model/ink_document.dart';
import 'package:inksync/src/model/workspace_record.dart';
import 'package:inksync/src/pdf/pdf_study_tools.dart';
import 'package:inksync/src/pdf/pdf_text_reader.dart';
import 'package:inksync/src/pdf/notebook_pdf_export_service.dart';
import 'package:inksync/src/sharing/shared_inbox.dart';
import 'package:inksync/src/storage/notebook_storage.dart';
import 'package:inksync/src/storage/offline_assets.dart';
import 'package:inksync/src/workspace/page_checklist.dart';
import 'package:inksync/src/search/notebook_search_service.dart';
import 'package:inksync/src/sync/notebook_snapshot_merge.dart';

Future<void> settleReadingIO(WidgetTester tester, [int count = 35]) async {
  for (var i = 0; i < count; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 30));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late NotebookStorage storage;
  setUpAll(() => rx.pdfrxInitialize(tmpPath: Directory.systemTemp.path));
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('inksync-reading-study-');
    storage =
        NotebookStorage(documentsDirectoryProvider: () async => directory);
  });
  tearDown(() async {
    debugDefaultTargetPlatformOverride = null;
    if (await directory.exists()) await directory.delete(recursive: true);
  });
  const background = PdfPageBackground(
      assetId: 'pdf-summary-test',
      pageNumber: 1,
      pageWidth: 600,
      pageHeight: 800,
      sourceName: 'Livro.pdf');
  WorkspaceRecord mark(String id, String text, int page, double y) =>
      WorkspaceRecord(
          id: id,
          kind: 'pdf-highlight',
          title: text,
          updatedAt: DateTime.now(),
          data: {
            'assetId': background.assetId,
            'pageNumber': page,
            'rects': [
              [0.1, y, .4, .05]
            ]
          });
  Future<List<WorkspaceRecord>> createChecklist() async {
    final n = (await storage.loadLibrary()).notebooks.single;
    final records = [
      WorkspaceRecord(
          id: 'list-test',
          kind: 'checklist',
          title: 'Plano de estudos',
          notebookId: n.id,
          pageId: n.pages.first.id,
          updatedAt: DateTime.now(),
          data: const {'x': 80.0, 'y': 100.0, 'width': 620.0, 'height': 420.0}),
      for (var i = 0; i < 2; i++)
        WorkspaceRecord(
            id: 'task-test-$i',
            kind: 'check-item',
            title: 'Revisar assunto $i',
            notebookId: n.id,
            pageId: n.pages.first.id,
            updatedAt: DateTime.now(),
            data: {'listId': 'list-test', 'rank': i.toDouble(), 'done': false}),
    ];
    for (final r in records) {
      await storage.saveResource(r);
    }
    return storage.loadResources();
  }

  test('sumário preserva hierarquia e destinos', () {
    final entries = flattenPdfOutline([
      const rx.PdfOutlineNode(title: 'Parte', dest: null, children: [
        rx.PdfOutlineNode(
            title: 'Capitulo',
            dest: rx.PdfDest(3, rx.PdfDestCommand.fit, null),
            children: [])
      ]),
    ]);
    expect(entries.map((e) => e.depth), [0, 1]);
    expect(entries.last.node.dest!.pageNumber, 3);
    expect(flattenPdfOutline([]), isEmpty);
  });
  test('ordem dos destaques usa página e posição e ignora apagados', () {
    final records = [
      mark('b', 'B', 3, .2),
      mark('a', 'A', 1, .8),
      mark('c', 'C', 1, .1),
      mark('d', 'D', 1, .0).copyWith(deleted: true)
    ];
    expect(sortedPdfHighlights(records, background.assetId).map((r) => r.title),
        ['C', 'A', 'B']);
  });
  test('resumo longo gera páginas editáveis sem perder texto e mantém fonte',
      () async {
    final n = (await storage.loadLibrary()).notebooks.single;
    final original = (await storage.loadPage(n.pages.first.id)).encode();
    final text = List.filled(450, 'Trecho importante para revisar. ').join();
    final pages = await createHighlightSummary(storage,
        notebookId: n.id,
        background: background,
        highlights: [mark('highlight-test', text, 3, .1)]);
    expect(pages.length, greaterThan(1));
    final chunks = <String>[];
    for (final id in pages) {
      final doc = await storage.loadPage(id);
      chunks.addAll(doc.textBlocks.skip(1).map((b) => b.text));
      expect(
          doc.textBlocks
              .every((b) => b.dy >= 0 && b.dy < doc.canvasSize().height),
          isTrue);
    }
    expect(chunks.join(), text.trim());
    expect((await storage.loadPage(n.pages.first.id)).encode(), original);
    final links =
        (await storage.loadResources()).where((r) => r.kind == 'pdf-link');
    expect(links, hasLength(pages.length));
    expect(links.every((r) => r.data['pageNumber'] == 3), isTrue);
    expect(await storage.referencedPdfAssetIds(), contains(background.assetId));
    expect((await OfflineAssets(storage).inventory()).assets.single.id,
        background.assetId);
  });
  test('resumo vazio não cria página', () async {
    final n = (await storage.loadLibrary()).notebooks.single;
    await expectLater(
        createHighlightSummary(storage,
            notebookId: n.id, background: background, highlights: []),
        throwsStateError);
    expect((await storage.loadLibrary()).notebooks.single.pages.length,
        n.pages.length);
  });
  test('modo noturno e minimapa não entram nos dados sincronizados', () async {
    await storage.loadLibrary();
    final before = await storage.exportSnapshot();
    await ReadingOptions.of(storage).update(night: true, minimap: true);
    expect((await storage.loadDeviceState('reading-options'))['night'], isTrue);
    expect(
        NotebookSnapshot.decode(await storage.exportSnapshot())
            .hasSameActiveContent(NotebookSnapshot.decode(before)),
        isTrue);
    expect(
        minimapViewport(
            const Rect.fromLTWH(-50, 20, 100, 80), const Size(100, 100)),
        const Rect.fromLTWH(0, 20, 50, 80));
  });
  test('tarefas distintas mesclam sem perder marcações e exclusão permanece',
      () async {
    await createChecklist();
    final before = await storage.exportSnapshot();
    final base = NotebookSnapshot.decode(before);
    final items = checklistItems(await storage.loadResources(), 'list-test');
    await storage.saveResource(
        items[0].copyWith(data: {...items[0].data, 'done': true}));
    final local = NotebookSnapshot.decode(await storage.exportSnapshot());
    final remote = NotebookSnapshot(
        library: base.library,
        pages: base.pages,
        resources: base.resources
            .map((r) => r.id == items[1].id
                ? r.copyWith(
                    updatedAt: DateTime.now().add(const Duration(seconds: 2)),
                    data: {...r.data, 'done': true})
                : r)
            .toList());
    final merged = WorkspaceRecord.merge(local.resources, remote.resources);
    expect(
        checklistItems(merged, 'list-test')
            .every((r) => r.data['done'] == true),
        isTrue);
    final deleted = items[0].copyWith(
        deleted: true, updatedAt: DateTime.now().add(const Duration(days: 1)));
    expect(
        checklistItems(WorkspaceRecord.merge(merged, [deleted]), 'list-test'),
        hasLength(1));
  });
  test('duplicar lista dá novos IDs sem vincular tarefas à original', () async {
    await createChecklist();
    final n = (await storage.loadLibrary()).notebooks.single;
    final copy = await storage.duplicatePage(n.id, n.pages.first.id);
    final resources = await storage.loadResources();
    final list = resources
        .singleWhere((r) => r.kind == 'checklist' && r.pageId == copy.id);
    expect(list.id, isNot('list-test'));
    expect(checklistItems(resources, list.id), hasLength(2));
    expect(checklistItems(resources, 'list-test'), hasLength(2));
    final index =
        await NotebookSearchIndex.build(storage, await storage.loadLibrary());
    expect(index.search('Revisar assunto').length, greaterThanOrEqualTo(2));
  });
  test('modelo preserva tarefas e links PDF com IDs novos', () async {
    final extras = await createChecklist();
    final n = (await storage.loadLibrary()).notebooks.single;
    final doc = await storage.loadPage(n.pages.first.id);
    final copy = await storage.createPageFromTemplate(
        n.id,
        WorkspaceRecord(
            id: 'task-template',
            kind: 'template',
            title: 'Modelo tarefas',
            updatedAt: DateTime.now(),
            data: {
              'document': doc.toJson(),
              'extras': extras.map((r) => r.toJson()).toList()
            }));
    final records = await storage.loadResources();
    final list = records
        .singleWhere((r) => r.kind == 'checklist' && r.pageId == copy.id);
    expect(checklistItems(records, list.id), hasLength(2));
  });
  test('PDF exportado contém tarefas e mantém cores apesar do modo noturno',
      () async {
    await createChecklist();
    final n = (await storage.loadLibrary()).notebooks.single;
    await ReadingOptions.of(storage).update(night: true);
    final bytes = await NotebookPdfExportService(storage)
        .buildNotebookById(n.id, pageIds: {n.pages.first.id});
    final pdf = await rx.PdfDocument.openData(bytes);
    try {
      expect((await pdf.pages.first.loadText())!.fullText,
          contains('Revisar assunto'));
    } finally {
      await pdf.dispose();
    }
    expect((await storage.loadPage(n.pages.first.id)).paperColorValue,
        defaultPaperColorValue);
  });
  test('intervalos de páginas validam limites e removem repetidas', () {
    expect(parseSharedPdfPages('1, 3-5, 3', 5), [1, 3, 4, 5]);
    expect(parseSharedPdfPages('', 3), [1, 2, 3]);
    for (final invalid in ['0', '9', '3-1', '1,,2', '-1', 'abc']) {
      expect(() => parseSharedPdfPages(invalid, 5), throwsFormatException);
    }
  });
  Future<SharedInboxItem> pdfShare() async {
    final source = pw.Document();
    for (var i = 1; i <= 3; i++) {
      source.addPage(pw.Page(build: (_) => pw.Text('Shared PDF page $i')));
    }
    final file = File('${directory.path}/source.pdf');
    await file.writeAsBytes(await source.save());
    return SharedInboxItem({
      'id': '12345678-1234-1234-1234-123456789abc',
      'name': 'Shared.pdf',
      'kind': 'pdf',
      'path': file.path
    });
  }

  test(
      'recebimento PDF importa páginas escolhidas na pasta e não duplica ao retomar',
      () async {
    final n = (await storage.loadLibrary()).notebooks.single;
    final folder = await storage.createFolder(n.id, 'Recebidos');
    final item = await pdfShare();
    final service = SharedImportService(storage);
    final ids = await service.import(item, n.id, folder.id,
        selectPages: (_) async => [1, 3]);
    expect(ids, hasLength(2));
    final book = (await storage.loadLibrary()).notebooks.single;
    expect(
        book.pages
            .where((p) => ids.contains(p.id))
            .every((p) => p.folderId == folder.id),
        isTrue);
    expect((await storage.loadPage(ids.last)).pdfBackground!.pageNumber, 3);
    expect(await service.import(item, n.id, folder.id), ids);
    expect((await storage.loadLibrary()).notebooks.single.pages.length,
        book.pages.length);
    expect(await File(item.path!).exists(), isTrue);
  });
  test('cancelar seleção de PDF não cria páginas nem confirma importação',
      () async {
    final n = (await storage.loadLibrary()).notebooks.single;
    final item = await pdfShare();
    expect(
        await SharedImportService(storage)
            .import(item, n.id, null, selectPages: (_) async => null),
        isEmpty);
    expect((await storage.loadLibrary()).notebooks.single.pages.length,
        n.pages.length);
    expect(await storage.loadDeviceState('share-import:${item.id}'), isEmpty);
  });
  test(
      'imagem compartilhada cria página editável e rejeita destino inexistente',
      () async {
    final n = (await storage.loadLibrary()).notebooks.single;
    final file = File('${directory.path}/picture.png');
    await file
        .writeAsBytes(image.encodePng(image.Image(width: 200, height: 400)));
    final item = SharedInboxItem({
      'id': 'abcdef12-1234-1234-1234-123456789abc',
      'name': 'Foto.png',
      'kind': 'image',
      'path': file.path
    });
    await expectLater(
        SharedImportService(storage).import(item, n.id, 'missing-folder'),
        throwsStateError);
    final ids = await SharedImportService(storage).import(item, n.id, null);
    final doc = await storage.loadPage(ids.single);
    expect(doc.imageBlocks.single.width / doc.imageBlocks.single.height, .5);
    expect(doc.imageBlocks.single.bounds.bottom <= doc.canvasSize().height,
        isTrue);
  });
  testWidgets('caixa recebida troca destino excluído sem quebrar seletores',
      (tester) async {
    final original =
        (await tester.runAsync(storage.loadLibrary))!.notebooks.single;
    final other = (await tester.runAsync(() => storage.createNotebook(
        title: 'Outro destino', colorValue: 0xFF000000)))!;
    final folder = (await tester.runAsync(
        () => storage.createFolder(original.id, 'Destino removido')))!;
    await tester.pumpWidget(
        MaterialApp(home: SharedInboxScreen(storage: storage, onSaved: () {})));
    await settleReadingIO(tester);
    final fields = find.byType(DropdownButtonFormField<String>);
    tester
        .widget<DropdownButtonFormField<String>>(fields.last)
        .onChanged!(folder.id);
    await tester.pump();
    expect(tester.state<FormFieldState<String>>(fields.last).value, folder.id);
    await tester.runAsync(() => storage.deleteNotebook(original.id));
    await tester.tap(find.byTooltip('Atualizar recebidos'));
    await settleReadingIO(tester);
    expect(tester.state<FormFieldState<String>>(fields.first).value, other.id);
    expect(tester.state<FormFieldState<String>>(fields.last).value, '');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await settleReadingIO(tester);
  });
  testWidgets('lista permite marcar, editar, ordenar e excluir sem tocar tinta',
      (tester) async {
    final records = (await tester.runAsync(createChecklist))!;
    final list = records.singleWhere((r) => r.kind == 'checklist');
    await tester.binding.setSurfaceSize(const Size(900, 850));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: ChecklistDialog(
                storage: storage,
                list: list,
                pageSize: const Size(1400, 1900),
                onSaved: () {}))));
    await settleReadingIO(tester);
    await tester.tap(find.byType(Checkbox).first);
    await settleReadingIO(tester);
    expect(
        checklistItems((await tester.runAsync(storage.loadResources))!, list.id)
            .first
            .data['done'],
        isTrue);
    await tester.tap(find.byTooltip('Descer tarefa').first);
    await settleReadingIO(tester);
    expect(
        checklistItems((await tester.runAsync(storage.loadResources))!, list.id)
            .first
            .id,
        'task-test-1');
    await tester.enterText(find.byType(TextField), 'Nova tarefa');
    await tester.tap(find.byTooltip('Adicionar tarefa'));
    await settleReadingIO(tester);
    expect(find.widgetWithText(ListTile, 'Nova tarefa'), findsOneWidget);
    await tester.tap(find.widgetWithText(ListTile, 'Nova tarefa'));
    await settleReadingIO(tester);
    await tester.enterText(find.byType(TextField).last, 'Tarefa corrigida');
    await tester.tap(find.text('Salvar'));
    await settleReadingIO(tester, 55);
    expect(find.widgetWithText(ListTile, 'Tarefa corrigida'), findsOneWidget);
    await tester.tap(find.byTooltip('Excluir tarefa').last);
    await settleReadingIO(tester);
    expect(find.widgetWithText(ListTile, 'Tarefa corrigida'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await settleReadingIO(tester);
  });
  for (final continuous in [false, true]) {
    testWidgets(
        'minimapa navega e modo noturno preserva a folha contínua=$continuous',
        (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      await tester.binding.setSurfaceSize(const Size(1100, 850));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final n = (await tester.runAsync(storage.loadLibrary))!.notebooks.single;
      final doc =
          (await tester.runAsync(() => storage.loadPage(n.pages.first.id)))!;
      await tester.runAsync(
          () => ReadingOptions.of(storage).update(minimap: true, night: true));
      await tester.pumpWidget(MaterialApp(
          home: continuous
              ? ContinuousNotebookEditorScreen(
                  storage: storage,
                  notebookId: n.id,
                  notebookTitle: n.title,
                  initialPageId: doc.id,
                  onSaved: () {},
                  onAutoSync: () async => null,
                  onSwitchToSinglePage: (_) async {})
              : NotebookInkEditorScreen(
                  storage: storage,
                  notebookId: n.id,
                  notebookTitle: n.title,
                  pageId: doc.id,
                  onSaved: () {},
                  onAutoSync: () async => null)));
      await settleReadingIO(tester);
      final map = find.byKey(const ValueKey('page-minimap'));
      expect(map, findsOneWidget);
      await tester.tapAt(tester.getBottomRight(map) - const Offset(10, 10));
      await settleReadingIO(tester);
      if (continuous) {
        final list = tester.widget<ListView>(
            find.byKey(const ValueKey('continuous-page-list')));
        expect(list.controller!.offset, greaterThan(0));
      } else {
        final transform = tester.widget<Transform>(
            find.byKey(const ValueKey('editor-page-transform')));
        expect(transform.transform.entry(1, 3), lessThan(0));
      }
      expect((await tester.runAsync(() => storage.loadPage(doc.id)))!.encode(),
          doc.encode());
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await settleReadingIO(tester);
      debugDefaultTargetPlatformOverride = null;
    });
  }
  testWidgets('leitor abre sumário real e salta para capítulo sem perder busca',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1100, 850));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final n = (await tester.runAsync(storage.loadLibrary))!.notebooks.single;
    final source = pw.Document();
    for (var i = 1; i <= 3; i++) {
      source.addPage(pw.Page(
          build: (_) => pw.Outline(
              name: 'chapter-$i',
              title: 'Chapter $i',
              child: pw.Text('Chapter text $i'))));
    }
    final bytes = await source.save();
    await tester.runAsync(() =>
        storage.savePdfAssetStream(background.assetId, Stream.value(bytes)));
    await tester.pumpWidget(MaterialApp(
        home: PdfTextReader(
            storage: storage,
            notebookId: n.id,
            background: background,
            onSaved: () {})));
    await settleReadingIO(tester);
    final controller =
        tester.widget<rx.PdfViewer>(find.byType(rx.PdfViewer)).controller!;
    await tester.tap(find.byTooltip('Ferramentas do PDF'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sumário do PDF'));
    await settleReadingIO(tester);
    expect(find.text('Chapter 3'), findsOneWidget);
    await tester.tap(find.text('Chapter 3'));
    await settleReadingIO(tester);
    expect(controller.pageNumber, 3);
    await tester.tap(find.byTooltip('Opções de leitura'));
    await tester.pumpAndSettle();
    await tester.tapAt(
        tester.getCenter(find.byType(CheckedPopupMenuItem<String>).first));
    await settleReadingIO(tester);
    expect(ReadingOptions.of(storage).night, isTrue);
    expect(
        identical(
            tester.widget<rx.PdfViewer>(find.byType(rx.PdfViewer)).controller,
            controller),
        isTrue);
    expect(controller.pageNumber, 3);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await settleReadingIO(tester);
  });
}
