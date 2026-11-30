import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

/// Background hit surface for a confirmed mouse double click in page coordinates.
/// Place below interactive text and images so their own gestures take precedence.
class DesktopTextEntrySurface extends StatefulWidget {
  const DesktopTextEntrySurface({
    required this.enabled,
    required this.onDoubleClick,
    super.key,
  });

  final bool enabled;
  final ValueChanged<Offset> onDoubleClick;

  @override
  State<DesktopTextEntrySurface> createState() =>
      _DesktopTextEntrySurfaceState();
}

class _DesktopTextEntrySurfaceState extends State<DesktopTextEntrySurface> {
  Offset? _position;

  @override
  Widget build(BuildContext context) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        supportedDevices: const <PointerDeviceKind>{PointerDeviceKind.mouse},
        onDoubleTapDown: widget.enabled
            ? (TapDownDetails details) => _position = details.localPosition
            : null,
        onDoubleTap: widget.enabled
            ? () {
                final Offset? position = _position;
                _position = null;
                if (position != null) widget.onDoubleClick(position);
              }
            : null,
        onDoubleTapCancel: widget.enabled ? () => _position = null : null,
        child: const SizedBox.expand(),
      );
}
