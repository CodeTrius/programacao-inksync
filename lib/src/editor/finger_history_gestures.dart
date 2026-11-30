import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import 'ink_controller.dart';

/// Cancels in-flight taps when continuous scrolling activates another page.
class HistoryGestureGuard {
  int generation = 0;
  bool blocked = false;

  void suspendUntilNextFrame() {
    blocked = true;
    final int version = ++generation;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (generation == version) blocked = false;
    });
  }
}

/// Observes taps without joining the gesture arena used by pan and pinch.
class FingerHistoryGestures extends StatefulWidget {
  const FingerHistoryGestures(
      {required this.controller,
      required this.child,
      this.enabled = true,
      this.isHistoryArea,
      this.guard,
      super.key});
  final InkController controller;
  final Widget child;
  final bool enabled;
  final bool Function(Offset position)? isHistoryArea;
  final HistoryGestureGuard? guard;

  @override
  State<FingerHistoryGestures> createState() => _FingerHistoryGesturesState();
}

class _FingerHistoryGesturesState extends State<FingerHistoryGestures> {
  final Map<int, Offset> _touches = <int, Offset>{};
  final Set<int> _pens = <int>{};
  Timer? _tapTimeout;
  Timer? _penCooldown;
  bool _valid = false;
  bool _released = false;
  int _peak = 0;
  Duration _firstDown = Duration.zero;
  int? _guardGeneration;

  @override
  void didUpdateWidget(FingerHistoryGestures oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller || !widget.enabled) {
      _valid = false;
    }
  }

  bool _isPen(PointerEvent event) =>
      event.kind == PointerDeviceKind.stylus ||
      event.kind == PointerDeviceKind.invertedStylus;

  void _down(PointerDownEvent event) {
    if (_isPen(event)) {
      _pens.add(event.pointer);
      _penCooldown?.cancel();
      _valid = false;
      return;
    }
    if (event.kind != PointerDeviceKind.touch) return;
    if (_touches.isEmpty) {
      _valid = widget.enabled &&
          !(widget.guard?.blocked ?? false) &&
          !widget.controller.isDrawing &&
          _pens.isEmpty &&
          !(_penCooldown?.isActive ?? false);
      _peak = 0;
      _released = false;
      _firstDown = event.timeStamp;
      _guardGeneration = widget.guard?.generation;
      _tapTimeout?.cancel();
      _tapTimeout =
          Timer(const Duration(milliseconds: 300), () => _valid = false);
    }
    if (_released ||
        !(widget.isHistoryArea?.call(event.localPosition) ?? true) ||
        event.timeStamp - _firstDown > const Duration(milliseconds: 140) ||
        event.radiusMajor > 30) {
      _valid = false;
    }
    _touches[event.pointer] = event.position;
    if (_touches.length > _peak) _peak = _touches.length;
    if (_peak > 3) _valid = false;
  }

  void _move(PointerMoveEvent event) {
    final Offset? start = _touches[event.pointer];
    if (start != null && (event.position - start).distance > 8) _valid = false;
    if (_isPen(event)) _valid = false;
  }

  void _end(PointerEvent event) {
    if (_isPen(event)) {
      _pens.remove(event.pointer);
      _valid = false;
      _penCooldown?.cancel();
      _penCooldown = Timer(const Duration(milliseconds: 400), () {});
      return;
    }
    final Offset? start = _touches.remove(event.pointer);
    if (start == null) return;
    if (event is PointerCancelEvent || (event.position - start).distance > 8) {
      _valid = false;
    }
    _released = true;
    if (_touches.isNotEmpty) return;
    _tapTimeout?.cancel();
    final bool perform = _valid &&
        widget.enabled &&
        !widget.controller.isDrawing &&
        !(widget.guard?.blocked ?? false) &&
        _guardGeneration == widget.guard?.generation;
    _valid = false;
    if (perform && _peak == 2) widget.controller.undo();
    if (perform && _peak == 3) widget.controller.redo();
  }

  @override
  void dispose() {
    _tapTimeout?.cancel();
    _penCooldown?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: _down,
        onPointerMove: _move,
        onPointerUp: _end,
        onPointerCancel: _end,
        child: widget.child,
      );
}
