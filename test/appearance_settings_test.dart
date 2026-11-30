import 'dart:convert';
import 'dart:io';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inksync/src/editor/ink_canvas.dart';
import 'package:inksync/src/editor/ink_controller.dart';
import 'package:inksync/src/editor/paper_picker_sheet.dart';
import 'package:inksync/src/editor/pen_settings_sheet.dart';
import 'package:inksync/src/model/favorite_pen.dart';
import 'package:inksync/src/model/ink_document.dart';
import 'package:inksync/src/model/pen_response.dart';
import 'package:inksync/src/storage/favorite_pen_store.dart';
import 'package:inksync/src/storage/notebook_storage.dart';

class _MemoryPens implements FavoritePenPersistence {
  String? data;
  @override
  Future<String?> read() async => data;
  @override
  Future<void> write(String contents) async => data = contents;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const paper = PaperAppearance(
      spacing: 64,
      lineWidth: 2,
      lineColor: 0x886688AA,
      margin: 120,
      showMargin: false,
      template: PaperTemplate.cornell);

  test('aparência sobrevive a salvamento, renomeação, cópia e importação',
      () async {
    final dir = await Directory.systemTemp.createTemp('inksync-paper-');
    final otherDir =
        await Directory.systemTemp.createTemp('inksync-paper-remote-');
    try {
      final storage =
          NotebookStorage(documentsDirectoryProvider: () async => dir);
      final library = await storage.loadLibrary();
      final notebook = library.notebooks.first;
      final page = notebook.pages.first;
      final document = InkDocument(
          id: page.id,
          title: page.title,
          strokes: const [],
          updatedAt: DateTime.now().toUtc(),
          paper: paper,
          paperColorValue: 0xFF223344);
      await storage.savePage(notebook.id, document);
      await storage.renamePage(notebook.id, page.id, 'Personalizada');
      final copy = await storage.duplicatePage(notebook.id, page.id);
      expect((await storage.loadPage(copy.id)).paper, paper);
      final other =
          NotebookStorage(documentsDirectoryProvider: () async => otherDir);
      await other.importSnapshot(await storage.exportSnapshot());
      expect((await other.loadPage(page.id)).paper, paper);
      expect((await other.loadPage(page.id)).paperColorValue, 0xFF223344);
      final legacy = document.toJson()..remove('paper');
      expect(InkDocument.decode(jsonEncode(legacy)).paper,
          const PaperAppearance());
    } finally {
      await dir.delete(recursive: true);
      await otherDir.delete(recursive: true);
    }
  });

  test(
      'texto usa espaçamento personalizado inclusive após consultar cache antigo',
      () {
    const block = InkTextBlock(
        id: 'a', text: 'Primeira\nSegunda', dx: 80, dy: 35, width: 400);
    final old = inkTextBlockBounds(block, alignedToPaper: true);
    final updated =
        inkTextBlockBounds(block, alignedToPaper: true, paper: paper);
    expect(updated.height, greaterThan(old.height));
    expect(inkTextBlockBounds(block, alignedToPaper: true).height, old.height);
    final top = snapTypedTextTopToPaper(180, PaperStyle.grid,
        minTop: 24, maxTop: 1600, paper: paper);
    final baseline = inkTextBaselineOffsetFor(32, true, paper: paper);
    expect((top + baseline) % paper.spacing, closeTo(0, .001));
    expect(
        paperLines(PaperStyle.grid, const Size(1000, 1400), paper)
            .where((line) => line.start.dy == 64 && line.end.dy == 64),
        hasLength(1));
  });

  testWidgets(
      'página tem prévia, cancelar não altera e aplicar permite desfazer',
      (tester) async {
    final controller = InkController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Builder(
                builder: (context) => TextButton(
                    onPressed: () => showPaperPickerSheet(context, controller),
                    child: const Text('Abrir'))))));
    await tester.tap(find.text('Abrir'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cornell'));
    await tester.pumpAndSettle();
    expect(controller.paper.template, PaperTemplate.standard);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(controller.canUndo, false);
    await tester.tap(find.text('Abrir'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Duas colunas'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('apply-paper')));
    await tester.pumpAndSettle();
    expect(controller.paper.template, PaperTemplate.twoColumns);
    controller.undo();
    expect(controller.paper.template, PaperTemplate.standard);
    controller.redo();
    expect(controller.paper.template, PaperTemplate.twoColumns);
    expect(tester.takeException(), isNull);
  });

  test('favorita guarda nome, resposta e transparência real do traço',
      () async {
    final disk = _MemoryPens();
    final store = FavoritePenStore(persistence: disk);
    await store.load();
    const response = PenResponse(
        sensitivity: 2, minimum: .1, maximum: .8, opacity: .4, smoothing: 0);
    const pen = FavoritePen(
        style: InkStrokeStyle.fountain,
        color: Colors.blue,
        width: 6,
        name: 'Títulos',
        response: response);
    await store.replace(1, pen);
    final restored = FavoritePenStore(persistence: disk);
    await restored.load();
    final controller = InkController()..useFavoritePen(restored.pens[1]);
    expect(restored.pens[1].name, 'Títulos');
    expect(controller.effectivePenResponse, response);
    controller.begin(const PointerDownEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(50, 50),
        pressure: .25,
        pressureMin: 0,
        pressureMax: 1));
    expect(controller.livePainterForLayer(0).draftColor.a, closeTo(.4, .01));
    controller.end(const PointerUpEvent(
        kind: PointerDeviceKind.stylus, position: Offset(50, 50)));
    final stroke = controller.strokes.single;
    expect(stroke.color.a, closeTo(.4, .01));
    expect(stroke.points.first.pressure, closeTo(response.map(.25), .001));
    controller.setPenResponse(const PenResponse(opacity: 1));
    expect(stroke.color.a, closeTo(.4, .01));
    controller.dispose();
    store.dispose();
    restored.dispose();
  });

  testWidgets(
      'painel de caneta aplica opacidade e testa com mouse sem marcar página',
      (tester) async {
    final controller = InkController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Builder(
                builder: (context) => TextButton(
                    onPressed: () => showPenSettingsSheet(context, controller),
                    child: const Text('Abrir'))))));
    await tester.tap(find.text('Abrir'));
    await tester.pumpAndSettle();
    final slider = tester
        .widget<Slider>(find.byKey(const ValueKey('advanced-pen-opacity')));
    slider.onChanged!(.5);
    await tester.pumpAndSettle();
    final pad = find.byKey(const ValueKey('advanced-pen-pad'));
    await tester.ensureVisible(pad);
    await tester.pumpAndSettle();
    final pointer = await tester.startGesture(tester.getCenter(pad),
        kind: PointerDeviceKind.mouse);
    await pointer.moveBy(const Offset(20, 10));
    await pointer.up();
    await tester.pump();
    expect(controller.strokes, isEmpty);
    await tester.tap(find.byKey(const ValueKey('apply-pen')));
    await tester.pumpAndSettle();
    expect(controller.effectivePenResponse.opacity, .5);
    expect(tester.takeException(), isNull);
  });
}
