import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inksync/src/editor/ink_canvas.dart';
import 'package:inksync/src/editor/ink_controller.dart';
import 'package:inksync/src/editor/ink_image_layer.dart';
import 'package:inksync/src/model/ink_document.dart';
import 'package:inksync/src/storage/notebook_storage.dart';

class _CountingPainter extends InkCanvasPainter {
  _CountingPainter(this.onPaint)
      : super(
            strokes: const [],
            draftPoints: const [],
            draftColor: Colors.black,
            draftWidth: 3);
  final VoidCallback onPaint;
  @override
  void paint(Canvas canvas, Size size) {
    onPaint();
    super.paint(canvas, size);
  }
}

class _CountingStorage extends NotebookStorage {
  _CountingStorage()
      : super(documentsDirectoryProvider: () async => Directory.systemTemp);
  int imageLookups = 0;
  @override
  Future<File?> findImageAsset(String assetId) async {
    imageLookups++;
    return null;
  }
}

void main() {
  test('reutiliza medidas apenas para o mesmo bloco imutável e tipo de pauta',
      () {
    const block =
        InkTextBlock(id: 'text', text: 'Olá', dx: 100, dy: 100, width: 600);
    final aligned = inkTextBlockBounds(block, alignedToPaper: true);
    expect(identical(aligned, inkTextBlockBounds(block, alignedToPaper: true)),
        isTrue);
    final free = inkTextBlockBounds(block, alignedToPaper: false);
    expect(identical(aligned, free), isFalse);
    expect(identical(free, inkTextBlockBounds(block, alignedToPaper: false)),
        isTrue);
    final longer = inkTextBlockBounds(block.copyWith(text: 'Olá, texto maior'),
        alignedToPaper: true);
    expect(longer.width, greaterThan(aligned.width));
    final moved =
        inkTextBlockBounds(block.copyWith(dx: 300), alignedToPaper: true);
    expect(moved.left, 300);
    expect(moved.width, aligned.width);
  });

  test('repinta quando tinta, borracha, seleção, papel ou rascunho mudam', () {
    final controller = InkController();
    InkCanvasPainter painter(
            {List<InkStroke> strokes = const [],
            List<InkPoint> draft = const [],
            Set<String> selected = const {},
            Color paper = Colors.white,
            List<Offset> lasso = const [],
            Rect? selection,
            List<InkStroke> laser = const []}) =>
        InkCanvasPainter(
            strokes: strokes,
            draftPoints: draft,
            selectedStrokeIds: selected,
            paperColor: paper,
            lassoPoints: lasso,
            selectionBounds: selection,
            laserStrokes: laser,
            draftColor: Colors.black,
            draftWidth: 3);
    const point = InkPoint(dx: 1, dy: 2, pressure: 1, tilt: 0, timeMicros: 0);
    final stroke = InkStroke(
        id: 'stroke', colorValue: 0xFF000000, width: 3, points: const [point]);
    final original = painter(strokes: [stroke]);
    expect(painter(strokes: [stroke]).shouldRepaint(original), isFalse);
    expect(painter().shouldRepaint(original), isTrue);
    expect(painter(strokes: [stroke], draft: [point]).shouldRepaint(original),
        isTrue);
    expect(
        painter(strokes: [stroke], selected: {'stroke'})
            .shouldRepaint(original),
        isTrue);
    expect(
        painter(strokes: [stroke], paper: Colors.yellow)
            .shouldRepaint(original),
        isTrue);
    expect(
        painter(strokes: [stroke], lasso: [Offset.zero])
            .shouldRepaint(original),
        isTrue);
    expect(
        painter(strokes: [stroke], selection: const Rect.fromLTWH(0, 0, 10, 10))
            .shouldRepaint(original),
        isTrue);
    expect(painter(strokes: [stroke], laser: [stroke]).shouldRepaint(original),
        isTrue);
    controller.load([stroke]);
    final beforeText = painter(strokes: controller.normalStrokes);
    final text = controller.addTextBlock(const Offset(50, 50), pageWidth: 600);
    controller.updateTextBlock(text.id, 'Digitação sem redesenhar tinta');
    expect(painter(strokes: controller.normalStrokes).shouldRepaint(beforeText),
        isFalse);
    controller.dispose();
  });

  testWidgets('digitar e piscar o cursor não repintam a camada da folha',
      (tester) async {
    int paints = 0;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: StatefulBuilder(
      builder: (context, setState) => Stack(children: [
        Positioned.fill(
            child: InkCanvasLayer(painter: _CountingPainter(() => paints++))),
        Positioned(
            left: 24,
            top: 60,
            width: 500,
            child: RepaintBoundary(
                child: TextField(onChanged: (_) => setState(() {})))),
      ]),
    ))));
    final int initialPaints = paints;
    expect(initialPaints, greaterThan(0));
    for (final text in ['A', 'AB', 'ABC']) {
      await tester.enterText(find.byType(TextField), text);
      await tester.pump();
    }
    await tester.pump(const Duration(milliseconds: 550));
    expect(paints, initialPaints);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'rebuild de texto não relê imagens; chegada de arquivo invalida o cache',
      (tester) async {
    final storage = _CountingStorage();
    final controller = InkController();
    controller.load(const [], imageBlocks: const [
      InkImageBlock(
          id: 'image',
          assetId: 'asset',
          sourceName: 'foto.png',
          dx: 20,
          dy: 20,
          width: 100,
          height: 100)
    ]);
    Widget scene() => MaterialApp(
        home: SizedBox(
            width: 600,
            height: 600,
            child: InkImageLayer(storage: storage, controller: controller)));
    await tester.pumpWidget(scene());
    await tester.pump();
    expect(storage.imageLookups, 1);
    for (int i = 0; i < 5; i++) {
      await tester.pumpWidget(scene());
      await tester.pump();
    }
    expect(storage.imageLookups, 1);
    storage.assetChanges.value++;
    await tester.pump();
    await tester.pump();
    expect(storage.imageLookups, 2);
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });
}
