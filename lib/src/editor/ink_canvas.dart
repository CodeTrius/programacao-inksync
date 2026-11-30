import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';

import '../model/ink_document.dart';

const double inkPaperLineSpacing = 42;
const double inkRuledFirstLine = 70;
const double inkTextBaselineOffset = 35;
const double inkMinimumTextBlockWidth = 120;
const double inkTextBlockHorizontalGap = 12;

typedef InkTextPlacement = ({Offset position, double width});

// Blocks are immutable. Weak keys reuse layout for unchanged blocks without
// retaining deleted pages or every intermediate value from a typing session.
final Expando<(double, Rect)> _alignedTextBounds = Expando<(double, Rect)>();
final Expando<Rect> _freeTextBounds = Expando<Rect>();

bool paperAlignsTypedText(PaperStyle style) =>
    style == PaperStyle.ruled || style == PaperStyle.grid;

double inkTypedTextLineHeight(bool alignedToPaper, double fontSize,
        {PaperAppearance paper = const PaperAppearance()}) =>
    alignedToPaper ? paper.spacing / fontSize : 1.35;

double inkTextBaselineOffsetFor(double fontSize, bool alignedToPaper,
    {PaperAppearance paper = const PaperAppearance()}) {
  if (alignedToPaper && fontSize == 32 && paper.spacing == 42) {
    return inkTextBaselineOffset;
  }
  final double lineHeight =
      inkTypedTextLineHeight(alignedToPaper, fontSize, paper: paper);
  final StrutStyle strutStyle = StrutStyle(
    fontSize: fontSize,
    height: lineHeight,
    forceStrutHeight: alignedToPaper,
  );
  final TextPainter painter = TextPainter(
    text: TextSpan(
      text: '\u200B',
      style: TextStyle(
        fontSize: fontSize,
        height: lineHeight,
      ),
    ),
    strutStyle: strutStyle,
    textDirection: TextDirection.ltr,
  )..layout();
  final double baseline =
      painter.computeDistanceToActualBaseline(TextBaseline.alphabetic);
  painter.dispose();
  return baseline;
}

double snapTypedTextTopToPaper(
  double tappedY,
  PaperStyle style, {
  double fontSize = 32,
  PaperAppearance paper = const PaperAppearance(),
  required double minTop,
  required double maxTop,
}) {
  if (!paperAlignsTypedText(style)) {
    return tappedY.clamp(minTop, maxTop).toDouble();
  }
  final double baselineOffset =
      inkTextBaselineOffsetFor(fontSize, true, paper: paper);
  final double firstLine =
      style == PaperStyle.ruled ? inkRuledFirstLine : paper.spacing;
  final int firstUsableLine = math.max(
    0,
    ((minTop + baselineOffset - firstLine) / paper.spacing).ceil(),
  );
  final int nearestLine = ((tappedY - firstLine) / paper.spacing).round();
  final int lastUsableLine = math.max(
    firstUsableLine,
    ((maxTop + baselineOffset - firstLine) / paper.spacing).floor(),
  );
  final int lineIndex =
      nearestLine.clamp(firstUsableLine, lastUsableLine).toInt();
  final double top = firstLine + lineIndex * paper.spacing - baselineOffset;
  return top.clamp(minTop, maxTop).toDouble();
}

TextPainter _typedTextPainter(
  InkTextBlock block, {
  required bool alignedToPaper,
  PaperAppearance paper = const PaperAppearance(),
}) {
  final double lineHeight =
      inkTypedTextLineHeight(alignedToPaper, block.fontSize, paper: paper);
  final StrutStyle strutStyle = StrutStyle(
    fontFamily: block.fontFamily,
    fontSize: block.fontSize,
    height: lineHeight,
    fontWeight: block.bold ? FontWeight.bold : FontWeight.normal,
    fontStyle: block.italic ? FontStyle.italic : FontStyle.normal,
    forceStrutHeight: alignedToPaper,
  );
  return TextPainter(
    text: TextSpan(
      text: block.text.isEmpty ? '\u200B' : block.text,
      style: TextStyle(
        fontSize: block.fontSize,
        height: lineHeight,
        fontFamily: block.fontFamily,
        letterSpacing: 0,
        wordSpacing: 0,
        fontWeight: block.bold ? FontWeight.bold : FontWeight.normal,
        fontStyle: block.italic ? FontStyle.italic : FontStyle.normal,
      ),
    ),
    strutStyle: strutStyle,
    textDirection: TextDirection.ltr,
    textAlign: block.textAlign,
  )..layout(maxWidth: block.width);
}

