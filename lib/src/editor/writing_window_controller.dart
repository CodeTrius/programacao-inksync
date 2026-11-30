import 'dart:math' as math;
import 'package:flutter/material.dart';

class WritingWindowController extends ChangeNotifier {
  Offset _origin = const Offset(96, 35);
  Size _pageSize = const Size(1400, 1900);
  Size _viewport = const Size(800, 160);
  double _zoom = 2.5;
  bool picking = false;
  bool autoAdvance = false;
  Offset get origin => _origin;
  double get zoom => _zoom;
  Size get pageSize => _pageSize;
  Size get regionSize => Size(
      math.min(_pageSize.width, _viewport.width / _zoom),
      math.min(_pageSize.height, _viewport.height / _zoom));
  Rect get region => _origin & regionSize;
  Offset toPage(Offset local) => _origin + local / _zoom;

  void updatePageSize(Size pageSize) => configure(pageSize, _viewport);

  void configure(Size pageSize, Size viewport) {
    if (_pageSize == pageSize && _viewport == viewport) return;
    _pageSize = pageSize;
    _viewport = viewport;
    _clamp();
    notifyListeners();
  }

  void reset({Size? pageSize}) {
    if (pageSize != null) _pageSize = pageSize;
    _origin = const Offset(96, 35);
    picking = false;
    _clamp();
    notifyListeners();
  }

  void _clamp() => _origin = Offset(
        _origin.dx
            .clamp(0, math.max(0, _pageSize.width - regionSize.width))
            .toDouble(),
        _origin.dy
            .clamp(0, math.max(0, _pageSize.height - regionSize.height))
            .toDouble(),
      );

  void place(Offset point) {
    _origin = point;
    picking = false;
    _clamp();
    notifyListeners();
  }

  void setZoom(double value) {
    _zoom = value.clamp(1.5, 4);
    _clamp();
    notifyListeners();
  }

  void pick() {
    picking = !picking;
    notifyListeners();
  }

  void setAutoAdvance(bool value) {
    autoAdvance = value;
    notifyListeners();
  }

  void advance({bool backwards = false}) {
    final double dx = regionSize.width * 0.75 * (backwards ? -1 : 1);
    if (!backwards && _origin.dx + regionSize.width >= _pageSize.width - 1) {
      nextLine();
    } else {
      place(_origin + Offset(dx, 0));
    }
  }

  void nextLine() => place(Offset(
      math.min(96, math.max(0, _pageSize.width - regionSize.width)),
      _origin.dy + 42));
}
