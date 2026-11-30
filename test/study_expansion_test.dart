import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as im;
import 'package:pdfrx/pdfrx.dart' as rx;
import 'package:inksync/src/editor/formula_editor.dart';
import 'package:inksync/src/editor/ink_controller.dart';
import 'package:inksync/src/editor/notebook_ink_editor_screen.dart';
import 'package:inksync/src/model/ink_document.dart';
import 'package:inksync/src/model/workspace_record.dart';
import 'package:inksync/src/storage/notebook_storage.dart';
import 'package:inksync/src/search/notebook_search_service.dart';
import 'package:inksync/src/workspace/annotation_dialogs.dart';
import 'package:inksync/src/workspace/notebook_tabs.dart';
import 'package:inksync/src/workspace/page_tools.dart';
import 'package:inksync/src/workspace/study_access.dart';

InkStroke stroke(String id, double y,
        {String layer = 'default', String? group}) =>
    InkStroke(
        id: id,
        colorValue: 0xff223344,
        width: 3,
        style: InkStrokeStyle.fountain,
        layerId: layer,
        groupId: group,
        points: [
          InkPoint(dx: 50, dy: y, pressure: .4, tilt: .1, timeMicros: 100),
          InkPoint(
              dx: 150, dy: y + 20, pressure: .8, tilt: .3, timeMicros: 200),
        ]);
const text = InkTextBlock(
    id: 'typed', text: 'Anotação', dx: 60, dy: 300, width: 220, bold: true);
const image = InkImageBlock(
    id: 'pic',
    assetId: 'asset-fragment-123',
    sourceName: 'foto.png',
    dx: 320,
    dy: 300,
    width: 120,
    height: 80);

void selectAll(InkController ink) {
  ink.selectTool(EditorTool.lasso);
  ink.begin(const PointerDownEvent(
      kind: PointerDeviceKind.mouse, position: Offset(1, 1)));
  for (final p in [
    Offset(ink.canvasSize.width - 1, 1),
    Offset(ink.canvasSize.width - 1, ink.canvasSize.height - 1),
    Offset(1, ink.canvasSize.height - 1)
  ]) {
    ink.update(PointerMoveEvent(kind: PointerDeviceKind.mouse, position: p));
  }
  ink.end(const PointerUpEvent(
      kind: PointerDeviceKind.mouse, position: Offset(1, 1)));
}

Future<void> tick(WidgetTester tester) async {
  await tester
      .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
  await tester.pump(const Duration(milliseconds: 40));
}

