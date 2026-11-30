import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

Future<T?> showEditorPanel<T>(BuildContext context, WidgetBuilder builder) {
  final desktop = defaultTargetPlatform == TargetPlatform.windows ||
      defaultTargetPlatform == TargetPlatform.macOS ||
      defaultTargetPlatform == TargetPlatform.linux;
  if (desktop && MediaQuery.sizeOf(context).width >= 1000) {
    return showDialog<T>(
        context: context,
        builder: (context) => Dialog(
            alignment: Alignment.centerRight,
            insetPadding: const EdgeInsets.all(12),
            clipBehavior: Clip.antiAlias,
            child: SizedBox(width: 460, child: builder(context))));
  }
  return showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: builder);
}