Rect inkTextBlockBounds(
  InkTextBlock block, {
  required bool alignedToPaper,
  PaperAppearance paper = const PaperAppearance(),
}) {
  final cachedEntry = _alignedTextBounds[block];
  final Rect? cached = alignedToPaper
      ? (cachedEntry?.$1 == paper.spacing ? cachedEntry?.$2 : null)
      : _freeTextBounds[block];
  if (cached != null) return cached;
  final TextPainter painter =
      _typedTextPainter(block, alignedToPaper: alignedToPaper, paper: paper);
  final List<ui.LineMetrics> lineMetrics = painter.computeLineMetrics();
  final double longestLine = lineMetrics.fold<double>(
    0,
    (double width, ui.LineMetrics line) => math.max(width, line.width),
  );
  final int explicitLines = '\n'.allMatches(block.text).length + 1;
  final bool wrapped = lineMetrics.length > explicitLines;
  // Alignment, borders and backgrounds explicitly reserve a complete box.
  final bool reservesWidth = block.alignment != InkTextAlignment.left ||
      block.hasBorder ||
      block.backgroundColorValue != null;
  final double occupiedWidth = reservesWidth
      ? block.width
      : block.text.isEmpty
          ? math.min(block.width, inkMinimumTextBlockWidth)
          : wrapped
              ? block.width
              : math.min(block.width, math.max(32, longestLine + 8));
  final double minimumHeight = alignedToPaper ? paper.spacing : 48;
  final Rect bounds = Rect.fromLTWH(
    block.dx,
    block.dy,
    occupiedWidth,
    math.max(minimumHeight, painter.height),
  );
  painter.dispose();
  if (alignedToPaper) {
    _alignedTextBounds[block] = (paper.spacing, bounds);
  } else {
    _freeTextBounds[block] = bounds;
  }
  return bounds;
}

/// The saved width is the wrapping limit, not an invisible full-row hit target.
/// While editing, the box grows with the actual text up to that limit.
double inkTextBlockVisibleWidth(
  InkTextBlock block, {
  required bool alignedToPaper,
  PaperAppearance paper = const PaperAppearance(),
  required bool editing,
}) {
  final double occupied =
      inkTextBlockBounds(block, alignedToPaper: alignedToPaper, paper: paper)
          .width;
  return editing
      ? math.min(block.width,
          math.max(math.min(inkMinimumTextBlockWidth, block.width), occupied))
      : occupied;
}

int inkTextOffsetAt(
  InkTextBlock block,
  Offset position, {
  required bool alignedToPaper,
  PaperAppearance paper = const PaperAppearance(),
}) {
  final TextPainter painter =
      _typedTextPainter(block, alignedToPaper: alignedToPaper, paper: paper);
  final int offset =
      painter.getPositionForOffset(position).offset.clamp(0, block.text.length);
  painter.dispose();
  return offset;
}

