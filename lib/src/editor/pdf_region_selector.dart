import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

class PdfRegionSelectionController extends ChangeNotifier {
  bool _enabled = false;
  Rect? _region;
  bool _dragging = false;
  bool get enabled => _enabled;
  Rect? get region => _region;
  bool get canSend =>
      _enabled &&
      !_dragging &&
      _region != null &&
      _region!.width >= 8 &&
      _region!.height >= 8;

  void setEnabled(bool enabled) {
    _enabled = enabled;
    clear();
  }

  void clear() {
    _region = null;
    _dragging = false;
    notifyListeners();
  }

  void _update(Rect region, {required bool dragging}) {
    _region = region;
    _dragging = dragging;
    notifyListeners();
  }
}

/// Placed inside the transformed page: pointer local coordinates and the
/// selection always share the document's coordinate system, even after zoom.
/// Touch is ignored here so fingers can still pan and pinch the PDF.
class PdfRegionSelector extends StatefulWidget {
  const PdfRegionSelector(
      {required this.controller, required this.pageSize, super.key});
  final PdfRegionSelectionController controller;
  final Size pageSize;

  @override
  State<PdfRegionSelector> createState() => _PdfRegionSelectorState();
}

class _PdfRegionSelectorState extends State<PdfRegionSelector> {
  int? _pointer;
  Offset? _anchor;

  Offset _clamp(Offset point) => Offset(
        point.dx.clamp(0, widget.pageSize.width),
        point.dy.clamp(0, widget.pageSize.height),
      );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.controller,
        builder: (context, _) => IgnorePointer(
          ignoring: !widget.controller.enabled,
          child: MouseRegion(
            cursor: SystemMouseCursors.precise,
            child: Listener(
              key: const ValueKey('pdf-region-selection-surface'),
              behavior: HitTestBehavior.opaque,
              onPointerDown: (event) {
                if (_pointer != null || event.kind == PointerDeviceKind.touch) {
                  return;
                }
                if (event.kind == PointerDeviceKind.mouse &&
                    event.buttons != kPrimaryMouseButton) {
                  return;
                }
                _pointer = event.pointer;
                _anchor = _clamp(event.localPosition);
                widget.controller._update(Rect.fromPoints(_anchor!, _anchor!),
                    dragging: true);
              },
              onPointerMove: (event) {
                if (event.pointer != _pointer) return;
                widget.controller._update(
                    Rect.fromPoints(_anchor!, _clamp(event.localPosition)),
                    dragging: true);
              },
              onPointerUp: (event) {
                if (event.pointer != _pointer) return;
                _pointer = null;
                widget.controller._update(
                    Rect.fromPoints(_anchor!, _clamp(event.localPosition)),
                    dragging: false);
              },
              onPointerCancel: (event) {
                if (event.pointer != _pointer) return;
                _pointer = null;
                widget.controller.clear();
              },
              child: CustomPaint(
                  painter: _RegionPainter(widget.controller.region,
                      Theme.of(context).colorScheme.primary)),
            ),
          ),
        ),
      );
}

class _RegionPainter extends CustomPainter {
  const _RegionPainter(this.region, this.color);
  final Rect? region;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final Rect? rect = region;
    if (rect == null || rect.isEmpty) return;
    canvas.drawRect(rect, Paint()..color = color.withAlpha(45));
    canvas.drawRect(
        rect,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4);
    for (final point in [
      rect.topLeft,
      rect.topRight,
      rect.bottomLeft,
      rect.bottomRight
    ]) {
      canvas.drawCircle(point, 7, Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(_RegionPainter oldDelegate) =>
      region != oldDelegate.region || color != oldDelegate.color;
}