Future<void> until(WidgetTester tester, bool Function() ready) async {
  for (int i = 0; i < 300 && !ready(); i++) {
    await tick(tester);
  }
  expect(ready(), isTrue);
  await tester.pump(const Duration(milliseconds: 350));
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late NotebookStorage storage;
  setUpAll(() => rx.pdfrxInitialize(tmpPath: Directory.systemTemp.path));
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('inksync-expansion-test-');
    storage = NotebookStorage(documentsDirectoryProvider: () async => dir);
  });
  tearDown(() async {
    StudyAccess.debugSupported = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(StudyAccess.channel, null);
    await dir.delete(recursive: true);
  });

  test(
      'espaço desloca objetos inteiros, mantém pressão e suporta desfazer/refazer',
      () {
    final ink = InkController()
      ..load([stroke('top', 60), stroke('bottom', 220)],
          paperStyle: PaperStyle.blank,
          textBlocks: [text],
          imageBlocks: [image],
          canvasSize: const Size(700, 700));
    addTearDown(ink.dispose);
    final before = ink.strokes.map((s) => s.toJson()).toList();
    expect(ink.insertVerticalSpace(180, 84), isNull);
    expect(ink.strokes.first.points.first.dy, 60);
    expect(ink.strokes.last.points.first.dy, 304);
    expect(ink.strokes.last.points.last.pressure, .8);
    expect(ink.textBlocks.single.dy, 384);
    expect(ink.imageBlocks.single.dy, 384);
    ink.undo();
    expect(ink.strokes.map((s) => s.toJson()).toList(), before);
    expect(ink.textBlocks.single.dy, 300);
    ink.redo();
    expect(ink.imageBlocks.single.dy, 384);
  });
  test('espaço recusa atravessar conteúdo e estourar a folha sem alterações',
      () {
    final ink = InkController()
      ..load([stroke('s', 300)], canvasSize: const Size(600, 400));
    addTearDown(ink.dispose);
    final revision = ink.contentRevision;
    expect(ink.insertVerticalSpace(310, 42), contains('intervalo vazio'));
    expect(ink.insertVerticalSpace(100, 200), contains('Não cabe'));
    expect(ink.insertVerticalSpace(double.nan, 42), isNotNull);
    expect(ink.insertVerticalSpace(350, 42), contains('Não há'));
    expect(ink.contentRevision, revision);
    expect(ink.canUndo, isFalse);
  });
  test('espaço respeita camadas e grupos', () {
    final ink = InkController()
      ..load([stroke('a', 30, group: 'g'), stroke('b', 300, group: 'g')]);
    addTearDown(ink.dispose);
    expect(ink.insertVerticalSpace(180, 42), contains('grupo inteiro'));
    ink.load([stroke('b', 300, layer: 'locked')]);
    ink.configureLayers(hidden: {}, locked: {'locked'});
    expect(ink.insertVerticalSpace(180, 42), contains('bloqueado'));
    ink.load([stroke('pdf', 300)],
        pdfBackground: const PdfPageBackground(
            assetId: 'pdf-123456',
            pageNumber: 1,
            pageWidth: 595,
            pageHeight: 842,
            sourceName: 'PDF'));
    expect(ink.insertVerticalSpace(180, 42), contains('PDF'));
  });
  test('espaço considera a área de imagem girada', () {
    final ink = InkController()
      ..load([], imageBlocks: [image.copyWith(rotation: math.pi / 2)]);
    addTearDown(ink.dispose);
    expect(ink.insertVerticalSpace(285, 42), contains('intervalo vazio'));
  });
  test('trecho mantém conteúdo editável, cria IDs novos e agrupa cópias', () {
    final ink = InkController()
      ..load([stroke('s', 200)],
          paperStyle: PaperStyle.blank,
          textBlocks: [text],
          imageBlocks: [image],
          canvasSize: const Size(700, 700));
    addTearDown(ink.dispose);
    selectAll(ink);
    final fragment = ink.selectionFragment()!;
    expect(fragment.strokes, hasLength(1));
    expect(fragment.textBlocks.single.bold, isTrue);
    final roundtrip = InkDocument.decode(fragment.encode());
    final target = InkController()
      ..load([],
          paperStyle: PaperStyle.blank, canvasSize: const Size(900, 900));
    addTearDown(target.dispose);
    expect(target.insertFragment(roundtrip), isTrue);
    expect(target.strokes.single.id, isNot('s'));
    expect(target.imageBlocks.single.assetId, image.assetId);
    expect(target.textBlocks.single.groupId, target.strokes.single.groupId);
    expect(target.imageBlocks.single.groupId, target.strokes.single.groupId);
    expect(target.tool, EditorTool.lasso);
    final firstGroup = target.strokes.single.groupId;
    target.insertFragment(roundtrip);
    expect(target.strokes.last.groupId, isNot(firstGroup));
    expect(target.strokes.map((s) => s.id).toSet(), hasLength(2));
    target.undo();
    expect(target.imageBlocks, hasLength(1));
    target.redo();
    expect(target.imageBlocks, hasLength(2));
  });
  test('trecho se ajusta a uma folha menor e respeita camada ativa', () {
    final source = InkController()
      ..load([stroke('s', 200)], imageBlocks: [image.copyWith(rotation: .8)]);
    addTearDown(source.dispose);
    selectAll(source);
    final target = InkController()
      ..load([], canvasSize: const Size(200, 200))
      ..chooseLayer('new-layer');
    addTearDown(target.dispose);
    expect(target.insertFragment(source.selectionFragment()!), isTrue);
    expect(target.imageBlocks.single.layerId, 'new-layer');
    expect(InkController.rotatedImageBounds(target.imageBlocks.single).right,
        lessThanOrEqualTo(200));
    target.configureLayers(hidden: {}, locked: {'new-layer'});
    expect(target.insertFragment(source.selectionFragment()!), isFalse);
  });
  test('trecho que não cabe preserva a página e a seleção anterior', () {
    final target = InkController()
      ..load([stroke('existing', 50)], canvasSize: const Size(200, 200));
    addTearDown(target.dispose);
    selectAll(target);
    final selection = target.selectionBounds;
    final fragment = InkDocument(
        id: 'oversize',
        title: 'Trecho',
        strokes: [stroke('new', 30)],
        updatedAt: DateTime.now().toUtc(),
        pageWidth: 500,
        pageHeight: 500,
        textBlocks: [
          text.copyWith(dx: 0, dy: 0, text: List.filled(20, 'Linha').join('\n'))
        ]);
    expect(target.insertFragment(fragment), isFalse);
    expect(target.strokes.single.id, 'existing');
    expect(target.textBlocks, isEmpty);
    expect(target.selectionBounds, selection);
    expect(target.canUndo, isFalse);
  });
  test('trecho com coordenadas inválidas não é parcialmente inserido', () {
    final target = InkController()..load([]);
    addTearDown(target.dispose);
    final fragment = InkDocument(
        id: 'invalid',
        title: 'Trecho',
        strokes: [stroke('new', 30)],
        updatedAt: DateTime.now().toUtc(),
        imageBlocks: [image.copyWith(dx: double.nan)]);
    expect(target.insertFragment(fragment), isFalse);
    expect(target.strokes, isEmpty);
    expect(target.imageBlocks, isEmpty);
    expect(target.canUndo, isFalse);
  });
  test('imagem do trecho continua referenciada após excluir página original',
      () async {
    final n = (await storage.loadLibrary()).notebooks.single;
    final asset = await storage.importImageBytes(
        bytes: im.encodePng(im.Image(width: 30, height: 20)),
        sourceName: 'teste.png');
    final doc = InkDocument(
        id: n.pages.first.id,
        title: 'Origem',
        strokes: [],
        updatedAt: DateTime.now().toUtc(),
        imageBlocks: [image.copyWith(assetId: asset.id)]);
    await storage.savePage(n.id, doc);
    await storage.saveResource(WorkspaceRecord(
        id: 'saved-fragment',
        kind: 'fragment',
        title: 'Trecho',
        updatedAt: DateTime.now().toUtc(),
        data: {'document': doc.toJson()}));
    await storage.deletePage(n.id, n.pages.first.id);
    expect(await storage.referencedImageAssetIds(), contains(asset.id));
    expect(await storage.findImageAsset(asset.id), isNotNull);
    expect((await storage.exportSnapshot()).toString(),
        contains('saved-fragment'));
  });
  test('fórmula permanece editável em cópia, mescla de recurso e serialização',
      () {
    final formula = image.copyWith(formula: r'\frac{a}{b}');
    expect(InkImageBlock.fromJson(formula.toJson()).formula, r'\frac{a}{b}');
    final ink = InkController()..load([], imageBlocks: [formula]);
    addTearDown(ink.dispose);
    selectAll(ink);
    ink.copySelection();
    ink.pasteSelection();
    expect(ink.imageBlocks.last.formula, formula.formula);
    expect(
        ink.selectionFragment()!.imageBlocks.single.formula, formula.formula);
    expect(formula.copyWith(formula: null).formula, isNull);
  });
  test('comentários sincronizam independentemente e exclusão não ressuscita',
      () async {
    final record = WorkspaceRecord(
        id: 'comment-one',
        kind: 'comment',
        title: 'Dúvida',
        pageId: 'p',
        updatedAt: DateTime.utc(2026),
        data: {'body': 'Explicação', 'x': 10, 'y': 20});
    await storage.saveResourceChecked(record, null);
    final stored = (await storage.loadResources()).single;
    await storage.saveResourceChecked(stored.copyWith(deleted: true), stored);
    final deleted = (await storage.loadResources()).single;
    expect(WorkspaceRecord.merge([record], [deleted]).single.deleted, isTrue);
    await expectLater(
        storage.saveResourceChecked(stored.copyWith(title: 'antigo'), stored),
        throwsStateError);
  });
  test('busca encontra corpo do comentário e fórmula', () async {
    final n = (await storage.loadLibrary()).notebooks.single;
    await storage.saveResource(WorkspaceRecord(
        id: 'comment-search',
        kind: 'comment',
        title: 'Título',
        notebookId: n.id,
        pageId: n.pages.first.id,
        updatedAt: DateTime.now().toUtc(),
        data: {'body': 'mitocôndria'}));
    await storage.savePage(
        n.id,
        InkDocument(
            id: n.pages.first.id,
            title: 'Página',
            strokes: [],
            updatedAt: DateTime.now().toUtc(),
            imageBlocks: [image.copyWith(formula: 'alphaequation')]));
    final index =
        await NotebookSearchIndex.build(storage, await storage.loadLibrary());
    expect(index.search('mitocôndria'), hasLength(1));
    expect(index.search('alphaequation'), hasLength(1));
  });
  test(
      'atalho de criação repetido é idempotente e mudanças de estrutura notificam',
      () async {
    final n = (await storage.loadLibrary()).notebooks.single;
    int changes = 0;
    storage.libraryStructureChanges.addListener(() => changes++);
    final template = WorkspaceRecord(
        id: 'quick-template',
        kind: 'template',
        title: 'Rápida',
        updatedAt: DateTime.now().toUtc(),
        data: {
          'document': InkDocument(
                  id: 'draft',
                  title: 'Rápida',
                  strokes: [],
                  updatedAt: DateTime.now().toUtc())
              .toJson()
        });
    final first = await storage.createPageFromTemplate(n.id, template,
        importedPageId: 'quick-launch-12345');
    final second = await storage.createPageFromTemplate(n.id, template,
        importedPageId: 'quick-launch-12345');
    expect(first.id, second.id);
    expect((await storage.loadLibrary()).notebooks.single.pages.length,
        n.pages.length + 1);
    expect(changes, 1);
    await storage.deletePage(n.id, first.id);
    expect(changes, 2);
  });

  Future<PageToolsState> editor(WidgetTester tester) async {
    final n = (await tester.runAsync(storage.loadLibrary))!.notebooks.single;
    await tester.binding.setSurfaceSize(const Size(1000, 850));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
        home: NotebookInkEditorScreen(
            storage: storage,
            notebookId: n.id,
            notebookTitle: n.title,
            pageId: n.pages.first.id,
            onSaved: () {},
            onAutoSync: () async => null)));
    await until(
        tester,
        () =>
            find.byType(PageToolsHost).evaluate().isNotEmpty &&
            tester.widget<PageToolsHost>(find.byType(PageToolsHost)).document !=
                null);
    return tester.state<PageToolsState>(find.byType(PageToolsHost));
  }

  Future<void> close(WidgetTester tester) async {
    final host = find.byType(PageToolsHost);
    if (host.evaluate().isNotEmpty) {
      bool? saved;
      tester
          .widget<PageToolsHost>(host)
          .saveInk()
          .then((value) => saved = value);
      await until(tester, () => saved != null);
      expect(saved, isTrue);
    }
    await tester.pumpWidget(const SizedBox());
    for (int i = 0; i < 25; i++) {
      await tick(tester);
    }
  }

  testWidgets('comentário é colocado por toque, editado e excluído no editor',
      (tester) async {
    final tools = await editor(tester);
    tools.beginPlacement('comment');
    tools.place(const Rect.fromLTWH(120, 180, 0, 0), tools.widget.document!.id);
    await until(
        tester, () => find.byType(PageCommentDialog).evaluate().isNotEmpty);
    await tester.enterText(
        find.byType(TextField).last, 'Lembrar deste detalhe');
    await tester.pump();
    await tester.tap(find.text('Salvar comentário'));
    await until(tester,
        () => !tools.busy && tools.records.any((r) => r.kind == 'comment'));
    final record = tools.records.firstWhere((r) => r.kind == 'comment');
    expect(record.data['x'], 120);
    expect(record.data['body'], 'Lembrar deste detalhe');
    expect(find.byTooltip('Lembrar deste detalhe'), findsOneWidget);
    tools.editComment(record);
    await until(
        tester, () => find.byType(PageCommentDialog).evaluate().isNotEmpty);
    await tester.enterText(find.byType(TextField).last, 'Detalhe revisado');
    await tester.pump();
    await tester.tap(find.text('Salvar comentário'));
    await until(
        tester,
        () =>
            !tools.busy &&
            tools.records.any((r) => r.title == 'Detalhe revisado'));
    tools.editComment(tools.records.firstWhere((r) => r.id == record.id));
    await until(
        tester, () => find.text('Excluir comentário').evaluate().isNotEmpty);
    await tester.tap(find.text('Excluir comentário'));
    await until(
        tester,
        () =>
            !tools.busy &&
            tools.records.firstWhere((r) => r.id == record.id).deleted);
    expect(find.byTooltip('Detalhe revisado'), findsNothing);
    expect(tester.takeException(), isNull);
    await close(tester);
  });
  testWidgets('abrir espaço na página grava resultado e mantém desfazer',
      (tester) async {
    final tools = await editor(tester);
    final ink = tools.widget.ink!;
    ink.addImageBlock(
        assetId: 'image-not-downloaded',
        sourceName: 'teste',
        width: 100,
        height: 80,
        position: const Offset(100, 300));
    tools.beginPlacement('space');
    tools.place(const Rect.fromLTWH(50, 180, 0, 0), tools.widget.document!.id);
    await until(
        tester, () => find.byType(InsertSpaceDialog).evaluate().isNotEmpty);
    await tester.tap(find.text('Abrir espaço'));
    await until(tester, () => !tools.busy && ink.imageBlocks.single.dy == 426);
    ink.undo();
    expect(ink.imageBlocks.single.dy, 300);
    for (int i = 0; i < 30; i++) {
      await tick(tester);
    }
    bool? savedOk;
    tools.widget.saveInk().then((value) => savedOk = value);
    await until(tester, () => savedOk != null);
    expect(savedOk, isTrue);
    final saved = (await tester
        .runAsync(() => storage.loadPage(tools.widget.document!.id)))!;
    expect(saved.imageBlocks.single.dy, 300);
    await close(tester);
  });
  testWidgets(
      'trecho salvo pelo laço reaparece na biblioteca e insere nova cópia',
      (tester) async {
    final tools = await editor(tester);
    final ink = tools.widget.ink!;
    final block = ink.addTextBlock(const Offset(100, 200),
        pageWidth: ink.canvasSize.width);
    ink.updateTextBlock(block.id, 'Meu cabeçalho');
    selectAll(ink);
    tools.saveFragment();
    await until(tester,
        () => find.text('Nome do trecho manuscrito').evaluate().isNotEmpty);
    await tester.enterText(find.byType(TextField).last, 'Cabeçalho');
    await tester.tap(find.text('Confirmar').last);
    await until(tester,
        () => !tools.busy && tools.records.any((r) => r.kind == 'fragment'));
    final fragment = tools.records.firstWhere((r) => r.kind == 'fragment');
    tools.useResource(fragment);
    await until(tester, () => !tools.busy && ink.textBlocks.length == 2);
    expect(ink.textBlocks.map((b) => b.id).toSet(), hasLength(2));
    ink.undo();
    expect(ink.textBlocks, hasLength(1));
    await close(tester);
  });
  testWidgets(
      'fórmula válida produz PNG, inválida fica no editor, cancelar não insere',
      (tester) async {
    FormulaResult? result;
    await tester.binding.setSurfaceSize(const Size(900, 850));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Builder(
                builder: (context) => TextButton(
                    onPressed: () async {
                      result = await showDialog<FormulaResult>(
                          context: context,
                          builder: (_) => const FormulaEditor());
                    },
                    child: const Text('Abrir'))))));
    await tester.tap(find.text('Abrir'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Fração'));
    await tester.pump();
    expect(find.text(r'\frac{a}{b}'), findsOneWidget);
    await tester.enterText(find.byType(TextField), r'\invalidcommand{');
    await tester.tap(find.text('Inserir / salvar'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Confira a fórmula'), findsOneWidget);
    expect(result, isNull);
    await tester.enterText(
        find.byType(TextField), r'\frac{a}{b} + \sqrt{x^{2}}');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Inserir / salvar'));
    await until(tester, () => result != null);
    expect(result!.png.take(4), [137, 80, 78, 71]);
    expect(result!.size.height, greaterThan(32));
    expect(result!.source, contains('sqrt'));
    await tester.tap(find.text('Abrir'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(result, isNull);
    expect(tester.takeException(), isNull);
  });
  testWidgets('fórmula no editor mantém fonte para reedição e desfazer',
      (tester) async {
    final tools = await editor(tester);
    tools.editFormula();
    await until(tester, () => find.byType(FormulaEditor).evaluate().isNotEmpty);
    Navigator.of(tester.element(find.byType(FormulaEditor))).pop(FormulaResult(
        r'x^2',
        im.encodePng(im.Image(width: 80, height: 40)),
        const Size(80, 40)));
    await until(
        tester, () => !tools.busy && tools.widget.ink!.imageBlocks.isNotEmpty);
    final ink = tools.widget.ink!;
    expect(ink.imageBlocks.single.formula, r'x^2');
    bool? savedOk;
    tools.widget.saveInk().then((value) => savedOk = value);
    await until(tester, () => savedOk != null);
    expect(savedOk, isTrue);
    final saved = (await tester
        .runAsync(() => storage.loadPage(tools.widget.document!.id)))!;
    expect(saved.imageBlocks.single.formula, r'x^2');
    ink.undo();
    expect(ink.imageBlocks, isEmpty);
    ink.redo();
    expect(ink.imageBlocks.single.formula, r'x^2');
    await close(tester);
  });
  test('serviço Android envia conta e validação de destinos, sem nuvem',
      () async {
    StudyAccess.debugSupported = true;
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(StudyAccess.channel, (call) async {
      calls.add(call);
      if (call.method == 'pending') {
        return {'id': 'intent-1', 'owner': 'account-a'};
      }
      if (call.method == 'list') {
        return [
          {'id': 'b', 'at': 20},
          {'id': 'a', 'at': 10}
        ];
      }
      return null;
    });
    await StudyAccess.setOwner('account-a');
    final n = (await storage.loadLibrary()).notebooks.single;
    await StudyAccess.validate(storage);
    expect(calls.last.arguments['owner'], 'account-a');
    expect(
        calls.last.arguments['pages'], contains('${n.id}:${n.pages.first.id}'));
    expect((await StudyAccess.pending())!['id'], 'intent-1');
    expect((await StudyAccess.reminders()).first['id'], 'a');
    await StudyAccess.acknowledge('intent-1');
    expect(calls.last.arguments['id'], 'intent-1');
    await StudyAccess.setOwner('');
    expect(calls.last.arguments['owner'], '');
  });
  testWidgets('lembretes podem ser cancelados e falhas permanecem visíveis',
      (tester) async {
    StudyAccess.debugSupported = true;
    var items = [
      {
        'id': 'one',
        'notebookId': 'n',
        'pageId': 'p',
        'title': 'Revisar biologia',
        'at':
            DateTime.now().add(const Duration(days: 1)).millisecondsSinceEpoch,
        'delivered': false
      }
    ];
    bool fail = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(StudyAccess.channel, (call) async {
      if (call.method == 'status') return true;
      if (call.method == 'list') return items;
      if (call.method == 'delete') {
        if (fail) throw PlatformException(code: 'failed');
        items = [];
      }
      return null;
    });
    await tester
        .pumpWidget(MaterialApp(home: ReviewRemindersScreen(storage: storage)));
    await until(
        tester,
        () =>
            find.text('Revisar biologia').evaluate().isNotEmpty &&
            find.byType(LinearProgressIndicator).evaluate().isEmpty);
    fail = true;
    await tester.tap(find.byTooltip('Cancelar lembrete'));
    await until(
        tester,
        () => find
            .text('Não foi possível cancelar o lembrete.')
            .evaluate()
            .isNotEmpty);
    expect(items, hasLength(1));
    fail = false;
    await tester.tap(find.byTooltip('Cancelar lembrete'));
    await until(
        tester,
        () =>
            find.text('Nenhum lembrete neste aparelho.').evaluate().isNotEmpty);
    expect(items, isEmpty);
    await close(tester);
  });
  for (final allowed in [false, true]) {
    testWidgets('agendamento pede permissão e só salva se permitido: $allowed',
        (tester) async {
      StudyAccess.debugSupported = true;
      final n = (await tester.runAsync(storage.loadLibrary))!.notebooks.single;
      final saved = <Map<String, Object?>>[];
      final calls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(StudyAccess.channel, (call) async {
        calls.add(call.method);
        if (call.method == 'status' || call.method == 'permission') {
          return allowed;
        }
        if (call.method == 'list') return saved;
        if (call.method == 'save') {
          saved.add({
            ...Map<String, Object?>.from(call.arguments as Map),
            'id': 'new-reminder'
          });
        }
        return null;
      });
      await tester.binding.setSurfaceSize(const Size(900, 850));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(MaterialApp(
          home: ReviewRemindersScreen(
              storage: storage,
              initial: NotebookTarget(n.id, 'Revisar esta página',
                  pageId: n.pages.first.id))));
      await until(tester,
          () => find.byType(LinearProgressIndicator).evaluate().isEmpty);
      await tester.tap(find.text('Novo lembrete'));
      await until(
          tester, () => find.byType(DatePickerDialog).evaluate().isNotEmpty);
      await tester.tap(find.text('OK'));
      await until(
          tester, () => find.byType(TimePickerDialog).evaluate().isNotEmpty);
      await tester.tap(find.text('OK'));
      await until(
          tester,
          () =>
              calls.contains('permission') &&
              find.byType(LinearProgressIndicator).evaluate().isEmpty);
      if (allowed) {
        expect(saved, hasLength(1));
        expect(saved.single['pageId'], n.pages.first.id);
        expect(saved.single['at'] as int,
            greaterThan(DateTime.now().millisecondsSinceEpoch));
      } else {
        expect(saved, isEmpty);
        expect(find.textContaining('Notificações bloqueadas.'), findsOneWidget);
      }
      await close(tester);
    });
  }
  testWidgets('configurar widget solicita caderno antes de chamar Android',
      (tester) async {
    StudyAccess.debugSupported = true;
    Map<Object?, Object?>? config;
    final n = (await tester.runAsync(storage.loadLibrary))!.notebooks.single;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(StudyAccess.channel, (call) async {
      if (call.method == 'widget') {
        config = call.arguments as Map<Object?, Object?>;
        return false;
      }
      return null;
    });
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Builder(
                builder: (context) => TextButton(
                    onPressed: () => configureStudyWidget(context, storage),
                    child: const Text('Widget'))))));
    await tester.tap(find.text('Widget'));
    await until(tester, () => find.text(n.title).evaluate().isNotEmpty);
    expect(config, isNull);
    await tester.tap(find.text(n.title));
    await until(tester, () => config != null);
    expect(config!['notebookId'], n.id);
    expect(find.textContaining('mantenha pressionado'), findsOneWidget);
    await close(tester);
  });
  testWidgets('atalho externo respeita salvamento antes de abrir outra aba',
      (tester) async {
    final controller = NotebookTabsController();
    bool saveAllowed = false;
    await tester.pumpWidget(MaterialApp(
        home: NotebookTabsScreen(
            storage: storage,
            controller: controller,
            initialTarget: const NotebookTarget('n', 'Primeira', pageId: 'one'),
            onAutoSync: () async => null,
            builder: (target, _) => Builder(builder: (context) {
                  WorkspaceTabScope.of(context)!
                      .session
                      .register('guard', () async => saveAllowed);
                  return Text(target.title);
                }))));
    await tester.pumpAndSettle();
    final target = const NotebookTarget('n', 'Segunda', pageId: 'two');
    expect(await controller.open(target), isFalse);
    saveAllowed = true;
    expect(await controller.open(target), isTrue);
    await tester.pumpAndSettle();
    expect(find.text('Segunda'), findsWidgets);
    await close(tester);
  });
}
