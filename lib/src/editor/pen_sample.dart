import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../model/ink_document.dart';
import '../model/pen_response.dart';
import 'ink_canvas.dart';

/// Uses the same renderer as saved ink, including pressure and nib settings.
class PenSample extends StatelessWidget {
  const PenSample(
      {required this.style,
      required this.color,
      required this.width,
      required this.response,
      super.key});
  final InkStrokeStyle style;
  final Color color;
  final double width;
  final PenResponse response;
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (_, bounds) {
        final points = List.generate(70, (i) {
          final t = i / 69;
          return InkPoint(
              dx: 12 + (bounds.maxWidth - 24) * t,
              dy: bounds.maxHeight / 2 +
                  math.sin(t * math.pi * 3) * bounds.maxHeight * .2,
              pressure: response.map(.05 + .95 * math.sin(t * math.pi)),
              tilt: 0,
              timeMicros: i);
        });
        return ClipRect(
            child: CustomPaint(
                size: Size(bounds.maxWidth, bounds.maxHeight),
                painter: InkCanvasPainter(
                    strokes: [
                      InkStroke(
                          id: 'sample',
                          colorValue: color
                              .withValues(
                                  alpha: response.opacity *
                                      (style == InkStrokeStyle.highlighter
                                          ? .35
                                          : 1))
                              .toARGB32(),
                          width: style == InkStrokeStyle.highlighter
                              ? width * 4.5
                              : width,
                          points: points,
                          style: style,
                          brush: response.brush)
                    ],
                    draftPoints: const [],
                    draftColor: color,
                    draftWidth: width,
                    paintPaper: false)));
      });
}