double inkTextBlockEditingWidth(
  InkTextBlock block, {
  required List<InkTextBlock> existingBlocks,
  List<InkImageBlock> existingImages = const <InkImageBlock>[],
  required bool alignedToPaper,
  PaperAppearance paper = const PaperAppearance(),
}) {
  final Rect occupied =
      inkTextBlockBounds(block, alignedToPaper: alignedToPaper, paper: paper);
  double rightLimit = block.dx + block.width;
  for (final InkTextBlock other in existingBlocks) {
    if (other.id == block.id) continue;
    final Rect otherBounds =
        inkTextBlockBounds(other, alignedToPaper: alignedToPaper, paper: paper);
    final bool sharesRows =
        occupied.top < otherBounds.bottom && occupied.bottom > otherBounds.top;
    if (sharesRows && otherBounds.left > block.dx) {
      rightLimit = math.min(
        rightLimit,
        otherBounds.left - inkTextBlockHorizontalGap,
      );
    }
  }
  for (final InkImageBlock image in existingImages) {
    final Rect imageBounds = image.bounds;
    final bool sharesRows =
        occupied.top < imageBounds.bottom && occupied.bottom > imageBounds.top;
    if (sharesRows && imageBounds.left > block.dx) {
      rightLimit = math.min(
        rightLimit,
        imageBounds.left - inkTextBlockHorizontalGap,
      );
    }
  }
  final double available = rightLimit - block.dx;
  return math.max(occupied.width, math.min(block.width, available));
}

double inkTextBlockMaximumWidth(
  InkTextBlock block, {
  required List<InkTextBlock> existingBlocks,
  List<InkImageBlock> existingImages = const <InkImageBlock>[],
  required bool alignedToPaper,
  PaperAppearance paper = const PaperAppearance(),
  required double pageWidth,
}) {
  final Rect occupied =
      inkTextBlockBounds(block, alignedToPaper: alignedToPaper, paper: paper);
  double rightLimit = pageWidth - 24;
  for (final InkTextBlock other in existingBlocks) {
    if (other.id == block.id) continue;
    final Rect otherBounds =
        inkTextBlockBounds(other, alignedToPaper: alignedToPaper, paper: paper);
    final bool sharesRows =
        occupied.top < otherBounds.bottom && occupied.bottom > otherBounds.top;
    if (sharesRows && otherBounds.left > block.dx) {
      rightLimit = math.min(
        rightLimit,
        otherBounds.left - inkTextBlockHorizontalGap,
      );
    }
  }
  for (final InkImageBlock image in existingImages) {
    final Rect imageBounds = image.bounds;
    final bool sharesRows =
        occupied.top < imageBounds.bottom && occupied.bottom > imageBounds.top;
    if (sharesRows && imageBounds.left > block.dx) {
      rightLimit = math.min(
        rightLimit,
        imageBounds.left - inkTextBlockHorizontalGap,
      );
    }
  }
  return math.max(occupied.width, rightLimit - block.dx);
}

InkTextPlacement? findAvailableTextPlacement({
  required Offset desiredPosition,
  required Size pageSize,
  required PaperStyle paperStyle,
  required bool alignedToPaper,
  PaperAppearance paper = const PaperAppearance(),
  required List<InkTextBlock> existingBlocks,
  List<InkImageBlock> existingImages = const <InkImageBlock>[],
  double fontSize = 32,
}) {
  const double minTop = 24;
  final double maxTop = pageSize.height - 72;
  final double rightBoundary = pageSize.width - 24;
  final double x = desiredPosition.dx
      .clamp(24, rightBoundary - inkMinimumTextBlockWidth)
      .toDouble();
  final double y = alignedToPaper
      ? snapTypedTextTopToPaper(desiredPosition.dy, paperStyle,
          fontSize: fontSize, minTop: minTop, maxTop: maxTop, paper: paper)
      : desiredPosition.dy.clamp(minTop, maxTop).toDouble();
  final double rowHeight = alignedToPaper ? paper.spacing : 48;
  final List<Rect> occupied = existingBlocks
      .map(
        (InkTextBlock block) => inkTextBlockBounds(block,
            alignedToPaper: alignedToPaper, paper: paper),
      )
      .toList();
  occupied.addAll(existingImages.map((InkImageBlock img) => img.bounds));

  final List<({double start, double end})> occupiedIntervals = occupied
      .where(
        (Rect bounds) => y < bounds.bottom && y + rowHeight > bounds.top,
      )
      .map(
        (Rect bounds) => (
          start: math.max(24.0, bounds.left - inkTextBlockHorizontalGap),
          end: math.min(
            rightBoundary,
            bounds.right + inkTextBlockHorizontalGap,
          ),
        ),
      )
      .toList()
    ..sort((first, second) => first.start.compareTo(second.start));

  final List<({double start, double end})> freeIntervals =
      <({double start, double end})>[];
  double cursor = 24;
  for (final ({double start, double end}) interval in occupiedIntervals) {
    if (interval.start - cursor >= inkMinimumTextBlockWidth) {
      freeIntervals.add((start: cursor, end: interval.start));
    }
    cursor = math.max(cursor, interval.end);
  }
  if (rightBoundary - cursor >= inkMinimumTextBlockWidth) {
    freeIntervals.add((start: cursor, end: rightBoundary));
  }

  double? bestX;
  double? bestRightLimit;
  double bestDistance = double.infinity;
  for (final ({double start, double end}) interval in freeIntervals) {
    final double candidateX = x
        .clamp(
          interval.start,
          interval.end - inkMinimumTextBlockWidth,
        )
        .toDouble();
    final double distance = (candidateX - x).abs();
    final bool preferRightOnTie = distance == bestDistance &&
        candidateX >= x &&
        (bestX == null || bestX < x);
    if (distance < bestDistance || preferRightOnTie) {
      bestDistance = distance;
      bestX = candidateX;
      bestRightLimit = interval.end;
    }
  }
  if (bestX == null || bestRightLimit == null) return null;

  final double width = bestRightLimit - bestX;
  if (width < inkMinimumTextBlockWidth) return null;
  return (position: Offset(bestX, y), width: width);
}

