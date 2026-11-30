import 'package:flutter/material.dart';

import 'ink_document.dart';
import 'pen_response.dart';

/// A device-local shortcut, separate from notebook content and undo history.
@immutable
class FavoritePen {
  const FavoritePen({
    required this.style,
    required this.color,
    required this.width,
    this.name = '',
    this.response,
  });

  final InkStrokeStyle style;
  final Color color;
  final double width;
  final String name;
  final PenResponse? response;

  static const double minWidth = 1.2;
  static const double maxWidth = 12;
  static const List<InkStrokeStyle> styles = <InkStrokeStyle>[
    InkStrokeStyle.ballpoint,
    InkStrokeStyle.fountain,
    InkStrokeStyle.brush,
    InkStrokeStyle.pencil,
    InkStrokeStyle.marker,
    InkStrokeStyle.highlighter,
  ];
  static const List<FavoritePen> defaults = <FavoritePen>[
    FavoritePen(
        style: InkStrokeStyle.ballpoint, color: Color(0xFF202124), width: 2.4),
    FavoritePen(
        style: InkStrokeStyle.ballpoint, color: Color(0xFF1A73E8), width: 4),
    FavoritePen(
        style: InkStrokeStyle.highlighter, color: Color(0xFFF9AB00), width: 6),
  ];

  bool get isValid =>
      styles.contains(style) &&
      color.a == 1 &&
      width.isFinite &&
      width >= minWidth &&
      width <= maxWidth;

  Map<String, Object> toJson() => <String, Object>{
        'style': style.name,
        'color': color.toARGB32(),
        'width': width,
        'name': name,
        if (response != null) 'response': response!.toJson(),
      };

  static FavoritePen? tryParse(Object? value) {
    if (value is! Map<String, dynamic>) return null;
    final Object? color = value['color'];
    final Object? width = value['width'];
    if (color is! int ||
        color < 0xFF000000 ||
        color > 0xFFFFFFFF ||
        width is! num) {
      return null;
    }
    for (final InkStrokeStyle style in styles) {
      if (style.name != value['style']) continue;
      final FavoritePen pen = FavoritePen(
          style: style,
          color: Color(color),
          width: width.toDouble(),
          name: value['name'] is String
              ? (value['name'] as String)
                  .substring(0, (value['name'] as String).length.clamp(0, 40))
              : '',
          response: value['response'] is Map
              ? PenResponse.fromJson(value['response'] as Map)
              : null);
      return pen.isValid ? pen : null;
    }
    return null;
  }
}
