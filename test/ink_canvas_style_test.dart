import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inksync/src/editor/ink_canvas.dart';
import 'package:inksync/src/model/ink_document.dart';

void main() {
  test('encaixa texto nas linhas da folha pautada', () {
    final double top = snapTypedTextTopToPaper(
      96,
      PaperStyle.ruled,
      minTop: 24,
      maxTop: 1828,
    );

    expect(top + inkTextBaselineOffset, 112);
  });

  test('encaixa texto nas linhas da folha quadriculada até no rodapé', () {
    final double middle = snapTypedTextTopToPaper(
      120,
      PaperStyle.grid,
      minTop: 24,
      maxTop: 1828,
    );
    final double bottom = snapTypedTextTopToPaper(
      1895,
      PaperStyle.grid,
      minTop: 24,
      maxTop: 1828,
    );

    expect(middle + inkTextBaselineOffset, 126);
    expect(
      (bottom + inkTextBaselineOffset) % inkPaperLineSpacing,
      0,
    );
    expect(bottom, lessThanOrEqualTo(1828));
  });

  test('mantém posicionamento livre em folha branca ou pontilhada', () {
    for (final PaperStyle style in <PaperStyle>[
      PaperStyle.blank,
      PaperStyle.dotted,
    ]) {
      expect(
        snapTypedTextTopToPaper(
          123.5,
          style,
          minTop: 24,
          maxTop: 1828,
        ),
        123.5,
      );
    }
  });

  test('move sobreposição para o ponto livre mais próximo da mesma linha', () {
    const InkTextBlock existing = InkTextBlock(
      id: 'first',
      text: 'Oi',
      dx: 24,
      dy: 35,
      width: 360,
    );

    final InkTextPlacement? occupied = findAvailableTextPlacement(
      desiredPosition: const Offset(40, 70),
      pageSize: const Size(1400, 1900),
      paperStyle: PaperStyle.ruled,
      alignedToPaper: true,
      existingBlocks: const <InkTextBlock>[existing],
    );
    final InkTextPlacement? free = findAvailableTextPlacement(
      desiredPosition: const Offset(180, 70),
      pageSize: const Size(1400, 1900),
      paperStyle: PaperStyle.ruled,
      alignedToPaper: true,
      existingBlocks: const <InkTextBlock>[existing],
    );

    final Rect existingBounds = inkTextBlockBounds(
      existing,
      alignedToPaper: true,
    );
    expect(occupied, isNotNull);
    expect(occupied!.position.dy, 35);
    expect(
      occupied.position.dx,
      greaterThanOrEqualTo(
        existingBounds.right + inkTextBlockHorizontalGap,
      ),
    );
    expect(free, isNotNull);
    expect(free!.position, const Offset(180, 35));
    expect(free.width, 1196);
    expect(
      inkTextBlockBounds(existing, alignedToPaper: true).width,
      lessThan(existing.width),
    );
    expect(
      inkTextBlockEditingWidth(
        existing,
        existingBlocks: const <InkTextBlock>[existing],
        alignedToPaper: true,
      ),
      existing.width,
    );
  });

  test('reduz a nova área até o próximo texto da mesma linha', () {
    const InkTextBlock existing = InkTextBlock(
      id: 'right',
      text: 'Texto à direita',
      dx: 400,
      dy: 35,
      width: 300,
    );

    final InkTextPlacement? placement = findAvailableTextPlacement(
      desiredPosition: const Offset(100, 70),
      pageSize: const Size(1400, 1900),
      paperStyle: PaperStyle.ruled,
      alignedToPaper: true,
      existingBlocks: const <InkTextBlock>[existing],
    );

    expect(placement, isNotNull);
    expect(placement!.width, 288);
  });

  test('texto usa a linha inteira quando não há outro texto à direita', () {
    const InkTextBlock block = InkTextBlock(
      id: 'expand',
      text: 'Texto existente',
      dx: 100,
      dy: 35,
      width: 360,
    );

    expect(
      inkTextBlockMaximumWidth(
        block,
        existingBlocks: const <InkTextBlock>[block],
        alignedToPaper: true,
        pageWidth: 1400,
      ),
      1276,
    );
  });

  test('impede nova linha de crescer por cima de outro texto', () {
    const InkTextBlock below = InkTextBlock(
      id: 'below',
      text: 'Texto de baixo',
      dx: 24,
      dy: 77,
      width: 360,
    );
    const InkTextBlock candidate = InkTextBlock(
      id: 'editing',
      text: 'Primeira linha\nSegunda linha',
      dx: 24,
      dy: 35,
      width: 360,
    );

    expect(
      typedTextWouldOverlap(
        candidate: candidate,
        existingBlocks: const <InkTextBlock>[below],
        alignedToPaper: true,
      ),
      isTrue,
    );
  });

  testWidgets('pontas permanecem diferentes com espessura máxima',
      (WidgetTester tester) async {
    final List<Uint8List> rendered =
        (await tester.runAsync<List<Uint8List>>(() async {
      final List<Uint8List> images = <Uint8List>[];
      for (final InkStrokeStyle style in <InkStrokeStyle>[
        InkStrokeStyle.ballpoint,
        InkStrokeStyle.fountain,
        InkStrokeStyle.pencil,
        InkStrokeStyle.marker,
      ]) {
        images.add(await _renderStyle(style));
      }
      return images;
    }))!;

    for (int first = 0; first < rendered.length; first++) {
      for (int second = first + 1; second < rendered.length; second++) {
        expect(
          _differentPixels(rendered[first], rendered[second]),
          greaterThan(150),
          reason: 'Os estilos $first e $second ficaram visualmente parecidos.',
        );
      }
    }
  });
}

Future<Uint8List> _renderStyle(InkStrokeStyle style) async {
  final List<InkPoint> points = <InkPoint>[
    _point(18, 72, 0.15, 1),
    _point(48, 34, 0.35, 2),
    _point(82, 70, 0.58, 3),
    _point(120, 28, 0.82, 4),
    _point(162, 66, 1, 5),
  ];
  final InkCanvasPainter painter = InkCanvasPainter(
    strokes: <InkStroke>[
      InkStroke(
        id: style.name,
        colorValue: 0xFF202124,
        width: 12,
        style: style,
        points: points,
      ),
    ],
    draftPoints: const <InkPoint>[],
    draftColor: Colors.black,
    draftWidth: 12,
    paintPaper: false,
  );
  final ui.PictureRecorder recorder = ui.PictureRecorder();
  painter.paint(Canvas(recorder), const Size(180, 100));
  final ui.Picture picture = recorder.endRecording();
  final ui.Image image = await picture.toImage(180, 100);
  final ByteData data =
      (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
  final Uint8List bytes = Uint8List.fromList(data.buffer.asUint8List());
  image.dispose();
  picture.dispose();
  return bytes;
}

InkPoint _point(double dx, double dy, double pressure, int timeMicros) =>
    InkPoint(
      dx: dx,
      dy: dy,
      pressure: pressure,
      tilt: 0,
      timeMicros: timeMicros,
    );

int _differentPixels(Uint8List first, Uint8List second) {
  int different = 0;
  for (int index = 0; index < first.length; index += 4) {
    final int delta = (first[index] - second[index]).abs() +
        (first[index + 1] - second[index + 1]).abs() +
        (first[index + 2] - second[index + 2]).abs() +
        (first[index + 3] - second[index + 3]).abs();
    if (delta > 12) different++;
  }
  return different;
}