bool typedTextWouldOverlap({
  required InkTextBlock candidate,
  required List<InkTextBlock> existingBlocks,
  List<InkImageBlock> existingImages = const <InkImageBlock>[],
  required bool alignedToPaper,
  PaperAppearance paper = const PaperAppearance(),
}) {
  final Rect candidateBounds = inkTextBlockBounds(candidate,
      alignedToPaper: alignedToPaper, paper: paper);
  for (final InkTextBlock block in existingBlocks) {
    if (block.id == candidate.id) continue;
    final Rect bounds =
        inkTextBlockBounds(block, alignedToPaper: alignedToPaper, paper: paper);
    if (_textRectsOverlap(candidateBounds, bounds)) return true;
  }
  for (final InkImageBlock image in existingImages) {
    if (_textRectsOverlap(candidateBounds, image.bounds)) return true;
  }
  return false;
}

bool _textRectsOverlap(Rect first, Rect second) =>
    first.top < second.bottom &&
    first.bottom > second.top &&
    first.left < second.right + inkTextBlockHorizontalGap &&
    first.right + inkTextBlockHorizontalGap > second.left;

/// Keep static paper and ink out of the text field's repaint path.
class InkCanvasLayer extends StatelessWidget {
  const InkCanvasLayer(
      {required this.painter, this.draftRepaint, this.draftPainter, super.key});

  final InkCanvasPainter painter;
  final Listenable? draftRepaint;
  final InkCanvasPainter Function()? draftPainter;

  @override
  Widget build(BuildContext context) {
    if (draftRepaint == null || draftPainter == null) {
      return RepaintBoundary(child: CustomPaint(painter: painter));
    }
    return Stack(fit: StackFit.expand, children: [
      RepaintBoundary(child: CustomPaint(painter: painter.withoutDraft())),
      RepaintBoundary(
          child: CustomPaint(
              painter: _LiveDraftPainter(draftRepaint!, draftPainter!))),
    ]);
  }
}

class _LiveDraftPainter extends CustomPainter {
  _LiveDraftPainter(Listenable repaint, this.read) : super(repaint: repaint);
  final InkCanvasPainter Function() read;
  @override
  void paint(Canvas canvas, Size size) => read().paint(canvas, size);
  @override
  bool shouldRepaint(covariant _LiveDraftPainter oldDelegate) => true;
}

