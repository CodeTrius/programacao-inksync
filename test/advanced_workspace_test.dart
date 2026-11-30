import 'dart:convert';
import 'dart:io';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inksync/src/editor/ink_controller.dart';
import 'package:inksync/src/editor/image_text_service.dart';
import 'package:inksync/src/model/ink_document.dart';
import 'package:inksync/src/model/workspace_record.dart';
import 'package:inksync/src/search/handwriting_index.dart';
import 'package:inksync/src/search/notebook_search_service.dart';
import 'package:inksync/src/storage/notebook_storage.dart';
import 'package:inksync/src/workspace/page_layers.dart';
import 'package:inksync/src/workspace/review_schedule.dart';
import 'package:inksync/src/workspace/recognition_review_dialog.dart';

InkStroke stroke(String id, {String layer = 'default', String? group}) =>
    InkStroke(
        id: id,
        layerId: layer,
        groupId: group,
        colorValue: 0xFF000000,
        width: 3,
        points: [
          for (int x = 20; x <= 40; x += 5)
            InkPoint(
                dx: x.toDouble(), dy: 20, pressure: .5, tilt: 0, timeMicros: x)
        ]);
const block =
    InkTextBlock(id: 'text', text: 'Texto', dx: 80, dy: 70, width: 120);
const picture = InkImageBlock(
    id: 'image',
    assetId: 'image-12345678',
    sourceName: 'foto',
    dx: 250,
    dy: 70,
    width: 60,
    height: 60);
void select(InkController ink,
    {Rect rect = const Rect.fromLTWH(10, 10, 350, 160)}) {
  ink.clearSelection();
  ink.selectTool(EditorTool.lasso);
  ink.begin(
      PointerDownEvent(kind: PointerDeviceKind.stylus, position: rect.topLeft));
  for (final p in [rect.topRight, rect.bottomRight, rect.bottomLeft]) {
    ink.update(PointerMoveEvent(kind: PointerDeviceKind.stylus, position: p));
  }
  ink.end(
      PointerUpEvent(kind: PointerDeviceKind.stylus, position: rect.topLeft));
}

