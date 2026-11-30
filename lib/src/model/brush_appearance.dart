enum InkNib { natural, round, square }

/// Stored with each stroke; changing a tool never changes existing ink.
class BrushAppearance {
  const BrushAppearance(
      {this.nib = InkNib.natural,
      this.angle = -45,
      this.nibWidth = 1,
      this.grain = 1,
      this.graphite = 1});
  final InkNib nib;
  final double angle, nibWidth, grain, graphite;
  BrushAppearance copyWith(
          {InkNib? nib,
          double? angle,
          double? nibWidth,
          double? grain,
          double? graphite}) =>
      BrushAppearance(
          nib: nib ?? this.nib,
          angle: angle ?? this.angle,
          nibWidth: nibWidth ?? this.nibWidth,
          grain: grain ?? this.grain,
          graphite: graphite ?? this.graphite);
  Map<String, Object> toJson() => {
        'nib': nib.name,
        'angle': angle,
        'nibWidth': nibWidth,
        'grain': grain,
        'graphite': graphite
      };
  factory BrushAppearance.fromJson(Object? value) {
    if (value is! Map) return const BrushAppearance();
    double n(String key, double fallback, double low, double high) {
      final v = value[key];
      return v is num && v.isFinite ? v.toDouble().clamp(low, high) : fallback;
    }

    return BrushAppearance(
        nib: InkNib.values.firstWhere((e) => e.name == value['nib'],
            orElse: () => InkNib.natural),
        angle: n('angle', -45, -90, 90),
        nibWidth: n('nibWidth', 1, .3, 3),
        grain: n('grain', 1, 0, 2),
        graphite: n('graphite', 1, .3, 2));
  }
  @override
  bool operator ==(Object other) =>
      other is BrushAppearance &&
      nib == other.nib &&
      angle == other.angle &&
      nibWidth == other.nibWidth &&
      grain == other.grain &&
      graphite == other.graphite;
  @override
  int get hashCode => Object.hash(nib, angle, nibWidth, grain, graphite);
}