class InkCanvasPainter extends CustomPainter {
  InkCanvasPainter withoutDraft() => InkCanvasPainter(
      strokes: strokes,
      laserStrokes: laserStrokes,
      draftPoints: const [],
      draftColor: draftColor,
      draftWidth: draftWidth,
      draftStyle: draftStyle,
      draftBrush: draftBrush,
      paperStyle: paperStyle,
      paperColor: paperColor,
      paper: paper,
      paintPaper: paintPaper,
      paintInk: paintInk,
      selectedStrokeIds: selectedStrokeIds,
      lassoPoints: lassoPoints,
      selectionBounds: selectionBounds);
  const InkCanvasPainter({
    required this.strokes,
    this.laserStrokes = const <InkStroke>[],
    required this.draftPoints,
    required this.draftColor,
    required this.draftWidth,
    this.draftStyle = InkStrokeStyle.ballpoint,
    this.draftBrush = const BrushAppearance(),
    this.paperStyle = PaperStyle.ruled,
    this.paperColor = const Color(defaultPaperColorValue),
    this.paper = const PaperAppearance(),
    this.paintPaper = true,
    this.paintInk = true,
    this.selectedStrokeIds = const <String>{},
    this.lassoPoints = const <Offset>[],
    this.selectionBounds,
  });

  final List<InkStroke> strokes;
  final List<InkStroke> laserStrokes;
  final List<InkPoint> draftPoints;
  final Color draftColor;
  final double draftWidth;
  final InkStrokeStyle draftStyle;
  final BrushAppearance draftBrush;
  final PaperStyle paperStyle;
  final Color paperColor;
  final PaperAppearance paper;
  final bool paintPaper;
  final bool paintInk;
  final Set<String> selectedStrokeIds;
  final List<Offset> lassoPoints;
  final Rect? selectionBounds;

  @override
  void paint(Canvas canvas, Size size) {
    if (paintPaper) _paintPaper(canvas, size);
    if (!paintInk) return;
    for (final InkStroke stroke in strokes) {
      if (!selectedStrokeIds.contains(stroke.id)) continue;
      _paintStroke(
        canvas,
        stroke.points,
        const Color(0x551A73E8),
        stroke.width + 10,
        InkStrokeStyle.ballpoint,
      );
    }
    for (final InkStroke stroke in strokes) {
      _paintStroke(
        canvas,
        stroke.points,
        stroke.color,
        stroke.width,
        stroke.style,
        stroke.brush,
      );
    }
    for (final InkStroke stroke in laserStrokes) {
      _paintStroke(
        canvas,
        stroke.points,
        stroke.color,
        stroke.width,
        stroke.style,
        stroke.brush,
      );
    }
    _paintStroke(
        canvas, draftPoints, draftColor, draftWidth, draftStyle, draftBrush);
    _paintSelection(canvas);
  }

  void _paintSelection(Canvas canvas) {
    if (lassoPoints.length >= 2) {
      final Path path = Path()
        ..moveTo(lassoPoints.first.dx, lassoPoints.first.dy);
      for (final Offset point in lassoPoints.skip(1)) {
        path.lineTo(point.dx, point.dy);
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = const Color(0xFF1A73E8)
          ..strokeWidth = 3
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..style = PaintingStyle.stroke,
      );
    }

    final Rect? bounds = selectionBounds;
    if (bounds == null) return;
    final RRect outline = RRect.fromRectAndRadius(
      bounds,
      const Radius.circular(8),
    );
    canvas.drawRRect(
      outline,
      Paint()
        ..color = const Color(0x121A73E8)
        ..style = PaintingStyle.fill,
    );
    canvas.drawRRect(
      outline,
      Paint()
        ..color = const Color(0xFF1A73E8)
        ..strokeWidth = 3
        ..style = PaintingStyle.stroke,
    );
    final Paint handlePaint = Paint()..color = const Color(0xFF1A73E8);
    for (final Offset corner in <Offset>[
      bounds.topLeft,
      bounds.topRight,
      bounds.bottomLeft,
      bounds.bottomRight,
    ]) {
      canvas.drawCircle(corner, 6, handlePaint);
    }
  }

