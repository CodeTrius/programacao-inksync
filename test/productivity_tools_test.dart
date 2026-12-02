import 'support/temporary_directory.dart';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inksync/src/editor/continuous_notebook_editor_screen.dart';
import 'package:inksync/src/editor/notebook_ink_editor_screen.dart';
import 'package:inksync/src/editor/toolbar_customization.dart';
import 'package:inksync/src/model/ink_document.dart';
import 'package:inksync/src/model/workspace_record.dart';
import 'package:inksync/src/pdf/pdf_annotations.dart';
import 'package:inksync/src/pdf/pdf_text_reader.dart';
import 'package:inksync/src/pdf/notebook_pdf_export_service.dart';
import 'package:inksync/src/search/notebook_search_service.dart';
import 'package:inksync/src/storage/notebook_storage.dart';
import 'package:inksync/src/storage/offline_assets.dart';
import 'package:inksync/src/sync/notebook_snapshot_merge.dart';
import 'package:inksync/src/sync/sync_diagnostics.dart';
import 'package:inksync/src/drive/google_drive_asset_service.dart';
import 'package:inksync/src/workspace/notebook_tabs.dart';
import 'package:inksync/src/workspace/page_tags.dart';
import 'package:inksync/src/workspace/page_table.dart';
import 'package:inksync/src/workspace/page_tools.dart';
import 'package:inksync/src/workspace/reading_position.dart';
import 'package:pdfrx/pdfrx.dart' as rx;
import 'package:pdf/widgets.dart' as pw;

class _ToolbarStorage extends NotebookStorage {
  _ToolbarStorage(Directory directory)
      : super(documentsDirectoryProvider: () async => directory);

  int pendingReads = 0;

  @override
  Future<Map<String, Object?>> loadDeviceState(String key) async {
    pendingReads++;
    try {
      return await super.loadDeviceState(key);
    } finally {
      pendingReads--;
    }
  }
}

