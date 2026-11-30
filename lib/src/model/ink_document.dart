import 'dart:convert';

import 'package:flutter/material.dart';
import 'paper_appearance.dart';
export 'paper_appearance.dart';
import 'brush_appearance.dart';
export 'brush_appearance.dart';

const int defaultPaperColorValue = 0xFFFFFFFF;
const double defaultPageWidth = 1400;
const double defaultPageHeight = 1900;

enum InkTextAlignment { left, center, right, justify }

@immutable
class InkPoint {
  const InkPoint({
    required this.dx,
    required this.dy,
    required this.pressure,
    required this.tilt,
    required this.timeMicros,
  });

  final double dx;
  final double dy;
  final double pressure;
  final double tilt;
  final int timeMicros;

  Offset get offset => Offset(dx, dy);

  Map<String, Object> toJson() => <String, Object>{
        'x': dx,
        'y': dy,
        'p': pressure,
        'tilt': tilt,
        't': timeMicros,
      };

  factory InkPoint.fromJson(Map<String, Object?> json) => InkPoint(
        dx: (json['x'] as num).toDouble(),
        dy: (json['y'] as num).toDouble(),
        pressure: (json['p'] as num).toDouble(),
        tilt: (json['tilt'] as num?)?.toDouble() ?? 0,
        timeMicros: (json['t'] as num?)?.toInt() ?? 0,
      );
}

enum InkStrokeStyle {
  ballpoint,
  fountain,
  pencil,
  marker,
  highlighter,
  laser,
  brush
}

@immutable
class InkStroke {
  InkStroke({
    required this.id,
    required this.colorValue,
    required this.width,
    required List<InkPoint> points,
    this.style = InkStrokeStyle.ballpoint,
    this.brush = const BrushAppearance(),
    this.zIndex = 0,
    this.layerId = 'default',
    this.groupId,
  }) : points = List<InkPoint>.unmodifiable(points);

  final String id;
  final int colorValue;
  final double width;
  final List<InkPoint> points;
  final InkStrokeStyle style;
  final BrushAppearance brush;
  final int zIndex;
  final String layerId;
  final String? groupId;

  Color get color => Color(colorValue);

  Map<String, Object> toJson() => <String, Object>{
        'id': id,
        'color': colorValue,
        'width': width,
        'style': style.name,
        'brush': brush.toJson(),
        'zIndex': zIndex,
        'layerId': layerId,
        if (groupId != null) 'groupId': groupId!,
        'points': points.map((InkPoint point) => point.toJson()).toList(),
      };

  factory InkStroke.fromJson(Map<String, Object?> json) => InkStroke(
        id: json['id']! as String,
        brush: BrushAppearance.fromJson(json['brush']),
        colorValue: (json['color'] as num).toInt(),
        width: (json['width'] as num).toDouble(),
        style: InkStrokeStyle.values.firstWhere(
          (InkStrokeStyle style) => style.name == json['style'],
          orElse: () => InkStrokeStyle.ballpoint,
        ),
        points: (json['points']! as List<Object?>)
            .cast<Map<String, Object?>>()
            .map(InkPoint.fromJson)
            .toList(),
        zIndex: (json['zIndex'] as num?)?.toInt() ?? 0,
        layerId: json['layerId'] as String? ?? 'default',
        groupId: json['groupId'] as String?,
      );
}

@immutable
class PdfPageBackground {
  const PdfPageBackground({
    required this.assetId,
    required this.pageNumber,
    required this.pageWidth,
    required this.pageHeight,
    required this.sourceName,
  });

  final String assetId;
  final int pageNumber;
  final double pageWidth;
  final double pageHeight;
  final String sourceName;

  Size canvasSize({double width = 1400}) {
    if (pageWidth <= 0 || pageHeight <= 0) {
      return const Size(1400, 1900);
    }
    return Size(width, width * pageHeight / pageWidth);
  }

  Map<String, Object> toJson() => <String, Object>{
        'assetId': assetId,
        'pageNumber': pageNumber,
        'pageWidth': pageWidth,
        'pageHeight': pageHeight,
        'sourceName': sourceName,
      };