  void _paintPaper(Canvas canvas, Size size) {
    canvas.drawColor(paperColor, BlendMode.src);
    for (final line in paperLines(paperStyle, size, paper)) {
      canvas.drawLine(
          line.start,
          line.end,
          Paint()
            ..color = Color(line.color)
            ..strokeWidth = line.width);
    }
    if (paperStyle == PaperStyle.dotted) {
      final paint = Paint()
        ..color = Color(paper.lineColor).withAlpha(
            (Color(paper.lineColor).a * 255 * 1.58).round().clamp(0, 255));
      for (final dot in paperDots(size, paper)) {
        canvas.drawCircle(dot, 1.7 * paper.lineWidth, paint);
      }
    }
  }

  void _paintStroke(
    Canvas canvas,
    List<InkPoint> points,
    Color color,
    double baseWidth,
    InkStrokeStyle style, [
    BrushAppearance brush = const BrushAppearance(),
  ]) {
    if (points.isEmpty) return;
    switch (style) {
      case InkStrokeStyle.fountain:
        _paintFountainStroke(canvas, points, color, baseWidth, brush);
        return;
      case InkStrokeStyle.pencil:
        _paintPencilStroke(canvas, points, color, baseWidth, brush);
        return;
      case InkStrokeStyle.marker:
        _paintMarkerStroke(canvas, points, color, baseWidth, brush);
        return;
      case InkStrokeStyle.brush:
      case InkStrokeStyle.ballpoint:
      case InkStrokeStyle.highlighter:
      case InkStrokeStyle.laser:
        break;
    }

    if (style == InkStrokeStyle.laser) {
      final Paint laserPaint = Paint()
        ..color = color
        ..strokeWidth = baseWidth
        ..strokeCap =
            brush.nib == InkNib.square ? StrokeCap.square : StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke
        ..isAntiAlias = true
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5);
      final Path path = Path()..moveTo(points.first.dx, points.first.dy);
      for (final InkPoint point in points.skip(1)) {
        path.lineTo(point.dx, point.dy);
      }
      canvas.drawPath(path, laserPaint);

      laserPaint.strokeWidth = baseWidth * 0.4;
      laserPaint.color = Colors.white;
      laserPaint.maskFilter = const MaskFilter.blur(BlurStyle.normal, 1);
      canvas.drawPath(path, laserPaint);
      return;
    }

    if (points.length == 1) {
      final double width =
          baseWidth * _pressureFactor(points.first.pressure, style);
      if (brush.nib == InkNib.square) {
        canvas.drawRect(
            Rect.fromCenter(
                center: points.first.offset, width: width, height: width),
            Paint()..color = color);
      } else {
        canvas.drawCircle(
            points.first.offset, width / 2, Paint()..color = color);
      }
      return;
    }

    final Paint paint = Paint()
      ..strokeCap =
          brush.nib == InkNib.square ? StrokeCap.square : StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke
      ..isAntiAlias = true;

