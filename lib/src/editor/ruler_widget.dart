import 'package:flutter/material.dart';

import 'ink_controller.dart';

class VirtualRulerWidget extends StatefulWidget {
  const VirtualRulerWidget({
    required this.controller,
    super.key,
  });

  final InkController controller;

  @override
  State<VirtualRulerWidget> createState() => _VirtualRulerWidgetState();
}

class _VirtualRulerWidgetState extends State<VirtualRulerWidget> {
  double _baseAngle = 0.0;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (BuildContext context, Widget? child) {
        if (!widget.controller.showRuler) return const SizedBox.shrink();

        return Positioned(
          left: widget.controller.rulerPosition.dx - 1500,
          top: widget.controller.rulerPosition.dy - 40,
          width: 3000,
          height: 80,
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onScaleStart: (ScaleStartDetails details) {
              _baseAngle = widget.controller.rulerAngle;
            },
            onScaleUpdate: (ScaleUpdateDetails details) {
              widget.controller.transformRuler(
                details.focalPointDelta,
                _baseAngle + details.rotation,
              );
            },
            child: Transform.rotate(
              angle: widget.controller.rulerAngle,
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.amber.withAlpha(89),
                  border: const Border(
                    top: BorderSide(color: Colors.amber, width: 2),
                    bottom: BorderSide(color: Colors.amber, width: 2),
                  ),
                ),
                child: CustomPaint(
                  painter: _RulerTicksPainter(),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _RulerTicksPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final Paint paint = Paint()
      ..color = Colors.amber.shade800
      ..strokeWidth = 1.5;

    for (double x = 0; x < size.width; x += 10) {
      final bool major = (x % 50) == 0;
      final double tickHeight = major ? 20 : 10;
      canvas.drawLine(Offset(x, 0), Offset(x, tickHeight), paint);
      canvas.drawLine(
          Offset(x, size.height), Offset(x, size.height - tickHeight), paint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
