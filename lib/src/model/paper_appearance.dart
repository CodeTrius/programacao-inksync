import 'package:flutter/material.dart';

enum PaperStyle { blank, ruled, grid, dotted }

extension PaperStyleLabel on PaperStyle {
  String get label => switch (this) {
        PaperStyle.blank => 'Branco',
        PaperStyle.ruled => 'Pautado',
        PaperStyle.grid => 'Quadriculado',
        PaperStyle.dotted => 'Pontilhado',
      };
}

enum PaperTemplate { standard, cornell, twoColumns }

extension PaperTemplateLabel on PaperTemplate {
  String get label => switch (this) {
        PaperTemplate.standard => 'Simples',
        PaperTemplate.cornell => 'Cornell',
        PaperTemplate.twoColumns => 'Duas colunas',
      };
}

typedef PaperLine = ({Offset start, Offset end, int color, double width});

Iterable<PaperLine> paperLines(
    PaperStyle style, Size size, PaperAppearance paper) sync* {
  PaperLine line(double x1, double y1, double x2, double y2,
          {bool border = false}) =>
      (
        start: Offset(x1, y1),
        end: Offset(x2, y2),
        color: border ? 0x99A58AA8 : paper.lineColor,
        width: border ? paper.lineWidth + 1 : paper.lineWidth
      );
  if (style == PaperStyle.ruled || style == PaperStyle.grid) {
    final end = paper.template == PaperTemplate.cornell
        ? size.height * .8
        : size.height;
    for (double y = style == PaperStyle.ruled ? 70 : paper.spacing;
        y < end;
        y += paper.spacing) {
      yield line(0, y, size.width, y);
    }
    if (style == PaperStyle.grid) {
      for (double x = paper.spacing; x < size.width; x += paper.spacing) {
        yield line(x, 0, x, end);
      }
    }
  }
  if (paper.template == PaperTemplate.cornell) {
    yield line(size.width * .28, 0, size.width * .28, size.height * .8,
        border: true);
    yield line(0, size.height * .8, size.width, size.height * .8, border: true);
  } else if (paper.template == PaperTemplate.twoColumns) {
    yield line(size.width / 2, 0, size.width / 2, size.height, border: true);
  } else if (style == PaperStyle.ruled && paper.showMargin) {
    yield (
      start: Offset(paper.margin, 0),
      end: Offset(paper.margin, size.height),
      color: 0x33E25555,
      width: paper.lineWidth + 1
    );
  }
}

Iterable<Offset> paperDots(Size size, PaperAppearance paper) sync* {
  final end =
      paper.template == PaperTemplate.cornell ? size.height * .8 : size.height;
  for (double y = paper.spacing; y < end; y += paper.spacing) {
    for (double x = paper.spacing; x < size.width; x += paper.spacing) {
      yield Offset(x, y);
    }
  }
}

@immutable
class PaperAppearance {
  const PaperAppearance(
      {this.spacing = 42,
      this.lineWidth = 1,
      this.lineColor = 0x34675A78,
      this.margin = 92,
      this.showMargin = true,
      this.template = PaperTemplate.standard});
  final double spacing, lineWidth, margin;
  final int lineColor;
  final bool showMargin;
  final PaperTemplate template;

  PaperAppearance copyWith(
          {double? spacing,
          double? lineWidth,
          int? lineColor,
          double? margin,
          bool? showMargin,
          PaperTemplate? template}) =>
      PaperAppearance(
          spacing: spacing ?? this.spacing,
          lineWidth: lineWidth ?? this.lineWidth,
          lineColor: lineColor ?? this.lineColor,
          margin: margin ?? this.margin,
          showMargin: showMargin ?? this.showMargin,
          template: template ?? this.template);

  Map<String, Object> toJson() => {
        'spacing': spacing,
        'lineWidth': lineWidth,
        'lineColor': lineColor,
        'margin': margin,
        'showMargin': showMargin,
        'template': template.name
      };

  factory PaperAppearance.fromJson(Object? json) {
    if (json is! Map) return const PaperAppearance();
    double number(String key, double fallback, double min, double max) {
      final value = json[key];
      return value is num && value.isFinite
          ? value.toDouble().clamp(min, max)
          : fallback;
    }

    final color = json['lineColor'];
    return PaperAppearance(
        spacing: number('spacing', 42, 24, 100),
        lineWidth: number('lineWidth', 1, .5, 4),
        margin: number('margin', 92, 24, 300),
        lineColor: color is int && color >= 0 && color <= 0xFFFFFFFF
            ? color
            : 0x34675A78,
        showMargin: json['showMargin'] != false,
        template: PaperTemplate.values.firstWhere(
            (v) => v.name == json['template'],
            orElse: () => PaperTemplate.standard));
  }

  @override
  bool operator ==(Object other) =>
      other is PaperAppearance &&
      spacing == other.spacing &&
      lineWidth == other.lineWidth &&
      lineColor == other.lineColor &&
      margin == other.margin &&
      showMargin == other.showMargin &&
      template == other.template;
  @override
  int get hashCode =>
      Object.hash(spacing, lineWidth, lineColor, margin, showMargin, template);
}