  factory PdfPageBackground.fromJson(Map<String, Object?> json) =>
      PdfPageBackground(
        assetId: json['assetId']! as String,
        pageNumber: (json['pageNumber'] as num).toInt(),
        pageWidth: (json['pageWidth'] as num).toDouble(),
        pageHeight: (json['pageHeight'] as num).toDouble(),
        sourceName: json['sourceName'] as String? ?? 'Documento PDF',
      );

  @override
  bool operator ==(Object other) =>
      other is PdfPageBackground &&
      other.assetId == assetId &&
      other.pageNumber == pageNumber &&
      other.pageWidth == pageWidth &&
      other.pageHeight == pageHeight &&
      other.sourceName == sourceName;

  @override
  int get hashCode =>
      Object.hash(assetId, pageNumber, pageWidth, pageHeight, sourceName);
}

@immutable
class InkTextBlock {
  const InkTextBlock({
    required this.id,
    required this.text,
    required this.dx,
    required this.dy,
    required this.width,
    this.fontSize = 32,
    this.colorValue = 0xFF202124,
    this.fontFamily = 'Roboto',
    this.bold = false,
    this.italic = false,
    this.alignment = InkTextAlignment.left,
    this.backgroundColorValue,
    this.hasBorder = false,
    this.layerId = 'default',
    this.groupId,
  });

  final String id;
  final String text;
  final double dx;
  final double dy;
  final double width;
  final double fontSize;
  final int colorValue;
  final String fontFamily;
  final bool bold;
  final bool italic;
  final InkTextAlignment alignment;
  final int? backgroundColorValue;
  final bool hasBorder;
  final String layerId;
  final String? groupId;

  Color get color => Color(colorValue);
  Color? get backgroundColor =>
      backgroundColorValue == null ? null : Color(backgroundColorValue!);
  TextAlign get textAlign => switch (alignment) {
        InkTextAlignment.left => TextAlign.left,
        InkTextAlignment.center => TextAlign.center,
        InkTextAlignment.right => TextAlign.right,
        InkTextAlignment.justify => TextAlign.justify,
      };

  InkTextBlock copyWith({
    String? text,
    double? dx,
    double? dy,
    double? width,
    double? fontSize,
    int? colorValue,
    String? fontFamily,
    bool? bold,
    bool? italic,
    InkTextAlignment? alignment,
    Object? backgroundColorValue = _inkTextUnset,
    bool? hasBorder,
    String? layerId,
    Object? groupId = _inkTextUnset,
  }) =>
      InkTextBlock(
        id: id,
        text: text ?? this.text,
        dx: dx ?? this.dx,
        dy: dy ?? this.dy,
        width: width ?? this.width,
        fontSize: fontSize ?? this.fontSize,
        colorValue: colorValue ?? this.colorValue,
        fontFamily: fontFamily ?? this.fontFamily,
        bold: bold ?? this.bold,
        italic: italic ?? this.italic,
        alignment: alignment ?? this.alignment,
        backgroundColorValue: identical(backgroundColorValue, _inkTextUnset)
            ? this.backgroundColorValue
            : backgroundColorValue as int?,
        hasBorder: hasBorder ?? this.hasBorder,
        layerId: layerId ?? this.layerId,
        groupId: identical(groupId, _inkTextUnset)
            ? this.groupId
            : groupId as String?,
      );

  Map<String, Object> toJson() => <String, Object>{
        'id': id,
        'text': text,
        'x': dx,
        'y': dy,
        'width': width,
        'fontSize': fontSize,
        'color': colorValue,
        'fontFamily': fontFamily,
        'bold': bold,
        'italic': italic,
        'alignment': alignment.name,
        if (backgroundColorValue != null)
          'backgroundColor': backgroundColorValue!,
        'hasBorder': hasBorder,
        'layerId': layerId,
        if (groupId != null) 'groupId': groupId!,
      };