Future<void> settleIO(WidgetTester tester) async {
  for (var i = 0; i < 30; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 30));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late NotebookStorage storage;
  setUpAll(() async => rx.pdfrxInitialize(tmpPath: Directory.systemTemp.path));
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('inksync-productivity-');
    storage =
        NotebookStorage(documentsDirectoryProvider: () async => directory);
  });
  tearDown(() async {
    debugDefaultTargetPlatformOverride = null;
    await deleteTemporaryDirectory(directory);
  });
  test('preferências locais serializam escritas e não entram no snapshot',
      () async {
    await storage.loadLibrary();
    await Future.wait([
      storage.saveDeviceState('toolbar:android', {
        'hidden': ['images']
      }),
      storage.saveDeviceState('toolbar:windows', {
        'hidden': ['draw']
      }),
      storage.saveDeviceState('workspace:user', {'tabs': []}),
    ]);
    final reopened =
        NotebookStorage(documentsDirectoryProvider: () async => directory);
    expect((await reopened.loadDeviceState('toolbar:android'))['hidden'],
        ['images']);
    expect((await reopened.loadDeviceState('toolbar:windows'))['hidden'],
        ['draw']);
    expect(await reopened.exportSnapshot(), isNot(contains('toolbar:')));
    expect(await reopened.exportSnapshot(), isNot(contains('workspace:user')));
  });
  test('restauração ignora caderno removido, página removida e abas repetidas',
      () async {
    final n = (await storage.loadLibrary()).notebooks.single;
    await storage.saveDeviceState('workspace:user', {
      'tabs': [
        NotebookTarget('deleted-book', 'Removido').toJson(),
        NotebookTarget(n.id, 'Old title', pageId: n.pages.first.id).toJson(),
        NotebookTarget(n.id, 'Repeated', pageId: n.pages.first.id).toJson(),
        NotebookTarget(n.id, 'Missing', pageId: 'deleted-page').toJson(),
      ]
    });
    final targets = await restoredNotebookTargets(storage, 'workspace:user');
    expect(targets, hasLength(2));
    expect(targets.first.pageId, n.pages.first.id);
    expect(targets.last.pageId, isNull);
    expect(await restoredNotebookTargets(storage, 'workspace:other-user'),
        isEmpty);
  });
  test('posição usa última alteração e ignora números inválidos', () async {
    final position = ReadingPosition(storage, 'test');
    position.update({'x': 4});
    position.update({'x': 12, 'scale': .4});
    await position.flush();
    expect((await position.load())['x'], 12);
    expect(ReadingPosition.number({'zoom': double.nan}, 'zoom', 1, .2, 4), 1);
    expect(ReadingPosition.number({'zoom': 12}, 'zoom', 1, .2, 4), 4);
    position.dispose();
  });
  test('etiquetas normalizam, pesquisam e não ressuscitam após remoção',
      () async {
    final n = (await storage.loadLibrary()).notebooks.single;
    final page = n.pages.first.id;
    final tag = pageTag(n.id, page, '  Revisar   amanhã ');
    expect(tag.id, pageTag(n.id, page, 'revisar amanhã').id);
    await storage.saveResource(tag);
    final old = await storage.exportSnapshot();
    final index =
        await NotebookSearchIndex.build(storage, await storage.loadLibrary());
    expect(index.search('revisar').single.pageId, page);
    await storage
        .saveResource(pageTag(n.id, page, 'revisar amanhã', deleted: true));
    await storage.importSnapshot(old);
    expect(tagsForPage(await storage.loadResources(), page), isEmpty);
  });
  test('edição de tabela recusa versão obsoleta e mantém conteúdo novo',
      () async {
    final record = WorkspaceRecord(
        id: 'table-a',
        kind: 'table',
        title: 'Original',
        updatedAt: DateTime.now(),
        data: {
          'cells': [
            ['Antes']
          ]
        });
    await storage.saveResourceChecked(record, null);
    final before = (await storage.loadResources()).single;
    await storage.saveResource(before.copyWith(title: 'Outro aparelho'));
    await expectLater(
        storage.saveResourceChecked(before.copyWith(title: 'Antigo'), before),
        throwsStateError);
    expect((await storage.loadResources()).single.title, 'Outro aparelho');
    expect(() => PageTableData.fromRecord(record).cells.first.add('Mais'),
        returnsNormally);
  });
  test('tabela permanece dentro da folha sem perder células', () {
    final data = PageTableData(cells: [
      ['A', 'B'],
      ['C', 'D']
    ], width: 600, rowHeight: 72, x: 50, y: 50)
        .fit(const Size(100, 100), left: -200, top: 300);
    expect(data.x, 0);
    expect(data.y, 0);
    expect(data.width, 100);
    expect(data.height, 100);
    expect(data.cells[1][1], 'D');
  });
  test('duplicação e modelos preservam tabelas e dão novos identificadores',
      () async {
    final n = (await storage.loadLibrary()).notebooks.single;
    final doc = await storage.loadPage(n.pages.first.id);
    final table = WorkspaceRecord(
        id: 'table-source',
        kind: 'table',
        title: 'Resumo',
        notebookId: n.id,
        pageId: doc.id,
        updatedAt: DateTime.now(),
        data: PageTableData(cells: [
          ['Um', 'Dois']
        ], width: 600, rowHeight: 72)
            .toJson());
    await storage.saveResource(table);
    await storage.saveResource(pageTag(n.id, doc.id, 'revisar'));
    final duplicate = await storage.duplicatePage(n.id, doc.id);
    final resources = await storage.loadResources();
    expect(
        resources
            .where((r) => r.pageId == duplicate.id && r.kind == 'table')
            .single
            .id,
        isNot(table.id));
    expect(tagsForPage(resources, duplicate.id), ['revisar']);
    final template = WorkspaceRecord(
        id: 'template',
        kind: 'template',
        title: 'Modelo',
        updatedAt: DateTime.now(),
        data: {
          'document': doc.toJson(),
          'tables': [table.toJson()]
        });
    final created = await storage.createPageFromTemplate(n.id, template);
    expect(
        (await storage.loadResources())
            .where((r) => r.pageId == created.id && r.kind == 'table')
            .single
            .data['cells'],
        [
          ['Um', 'Dois']
        ]);
  });
  test('diagnóstico distingue alterações novas e exclusões pendentes',
      () async {
    final n = (await storage.loadLibrary()).notebooks.single;
    final second = await storage.createPage(n.id);
    final base = normalizeNotebookSnapshot(
        NotebookSnapshot.decode(await storage.exportSnapshot()));
    expect(pageSyncDiagnostics(base, base).every((p) => !p.pending), isTrue);
    await storage.saveResource(pageTag(n.id, n.pages.first.id, 'importante'));
    await storage.deletePage(n.id, second.id);
    final local = normalizeNotebookSnapshot(
        NotebookSnapshot.decode(await storage.exportSnapshot()));
    final diagnostics = pageSyncDiagnostics(local, base);
    expect(diagnostics.where((p) => p.removed), hasLength(1));
    expect(diagnostics.every((p) => p.pending), isTrue);
  });
  test('diagnóstico nunca chama arquivo local não verificado de sincronizado',
      () {
    final asset = OfflineAsset(
        id: 'image-12345', kind: OfflineAssetKind.image, title: 'Imagem')
      ..local = File('placeholder');
    expect(assetSyncDescription(asset, null, {}, true),
        contains('não verificado'));
    expect(
        assetSyncDescription(asset,
            AssetTransferObservation(AssetTransferState.error), {}, true),
        contains('preservado'));
    expect(assetSyncDescription(asset, null, {}, false), contains('conecte'));
    asset.local = null;
    expect(
        assetSyncDescription(
            asset, null, {'download:${asset.key}': false}, true),
        contains('desativado'));
  });
  test(
      'retângulos PDF normalizados preservam escala, recortam limites e ignoram inválidos',
      () {
    final r = WorkspaceRecord(
        id: 'highlight',
        kind: 'pdf-highlight',
        title: 'Texto',
        updatedAt: DateTime.now(),
        data: {
          'rects': [
            [.1, .2, .3, .1],
            [.9, .9, .3, .3],
            [double.nan, 0, 1, 1]
          ],
        });
    final rects = highlightRects(r, const Size(1000, 2000));
    expect(rects, hasLength(2));
    expect(rects.first.left, closeTo(100, .001));
    expect(rects.first.top, closeTo(400, .001));
    expect(rects.first.width, closeTo(300, .001));
    expect(rects.first.height, closeTo(200, .001));
    expect(rects.last.right, 1000);
    expect(rects.last.bottom, 2000);
  });
  test('exportação inclui texto das tabelas em PDF pesquisável', () async {
    final n = (await storage.loadLibrary()).notebooks.single;
    await storage.saveResource(WorkspaceRecord(
        id: 'table-export',
        kind: 'table',
        title: 'Resumo',
        notebookId: n.id,
        pageId: n.pages.first.id,
        updatedAt: DateTime.now(),
        data: PageTableData(cells: [
          ['Tabela pesquisavel', 'Revisao']
        ], width: 700, rowHeight: 80)
            .toJson()));
    final bytes = await NotebookPdfExportService(storage)
        .buildNotebookById(n.id, pageIds: {n.pages.first.id});
    final pdf = await rx.PdfDocument.openData(bytes);
    try {
      expect((await pdf.pages.first.loadText())!.fullText,
          contains('Tabela pesquisavel'));
    } finally {
      await pdf.dispose();
    }
  });
  test('motor PDF extrai texto real e preserva coordenadas de seleção',
      () async {
    final source = pw.Document()
      ..addPage(pw.Page(build: (_) => pw.Text('InkSync native PDF search')));
    final pdf = await rx.PdfDocument.openData(await source.save());
    try {
      final page = pdf.pages.first;
      final text = await page.loadStructuredText();
      final start = text.fullText.indexOf('native');
      expect(start, greaterThanOrEqualTo(0));
      final selection =
          rx.PdfPageTextRange(pageText: text, start: start, end: start + 6);
      expect(selection.text, 'native');
      expect(selection.enumerateFragmentBoundingRects().first.bounds.width,
          greaterThan(0));
    } finally {
      await pdf.dispose();
    }
  });
  test(
      'ordem da barra elimina itens repetidos e mantém ferramentas recuperáveis',
      () {
    final config = ToolbarArrangement.parse({
      'order': ['images', 'images', 'unknown'],
      'hidden': ['draw']
    }, false);
    expect(config.order.first, 'images');
    expect(config.order.toSet().length, config.order.length);
    expect(config.order, isNot(contains('unknown')));
    expect(
        config.arrange({
          'draw': [const Text('D')],
          'images': [const Text('I')]
        }),
        hasLength(1));
  });
  testWidgets(
      'tabela permite digitar, adicionar coluna e salvar sem modificar antes de confirmar',
      (tester) async {
    final record = WorkspaceRecord(
        id: 'table-ui',
        kind: 'table',
        title: 'Tabela',
        updatedAt: DateTime.now(),
        data: PageTableData(cells: [
          ['', '']
        ], width: 600, rowHeight: 72)
            .toJson());
    WorkspaceRecord? saved;
    await tester.binding.setSurfaceSize(const Size(1000, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: PageTableDialog(
                record: record,
                pageSize: const Size(1400, 1900),
                onSave: (v) async => saved = v))));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('cell-0-0')), 'Anotacao');
    expect(saved, isNull);
    await tester.tap(find.text('+ Coluna'));
    await tester.pump();
    expect(find.byKey(const ValueKey('cell-0-2')), findsOneWidget);
    await tester.tap(find.text('Salvar tabela'));
    await tester.pumpAndSettle();
    expect(saved!.data['cells'], [
      ['Anotacao', '', '']
    ]);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets(
      'barra salva ordem e visibilidade sem alterar configuração do outro sistema',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    await tester.binding.setSurfaceSize(const Size(1000, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final toolbarStorage = _ToolbarStorage(directory);
    ToolbarArrangement? current;
    await tester
        .runAsync(() => toolbarStorage.saveDeviceState('toolbar:android', {
              'hidden': ['pen']
            }));
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: ToolbarCustomization(
                storage: toolbarStorage,
                builder: (context, settings, configure) {
                  current = settings;
                  return TextButton(
                      onPressed: configure, child: const Text('Configurar'));
                }))));
    await settleIO(tester);
    await tester.tap(find.text('Configurar'));
    await tester.pumpAndSettle();
    final row = find.widgetWithText(ListTile, 'Selecionar e mover imagens');
    await tester.tap(find.descendant(of: row, matching: find.byType(Checkbox)));
    await tester.tap(
        find.descendant(of: row, matching: find.byTooltip('Mover para antes')));
    await tester.pump();
    await tester.tap(find.text('Salvar'));
    final deadline =
        tester.binding.clock.fromNowBy(const Duration(seconds: 15));
    while ((!current!.hidden.contains('image-select') ||
            toolbarStorage.pendingReads > 0) &&
        tester.binding.clock.now().isBefore(deadline)) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(toolbarStorage.pendingReads, 0);
    expect(current!.hidden, contains('image-select'));
    expect(current!.order.first, 'image-select');
    expect(
        (await tester.runAsync(() =>
            toolbarStorage.loadDeviceState('toolbar:windows')))!['hidden'],
        contains('image-select'));
    expect(
        (await tester.runAsync(() =>
            toolbarStorage.loadDeviceState('toolbar:android')))!['hidden'],
        ['pen']);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });
  testWidgets('abas restauradas mantêm a seleção e gravam a página visitada',
      (tester) async {
    final n = (await tester.runAsync(storage.loadLibrary))!.notebooks.single;
    final p = await tester.runAsync(() => storage.createPage(n.id));
    final targets = [
      NotebookTarget(n.id, 'A', pageId: n.pages.first.id),
      NotebookTarget(n.id, 'B', pageId: p!.id)
    ];
    await tester.pumpWidget(MaterialApp(
        home: NotebookTabsScreen(
            storage: storage,
            initialTarget: targets.first,
            restoredTargets: targets,
            initialSelected: 1,
            sessionKey: 'test-tabs',
            onAutoSync: () async => null,
            builder: (target, sync) =>
                Scaffold(body: Text('Conteudo ${target.title}')))));
    await settleIO(tester);
    expect(find.text('Conteudo B').hitTestable(), findsOneWidget);
    await tester.tap(find.text('A'));
    await settleIO(tester);
    expect(find.text('Conteudo A').hitTestable(), findsOneWidget);
    final saved =
        await tester.runAsync(() => storage.loadDeviceState('test-tabs'));
    expect(saved!['selectedKey'], targets.first.key);
    expect(saved['tabs'] as List, hasLength(2));
    await tester.pumpWidget(const SizedBox());
    await settleIO(tester);
  });
  testWidgets('leitor PDF busca texto real, seleciona e persiste destaque',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    await tester.binding.setSurfaceSize(const Size(1000, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final n = (await tester.runAsync(storage.loadLibrary))!.notebooks.single;
    final source = pw.Document()
      ..addPage(pw.Page(build: (_) => pw.Text('InkSync native selection')));
    final bytes = await source.save();
    await tester.runAsync(() =>
        storage.savePdfAssetStream('pdf-selection-test', Stream.value(bytes)));
    await tester.pumpWidget(MaterialApp(
        home: PdfTextReader(
            storage: storage,
            notebookId: n.id,
            background: const PdfPageBackground(
                assetId: 'pdf-selection-test',
                pageNumber: 1,
                pageWidth: 595.28,
                pageHeight: 841.89,
                sourceName: 'Teste'),
            onSaved: () {})));
    await settleIO(tester);
    final viewer = tester.widget<rx.PdfViewer>(find.byType(rx.PdfViewer));
    expect(viewer.controller!.isReady, isTrue);
    await tester.enterText(find.byType(TextField), 'native');
    await settleIO(tester);
    expect(find.text('1/1'), findsOneWidget);
    await tester.runAsync(
        () => viewer.controller!.textSelectionDelegate.selectAllText());
    await settleIO(tester);
    await tester.tap(find.byTooltip('Destacar seleção'));
    await settleIO(tester);
    final marks = await tester.runAsync(storage.loadResources);
    expect(marks!.where((r) => r.kind == 'pdf-highlight'), hasLength(1));
    expect(marks.single.title, contains('native selection'));
    expect(highlightRects(marks.single, const Size(1000, 1500)), isNotEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await settleIO(tester);
    debugDefaultTargetPlatformOverride = null;
  });
  for (final continuous in [false, true]) {
    testWidgets(
        'recupera leitura e mostra tabela no editor contínua=$continuous',
        (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      final n = (await tester.runAsync(storage.loadLibrary))!.notebooks.single;
      final id = n.pages.first.id;
      final doc = await tester.runAsync(() => storage.loadPage(id));
      await tester.runAsync(() => storage.saveDeviceState('view:single:$id',
          {'scale': .7, 'x': -25, 'y': -300, 'unlocked': true}));
      await tester.runAsync(() => storage.saveDeviceState(
          'view:continuous:${n.id}:root',
          {'zoom': 1.5, 'offset': 250, 'pageId': id}));
      await tester.runAsync(() => storage.saveResource(WorkspaceRecord(
          id: 'table-ui',
          kind: 'table',
          title: 'Tabela',
          notebookId: n.id,
          pageId: id,
          updatedAt: DateTime.now(),
          data: PageTableData(cells: [
            ['Texto da celula']
          ], width: 600, rowHeight: 72)
              .toJson())));
      await tester.binding.setSurfaceSize(const Size(1000, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(MaterialApp(
          home: continuous
              ? ContinuousNotebookEditorScreen(
                  storage: storage,
                  notebookId: n.id,
                  notebookTitle: n.title,
                  initialPageId: id,
                  rootPagesOnly: true,
                  onSaved: () {},
                  onAutoSync: () async => null,
                  onSwitchToSinglePage: (_) async {})
              : NotebookInkEditorScreen(
                  storage: storage,
                  notebookId: n.id,
                  notebookTitle: n.title,
                  pageId: id,
                  onSaved: () {},
                  onAutoSync: () async => null)));
      await settleIO(tester);
      expect(find.text('Texto da celula'), findsOneWidget);
      expect(find.byType(PageToolsHost), findsOneWidget);
      if (!continuous) {
        final matrix = tester
            .widget<Transform>(
                find.byKey(const ValueKey('editor-page-transform')))
            .transform;
        expect(matrix.entry(0, 0), .7);
        expect(matrix.entry(1, 3), -300);
      } else {
        expect(find.text('150%'), findsOneWidget);
      }
      expect((await tester.runAsync(() => storage.loadPage(id)))!.encode(),
          doc!.encode());
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await settleIO(tester);
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
