import 'dart:math' as math;
import 'brush_appearance.dart';

/// Applied to new samples only. Recorded pressure remains portable between devices.
class PenResponse {
  const PenResponse(
      {this.sensitivity = 1,
      this.minimum = 0,
      this.maximum = 1,
      this.opacity = 1,
      this.brush = const BrushAppearance(),
      this.smoothing = 2});
  final double sensitivity, minimum, maximum, opacity;
  final int smoothing;
  final BrushAppearance brush;
  double map(double pressure) => (minimum +
          (maximum - minimum) * math.pow(pressure.clamp(0, 1), 1 / sensitivity))
      .clamp(.05, 1)
      .toDouble();
  Map<String, Object?> toJson() => {
        'sensitivity': sensitivity,
        'minimum': minimum,
        'maximum': maximum,
        'opacity': opacity,
        'brush': brush.toJson(),
        'smoothing': smoothing
      };
  factory PenResponse.fromJson(Map data) {
    double number(String key, double fallback, double low, double high) {
      final value = data[key];
      return value is num && value.isFinite
          ? value.toDouble().clamp(low, high)
          : fallback;
    }

    final min = number('minimum', 0, 0, .95);
    return PenResponse(
        brush: BrushAppearance.fromJson(data['brush']),
        opacity: number('opacity', 1, .1, 1),
        sensitivity: number('sensitivity', 1, .4, 2.5),
        minimum: min,
        maximum: number('maximum', 1, min + .05, 1),
        smoothing: number('smoothing', 2, 0, 3).round());
  }
  PenResponse copyWith(
          {double? sensitivity,
          double? minimum,
          double? maximum,
          double? opacity,
          BrushAppearance? brush,
          int? smoothing}) =>
      PenResponse(
          brush: brush ?? this.brush,
          sensitivity: sensitivity ?? this.sensitivity,
          minimum: minimum ?? this.minimum,
          maximum: maximum ?? this.maximum,
          opacity: opacity ?? this.opacity,
          smoothing: smoothing ?? this.smoothing);
  @override
  bool operator ==(Object other) =>
      other is PenResponse &&
      brush == other.brush &&
      sensitivity == other.sensitivity &&
      minimum == other.minimum &&
      maximum == other.maximum &&
      opacity == other.opacity &&
      smoothing == other.smoothing;
  @override
  int get hashCode =>
      Object.hash(sensitivity, minimum, maximum, opacity, smoothing, brush);
}