  factory InkTextBlock.fromJson(Map<String, Object?> json) => InkTextBlock(
        id: json['id']! as String,
        text: json['text'] as String? ?? '',
        dx: (json['x'] as num?)?.toDouble() ?? 72,
        dy: (json['y'] as num?)?.toDouble() ?? 72,
        width: (json['width'] as num?)?.toDouble() ?? 560,
        fontSize: (json['fontSize'] as num?)?.toDouble() ?? 32,
        colorValue: (json['color'] as num?)?.toInt() ?? 0xFF202124,
        fontFamily: json['fontFamily'] as String? ?? 'Roboto',
        bold: json['bold'] as bool? ?? false,
        italic: json['italic'] as bool? ?? false,
        alignment: InkTextAlignment.values.firstWhere(
          (InkTextAlignment alignment) => alignment.name == json['alignment'],
          orElse: () => InkTextAlignment.left,
        ),
        backgroundColorValue: (json['backgroundColor'] as num?)?.toInt(),
        hasBorder: json['hasBorder'] as bool? ?? false,
        layerId: json['layerId'] as String? ?? 'default',
        groupId: json['groupId'] as String?,
      );
}

const Object _inkTextUnset = Object();

@immutable
class InkImageBlock {
  const InkImageBlock({
    required this.id,
    required this.assetId,
    required this.sourceName,
    required this.dx,
    required this.dy,
    required this.width,
    required this.height,
    this.rotation = 0,
    this.formula,
    this.layerId = 'default',
    this.groupId,
  });

  final String id;
  final String assetId;
  final String sourceName;
  final double dx;
  final double dy;
  final double width;
  final double height;
  final double rotation;
  final String? formula;
  final String layerId;
  final String? groupId;

  Rect get bounds => Rect.fromLTWH(dx, dy, width, height);

  InkImageBlock copyWith({
    String? assetId,
    String? sourceName,
    double? dx,
    double? dy,
    double? width,
    double? height,
    double? rotation,
    Object? formula = _inkTextUnset,
    String? layerId,
    Object? groupId = _inkTextUnset,
  }) =>
      InkImageBlock(
        id: id,
        assetId: assetId ?? this.assetId,
        sourceName: sourceName ?? this.sourceName,
        dx: dx ?? this.dx,
        dy: dy ?? this.dy,
        width: width ?? this.width,
        height: height ?? this.height,
        rotation: rotation ?? this.rotation,
        formula: identical(formula, _inkTextUnset)
            ? this.formula
            : formula as String?,
        layerId: layerId ?? this.layerId,
        groupId: identical(groupId, _inkTextUnset)
            ? this.groupId
            : groupId as String?,
      );

  Map<String, Object> toJson() => <String, Object>{
        'id': id,
        'assetId': assetId,
        'sourceName': sourceName,
        'x': dx,
        'y': dy,
        'width': width,
        'height': height,
        'rotation': rotation,
        if (formula != null) 'formula': formula!,
        'layerId': layerId,
        if (groupId != null) 'groupId': groupId!,
      };

  factory InkImageBlock.fromJson(Map<String, Object?> json) => InkImageBlock(
        id: json['id']! as String,
        assetId: json['assetId']! as String,
        sourceName: json['sourceName'] as String? ?? 'Imagem',
        dx: (json['x'] as num?)?.toDouble() ?? 72,
        dy: (json['y'] as num?)?.toDouble() ?? 72,
        width: (json['width'] as num?)?.toDouble() ?? 480,
        height: (json['height'] as num?)?.toDouble() ?? 320,
        rotation: (json['rotation'] as num?)?.toDouble() ?? 0,
        formula: json['formula'] as String?,
        layerId: json['layerId'] as String? ?? 'default',
        groupId: json['groupId'] as String?,
      );
}

@immutable
class InkDocument {
  InkDocument({
    required this.id,
    required this.title,
    required List<InkStroke> strokes,
    required this.updatedAt,
    this.paperStyle = PaperStyle.ruled,
    this.paperColorValue = defaultPaperColorValue,
    this.paper = const PaperAppearance(),
    this.pageWidth = defaultPageWidth,
    this.pageHeight = defaultPageHeight,
    this.pdfBackground,
    String plainText = '',
    List<InkTextBlock>? textBlocks,
    List<InkImageBlock> imageBlocks = const <InkImageBlock>[],
  })  : strokes = List<InkStroke>.unmodifiable(strokes),
        imageBlocks = List<InkImageBlock>.unmodifiable(imageBlocks),
        textBlocks = List<InkTextBlock>.unmodifiable(
          textBlocks ??
              (plainText.isEmpty
                  ? const <InkTextBlock>[]
                  : <InkTextBlock>[
                      InkTextBlock(
                        id: 'text-$id-legacy',
                        text: plainText,
                        dx: 72,
                        dy: 72,
                        width: 560,
                      ),
                    ]),
        );