WorkspaceRecord layer(String page, String id,
        {bool visible = true, bool locked = false}) =>
    WorkspaceRecord(
        id: 'layer-$page-$id',
        kind: 'layer',
        title: 'Camada $id',
        pageId: page,
        updatedAt: DateTime.utc(2026),
        data: {'layerId': id, 'visible': visible, 'locked': locked});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('camadas e grupos preservados no formato e arquivos antigos aceitos',
      () {
    final s = stroke('s', layer: 'l', group: 'g');
    expect(InkStroke.fromJson(s.toJson()).groupId, 'g');
    final old = s.toJson()
      ..remove('layerId')
      ..remove('groupId');
    expect(InkStroke.fromJson(old).layerId, 'default');
    expect(InkStroke.fromJson(old).groupId, isNull);
    final t = block.copyWith(layerId: 'l', groupId: 'g');
    expect(InkTextBlock.fromJson(t.toJson()).groupId, 'g');
    expect(t.copyWith(groupId: null).groupId, isNull);
    final p = picture.copyWith(layerId: 'l', groupId: 'g');
    expect(InkImageBlock.fromJson(p.toJson()).layerId, 'l');
    expect(p.copyWith(groupId: null).groupId, isNull);
  });
  test(
      'camada oculta sai da renderização, não do documento ou exportação bruta',
      () {
    final ink = InkController()
      ..load([stroke('a', layer: 'oculta'), stroke('b')],
          textBlocks: [block.copyWith(layerId: 'oculta')],
          imageBlocks: [picture.copyWith(layerId: 'oculta')]);
    addTearDown(ink.dispose);
    applyPageLayers(ink, [layer('p', 'oculta', visible: false)], 'p');
    expect(ink.normalStrokes.map((s) => s.id), ['b']);
    expect(ink.visibleTextBlocks, isEmpty);
    expect(ink.visibleImageBlocks, isEmpty);
    expect(ink.strokes.length, 2);
    expect(ink.textBlocks.length, 1);
    expect(ink.imageBlocks.length, 1);
    final doc = InkDocument(
        id: 'p',
        title: 'Página',
        strokes: ink.strokes,
        textBlocks: ink.textBlocks,
        imageBlocks: ink.imageBlocks,
        updatedAt: DateTime.utc(2026));
    final visible =
        visibleDocument(doc, [layer('p', 'oculta', visible: false)]);
    expect(visible.strokes.single.id, 'b');
    expect(visible.textBlocks, isEmpty);
    expect(doc.strokes, hasLength(2));
  });
  test('bloqueio protege texto, imagem, borracha, laço, limpar e desfazer', () {
    final ink = InkController()
      ..load([stroke('s')], textBlocks: [block], imageBlocks: [picture]);
    addTearDown(ink.dispose);
    ink.updateTextBlock('text', 'Alterado');
    ink.configureLayers(hidden: {}, locked: {'default'});
    expect(ink.canUndo, isFalse);
    ink.updateTextBlock('text', 'Indevido');
    ink.removeTextBlock('text');
    ink.selectImage('image');
    ink.deleteSelectedImage();
    ink.selectTool(EditorTool.eraser);
    ink.begin(const PointerDownEvent(
        kind: PointerDeviceKind.stylus, position: Offset(30, 20)));
    ink.end(const PointerUpEvent(
        kind: PointerDeviceKind.stylus, position: Offset(30, 20)));
    select(ink);
    expect(ink.hasSelection, isFalse);
    ink.clear();
    expect(ink.canUndo, isFalse);
    expect(ink.strokes, hasLength(1));
    expect(ink.textBlocks.single.text, 'Alterado');
    expect(ink.imageBlocks, hasLength(1));
    ink.chooseLayer('nova');
    final added = ink.addTextBlock(const Offset(400, 300), pageWidth: 1400);
    expect(added.layerId, 'nova');
  });
  test(
      'grupo conjunto persiste, expande laço parcial e duplica sem associar original',
      () {
    final ink = InkController()
      ..load([stroke('s')], textBlocks: [block], imageBlocks: [picture]);
    addTearDown(ink.dispose);
    select(ink);
    expect(ink.selectedObjectIds, {'s', 'text', 'image'});
    ink.groupSelection();
    final group = ink.strokes.single.groupId;
    expect(group, isNotNull);
    expect(ink.textBlocks.single.groupId, group);
    expect(ink.imageBlocks.single.groupId, group);
    ink.undo();
    expect(ink.strokes.single.groupId, isNull);
    ink.redo();
    select(ink, rect: const Rect.fromLTWH(10, 10, 40, 30));
    expect(ink.selectedObjectIds, {'s', 'text', 'image'});
    ink.moveSelectionToLayer('nova');
    expect(ink.imageBlocks.single.layerId, 'nova');
    ink.chooseLayer('copias');
    ink.duplicateSelection();
    expect(ink.strokes.last.groupId, isNot(group));
    expect(ink.strokes.last.groupId, ink.textBlocks.last.groupId);
    expect(ink.strokes.last.layerId, 'copias');
    ink.groupSelection(ungroup: true);
    expect(ink.strokes.last.groupId, isNull);
    expect(ink.strokes.first.groupId, group);
    final serialized = InkDocument(
        id: 'p',
        title: '',
        strokes: ink.strokes,
        textBlocks: ink.textBlocks,
        imageBlocks: ink.imageBlocks,
        updatedAt: DateTime.utc(2026));
    final reloaded = InkDocument.decode(serialized.encode());
    ink.load(reloaded.strokes,
        textBlocks: reloaded.textBlocks, imageBlocks: reloaded.imageBlocks);
    expect(ink.strokes.first.groupId, group);
  });
  test(
      'grupo com membro bloqueado não pode ser alterado parcialmente pelo laço',
      () {
    final ink = InkController()
      ..load([stroke('s', group: 'g')],
          imageBlocks: [picture.copyWith(groupId: 'g', layerId: 'locked')]);
    addTearDown(ink.dispose);
    ink.configureLayers(hidden: {}, locked: {'locked'});
    select(ink);
    expect(ink.hasSelection, isFalse);
  });
  test('OCR insere sem sobreposição e desfaz em uma operação', () {
    final ink = InkController()
      ..load([stroke('s')],
          textBlocks: [block],
          imageBlocks: [picture],
          canvasSize: const Size(600, 600));
    addTearDown(ink.dispose);
    expect(ink.insertExtractedText('Texto extraído'), isTrue);
    expect(ink.textBlocks.last.text, 'Texto extraído');
    expect(ink.imageBlocks.single, picture);
    ink.undo();
    expect(ink.textBlocks, [block]);
    ink.redo();
    expect(ink.textBlocks, hasLength(2));
    ink.configureLayers(hidden: {}, locked: {'default'});
    expect(ink.insertExtractedText('Não inserir'), isFalse);
  });
  test(
      'programação usa UTC, repetição curta, progressão e exclui cartões apagados',
      () {
    final now = DateTime.utc(2026, 10, 15, 23, 58);
    final card = WorkspaceRecord(
        id: 'card',
        kind: 'review',
        title: 'Resposta',
        notebookId: 'b',
        pageId: 'p',
        updatedAt: now);
    final again = ReviewSchedule.rate(card, null, ReviewRating.again, now);
    expect(ReviewSchedule.dueAt(again), now.add(const Duration(minutes: 10)));
    final hard = ReviewSchedule.rate(card, again, ReviewRating.hard, now);
    expect(ReviewSchedule.dueAt(hard), now.add(const Duration(days: 1)));
    final easy = ReviewSchedule.rate(card, hard, ReviewRating.easy, now);
    expect(easy.data['intervalDays'], 3);
    expect(ReviewSchedule.dueCards([card, easy], now, existingPageIds: {'p'}),
        isEmpty);
    expect(
        ReviewSchedule.dueCards([card, easy], now.add(const Duration(days: 3)),
            existingPageIds: {'p'}),
        [card]);
    expect(
        ReviewSchedule.dueCards([card.copyWith(deleted: true)], now,
            existingPageIds: {'p'}),
        isEmpty);
    expect(ReviewSchedule.dueCards([card], now, existingPageIds: {}), isEmpty);
  });
  test('índice manuscrito sincroniza e invalida quando os traços mudam',
      () async {
    final dir =
        await Directory.systemTemp.createTemp('inksync-handwriting-index-');
    addTearDown(() => dir.delete(recursive: true));
    final storage =
        NotebookStorage(documentsDirectoryProvider: () async => dir);
    final book = (await storage.loadLibrary()).notebooks.single;
    final page = book.pages.single;
    final doc = InkDocument(
        id: page.id,
        title: page.title,
        strokes: [stroke('s')],
        updatedAt: DateTime.now().toUtc());
    await storage.savePage(book.id, doc);
    await storage.saveResource(WorkspaceRecord(
        id: 'handwriting-index-${page.id}',
        kind: 'handwriting-index',
        title: '',
        pageId: page.id,
        updatedAt: DateTime.now().toUtc(),
        data: {
          'text': 'Mitocôndria',
          'fingerprint': handwritingFingerprint(doc.strokes)
        }));
    final index =
        await NotebookSearchIndex.build(storage, await storage.loadLibrary());
    expect(index.search('mitocondria').single.pageId, page.id);
    expect(jsonDecode(await storage.exportSnapshot())['resources'], isNotEmpty);
    expect(
        indexedHandwriting(
            InkDocument(
                id: page.id, title: '', strokes: [], updatedAt: DateTime.now()),
            await storage.loadResources()),
        isEmpty);
  });
  test('modelo preserva definições de camadas para a nova página', () async {
    final dir =
        await Directory.systemTemp.createTemp('inksync-layer-template-');
    addTearDown(() => dir.delete(recursive: true));
    final storage =
        NotebookStorage(documentsDirectoryProvider: () async => dir);
    final book = (await storage.loadLibrary()).notebooks.single;
    final doc = InkDocument(
        id: 'source',
        title: '',
        strokes: [stroke('s', layer: 'custom')],
        updatedAt: DateTime.now());
    final template = WorkspaceRecord(
        id: 'template',
        kind: 'template',
        title: 'Modelo',
        updatedAt: DateTime.now(),
        data: {
          'document': doc.toJson(),
          'layers': [layer(doc.id, 'custom', locked: true).toJson()]
        });
    final page = await storage.createPageFromTemplate(book.id, template);
    final saved = pageLayers(await storage.loadResources(), page.id);
    expect(saved.single.data['locked'], isTrue);
    expect(saved.single.pageId, page.id);
  });
  test('serviço OCR usa canal nativo e retorna texto', () async {
    const channel = MethodChannel('inksync/test-ocr');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'recognize');
      expect((call.arguments as Map)['path'], 'test.img');
      return '  texto  ';
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));
    expect(await const ImageTextService(channel: channel).recognize('test.img'),
        'texto');
  });
  testWidgets('OCR exige revisão e cancelar não insere texto', (tester) async {
    String? result;
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (context) => TextButton(
                onPressed: () async {
                  result = await showDialog<String>(
                      context: context,
                      builder: (_) => RecognitionReviewDialog(
                          title: 'OCR',
                          confirmLabel: 'Inserir',
                          recognize: () async => 'Texto reconhecido'));
                },
                child: const Text('Abrir')))));
    await tester.tap(find.text('Abrir'));
    await tester.pumpAndSettle();
    expect(find.text('Texto reconhecido'), findsOneWidget);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(result, isNull);
  });
}