    for (int index = 1; index < points.length; index++) {
      final InkPoint previous = points[index - 1];
      final InkPoint current = points[index];
      final double pressure = (previous.pressure + current.pressure) / 2;
      paint
        ..color = color
        ..strokeWidth = baseWidth * _pressureFactor(pressure, style);
      canvas.drawLine(previous.offset, current.offset, paint);
    }
  }

  void _paintFountainStroke(
    Canvas canvas,
    List<InkPoint> points,
    Color color,
    double baseWidth,
    BrushAppearance brush,
  ) {
    final double nibAngle = brush.angle * math.pi / 180;
    final Offset nibAxis = Offset(math.cos(nibAngle), math.sin(nibAngle));
    baseWidth *= brush.nibWidth;
    if (points.length == 1) {
      final double width = baseWidth *
          _pressureFactor(points.first.pressure, InkStrokeStyle.fountain);
      canvas.save();
      canvas
        ..translate(points.first.dx, points.first.dy)
        ..rotate(nibAngle);
      final tip = Rect.fromCenter(
        center: Offset.zero,
        width: width,
        height:
            brush.nib == InkNib.natural ? math.max(0.8, width * 0.28) : width,
      );
      if (brush.nib == InkNib.square) {
        canvas.drawRect(tip, Paint()..color = color);
      } else {
        canvas.drawOval(tip, Paint()..color = color);
      }
      canvas.restore();
      return;
    }

    final Paint ink = Paint()
      ..color = color
      ..strokeCap =
          brush.nib == InkNib.square ? StrokeCap.square : StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke
      ..isAntiAlias = true;
    for (int index = 1; index < points.length; index++) {
      final InkPoint previous = points[index - 1];
      final InkPoint current = points[index];
      final Offset delta = current.offset - previous.offset;
      final double length = delta.distance;
      if (length < 0.01) continue;
      final Offset normal = Offset(-delta.dy / length, delta.dx / length);
      final double nibProjection =
          (normal.dx * nibAxis.dx + normal.dy * nibAxis.dy).abs();
      final double directionFactor =
          brush.nib == InkNib.round ? 1 : 0.32 + nibProjection * 0.68;
      final double pressure = (previous.pressure + current.pressure) / 2;
      ink.strokeWidth = baseWidth *
          _pressureFactor(pressure, InkStrokeStyle.fountain) *
          directionFactor;
      canvas.drawLine(previous.offset, current.offset, ink);
    }
  }

  void _paintMarkerStroke(
    Canvas canvas,
    List<InkPoint> points,
    Color color,
    double baseWidth,
    BrushAppearance brush,
  ) {
    final Color markerColor = _multiplyAlpha(color, 0.78);
    if (points.length == 1) {
      final tip = Rect.fromCenter(
        center: points.first.offset,
        width: baseWidth,
        height: baseWidth,
      );
      if (brush.nib == InkNib.round) {
        canvas.drawOval(tip, Paint()..color = markerColor);
      } else {
        canvas.drawRect(tip, Paint()..color = markerColor);
      }
      return;
    }
    final Path path = Path()..moveTo(points.first.dx, points.first.dy);
    for (final InkPoint point in points.skip(1)) {
      path.lineTo(point.dx, point.dy);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = markerColor
        ..strokeWidth = baseWidth
        ..strokeCap =
            brush.nib == InkNib.round ? StrokeCap.round : StrokeCap.square
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke
        ..isAntiAlias = true,
    );
  }

  void _paintPencilStroke(
    Canvas canvas,
    List<InkPoint> points,
    Color color,
    double baseWidth,
    BrushAppearance brush,
  ) {
    Color graphiteColor(double alpha) =>
        _multiplyAlpha(color, alpha * brush.graphite);
    if (points.length == 1) {
      final double radius = baseWidth *
          _pressureFactor(points.first.pressure, InkStrokeStyle.pencil) /
          2;
      final paint = Paint()
        ..color = graphiteColor(0.3 * (1.4 - brush.grain * .4));
      if (brush.nib == InkNib.square) {
        canvas.drawRect(
            Rect.fromCircle(center: points.first.offset, radius: radius),
            paint);
      } else {
        canvas.drawCircle(points.first.offset, radius, paint);
      }
      if (brush.grain > 0) {
        canvas.drawCircle(
          points.first.offset + Offset(radius * 0.35, -radius * 0.2),
          math.max(0.35, radius * 0.18),
          Paint()..color = graphiteColor(0.38),
        );
      }
      return;
    }

    final Paint graphite = Paint()
      ..strokeCap =
          brush.nib == InkNib.square ? StrokeCap.square : StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke
      ..isAntiAlias = true;
    final Paint grain = Paint()
      ..strokeCap =
          brush.nib == InkNib.square ? StrokeCap.square : StrokeCap.round
      ..style = PaintingStyle.stroke
      ..isAntiAlias = true;

    for (int index = 1; index < points.length; index++) {
      final InkPoint previous = points[index - 1];
      final InkPoint current = points[index];
      final double pressure = (previous.pressure + current.pressure) / 2;
      final double width =
          baseWidth * _pressureFactor(pressure, InkStrokeStyle.pencil);
      graphite
        ..color =
            graphiteColor((0.14 + pressure * 0.12) * (1.4 - brush.grain * .4))
        ..strokeWidth = width;
      canvas.drawLine(previous.offset, current.offset, graphite);

      final Offset delta = current.offset - previous.offset;
      final double length = delta.distance;
      if (length < 0.01) continue;
      final Offset normal = Offset(-delta.dy / length, delta.dx / length);
      for (int fiber = -1; brush.grain > 0 && fiber <= 1; fiber++) {
        final double startNoise = math.sin(
          index * 12.9898 +
              fiber * 7.233 +
              previous.dx * 0.017 +
              previous.dy * 0.031,
        );
        final double endNoise = math.sin(
          (index + 1) * 12.9898 +
              fiber * 7.233 +
              current.dx * 0.017 +
              current.dy * 0.031,
        );
        final double baseOffset = fiber * width * 0.27;
        final Offset startOffset =
            normal * (baseOffset + startNoise * width * 0.055 * brush.grain);
        final Offset endOffset =
            normal * (baseOffset + endNoise * width * 0.055 * brush.grain);
        grain
          ..color = graphiteColor(
            fiber == 0 ? 0.3 + pressure * 0.1 : 0.2 + pressure * 0.08,
          )
          ..strokeWidth = math.max(
            0.4,
            width * (fiber == 0 ? 0.12 : 0.075),
          );
        canvas.drawLine(
          previous.offset + startOffset,
          current.offset + endOffset,
          grain,
        );
      }
      if (brush.grain > 0 && index % (brush.grain > 1.3 ? 1 : 2) == 0) {
        final double speckleNoise = math.sin(index * 5.398 + current.dx);
        canvas.drawCircle(
          Offset.lerp(previous.offset, current.offset, 0.55)! +
              normal * speckleNoise * width * 0.38,
          math.max(0.28, width * 0.045 * brush.grain),
          Paint()..color = graphiteColor(0.3),
        );
      }
    }
  }

  double _pressureFactor(double pressure, InkStrokeStyle style) =>
      switch (style) {
        InkStrokeStyle.ballpoint => 0.8 + pressure * 0.1,
        InkStrokeStyle.fountain => 0.28 + pressure * 1.85,
        InkStrokeStyle.brush => .12 + math.pow(pressure, 1.4) * 2.8,
        InkStrokeStyle.pencil => 0.55 + pressure * 0.65,
        InkStrokeStyle.marker => 1,
        InkStrokeStyle.highlighter => 0.96 + pressure * 0.08,
        InkStrokeStyle.laser => 1,
      };

  Color _multiplyAlpha(Color color, double multiplier) {
    final int baseAlpha = (color.toARGB32() >> 24) & 0xFF;
    return color.withAlpha(
      (baseAlpha * multiplier).round().clamp(0, 255),
    );
  }

  @override
  bool shouldRepaint(covariant InkCanvasPainter oldDelegate) =>
      paintPaper != oldDelegate.paintPaper ||
      paintInk != oldDelegate.paintInk ||
      paperStyle != oldDelegate.paperStyle ||
      paper != oldDelegate.paper ||
      paperColor != oldDelegate.paperColor ||
      draftColor != oldDelegate.draftColor ||
      draftWidth != oldDelegate.draftWidth ||
      draftStyle != oldDelegate.draftStyle ||
      draftBrush != oldDelegate.draftBrush ||
      selectionBounds != oldDelegate.selectionBounds ||
      !listEquals(strokes, oldDelegate.strokes) ||
      !listEquals(laserStrokes, oldDelegate.laserStrokes) ||
      !listEquals(draftPoints, oldDelegate.draftPoints) ||
      !listEquals(lassoPoints, oldDelegate.lassoPoints) ||
      !setEquals(selectedStrokeIds, oldDelegate.selectedStrokeIds);
}