  factory InkDocument.empty() => InkDocument(
        id: 'first-page',
        title: 'Minha primeira página',
        strokes: const <InkStroke>[],
        updatedAt: DateTime.now().toUtc(),
      );

  final String id;
  final String title;
  final List<InkStroke> strokes;
  final DateTime updatedAt;
  final PaperStyle paperStyle;
  final int paperColorValue;
  final PaperAppearance paper;
  final double pageWidth;
  final double pageHeight;
  final PdfPageBackground? pdfBackground;
  final List<InkTextBlock> textBlocks;
  final List<InkImageBlock> imageBlocks;

  Color get paperColor => Color(paperColorValue);
  String get plainText =>
      textBlocks.map((InkTextBlock block) => block.text).join('\n');
  Size canvasSize() =>
      pdfBackground?.canvasSize() ?? Size(pageWidth, pageHeight);

  Map<String, Object> toJson() => <String, Object>{
        'schemaVersion': 12,
        'id': id,
        'title': title,
        'updatedAt': updatedAt.toIso8601String(),
        'paperStyle': paperStyle.name,
        'paperColor': paperColorValue,
        'paper': paper.toJson(),
        'pageWidth': pageWidth,
        'pageHeight': pageHeight,
        if (pdfBackground != null) 'pdfBackground': pdfBackground!.toJson(),
        if (textBlocks.isNotEmpty)
          'textBlocks':
              textBlocks.map((InkTextBlock block) => block.toJson()).toList(),
        if (imageBlocks.isNotEmpty)
          'imageBlocks':
              imageBlocks.map((InkImageBlock block) => block.toJson()).toList(),
        'strokes': strokes.map((InkStroke stroke) => stroke.toJson()).toList(),
      };

  String encode() => jsonEncode(toJson());

  /// Sync timestamps alone must not reset a live editor or its undo history.
  bool hasSameContent(InkDocument other) {
    final first = toJson()..remove('updatedAt');
    final second = other.toJson()..remove('updatedAt');
    return jsonEncode(first) == jsonEncode(second);
  }

  factory InkDocument.decode(String source) {
    final Map<String, Object?> json =
        jsonDecode(source) as Map<String, Object?>;
    final Object? pdfJson = json['pdfBackground'];
    final Object? textBlocksJson = json['textBlocks'];
    final Object? imageBlocksJson = json['imageBlocks'];
    return InkDocument(
      id: json['id']! as String,
      title: json['title']! as String,
      updatedAt: DateTime.parse(json['updatedAt']! as String),
      paperStyle: PaperStyle.values.firstWhere(
        (PaperStyle style) => style.name == json['paperStyle'],
        orElse: () => PaperStyle.ruled,
      ),
      paperColorValue:
          (json['paperColor'] as num?)?.toInt() ?? defaultPaperColorValue,
      paper: PaperAppearance.fromJson(json['paper']),
      pageWidth: (json['pageWidth'] as num?)?.toDouble() ?? defaultPageWidth,
      pageHeight: (json['pageHeight'] as num?)?.toDouble() ?? defaultPageHeight,
      pdfBackground: pdfJson is Map
          ? PdfPageBackground.fromJson(
              Map<String, Object?>.from(pdfJson),
            )
          : null,
      plainText:
          textBlocksJson is List ? '' : json['plainText'] as String? ?? '',
      textBlocks: textBlocksJson is List
          ? textBlocksJson
              .whereType<Map>()
              .map(
                (Map value) =>
                    InkTextBlock.fromJson(Map<String, Object?>.from(value)),
              )
              .toList()
          : null,
      imageBlocks: imageBlocksJson is List
          ? imageBlocksJson
              .whereType<Map>()
              .map(
                (Map value) =>
                    InkImageBlock.fromJson(Map<String, Object?>.from(value)),
              )
              .toList()
          : const <InkImageBlock>[],
      strokes: (json['strokes']! as List<Object?>)
          .cast<Map<String, Object?>>()
          .map(InkStroke.fromJson)
          .toList(),
    );
  }
}
