import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// Keeps touch zoom controls compact; pinching the page remains available.
class EditorZoomControls extends StatelessWidget {
  const EditorZoomControls(
      {required this.zoom, required this.onChanged, super.key});

  final double zoom;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final bool touch = defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
    final String label = '${(zoom * 100).round()}%';
    if (touch || MediaQuery.sizeOf(context).width < 600) {
      return PopupMenuButton<double>(
        tooltip: 'Zoom da página',
        onSelected: onChanged,
        itemBuilder: (BuildContext context) =>
            <double>[0.25, 0.5, 0.75, 1, 1.5, 2, 3]
                .map((double value) => PopupMenuItem<double>(
                      value: value,
                      child: Text('${(value * 100).round()}%'),
                    ))
                .toList(),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 64, minHeight: 48),
          child: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
            Text(label),
            const Icon(Icons.arrow_drop_down, size: 20),
          ]),
        ),
      );
    }
    return Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
      IconButton(
        tooltip: 'Diminuir zoom',
        onPressed: zoom <= 0.25
            ? null
            : () => onChanged((zoom / 1.15).clamp(0.25, 3).toDouble()),
        icon: const Icon(Icons.remove),
      ),
      Tooltip(
        message: 'Redefinir zoom (100%)',
        child: TextButton(onPressed: () => onChanged(1), child: Text(label)),
      ),
      IconButton(
        tooltip: 'Aumentar zoom',
        onPressed: zoom >= 3
            ? null
            : () => onChanged((zoom * 1.15).clamp(0.25, 3).toDouble()),
        icon: const Icon(Icons.add),
      ),
    ]);
  }
}
