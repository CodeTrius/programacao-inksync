import 'package:flutter/material.dart';
import '../storage/android_editor_preferences.dart';
import 'ink_controller.dart';
import 'writing_window_controller.dart';

class AndroidEditorScope extends InheritedWidget {
  const AndroidEditorScope(
      {required this.controller,
      required this.dock,
      required this.window,
      required this.windowHeight,
      required this.historyGestures,
      required this.onToggleWindow,
      required this.onDockSettings,
      required this.onToggleHistoryGestures,
      required this.onConvert,
      required this.onPageInteraction,
      required this.onPlaceWindow,
      required super.child,
      super.key});
  final InkController controller;
  final EditorDock dock;
  final WritingWindowController? window;
  final double windowHeight;
  final bool historyGestures;
  final VoidCallback onToggleWindow,
      onDockSettings,
      onToggleHistoryGestures,
      onConvert;
  final ValueChanged<InkController> onPageInteraction;
  final void Function(InkController controller, Offset position) onPlaceWindow;
  bool get vertical => dock == EditorDock.left || dock == EditorDock.right;
  static AndroidEditorScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AndroidEditorScope>();

  static bool placeWindow(
      BuildContext context, InkController controller, Offset position) {
    final AndroidEditorScope? scope = maybeOf(context);
    if (scope?.window?.picking != true) return false;
    scope!.onPlaceWindow(controller, position);
    return true;
  }

  @override
  bool updateShouldNotify(AndroidEditorScope oldWidget) =>
      controller != oldWidget.controller ||
      dock != oldWidget.dock ||
      window != oldWidget.window ||
      windowHeight != oldWidget.windowHeight ||
      historyGestures != oldWidget.historyGestures;
}

class EditorCanvasPosition extends StatelessWidget {
  const EditorCanvasPosition({required this.child, super.key});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final AndroidEditorScope? scope = AndroidEditorScope.maybeOf(context);
    return Positioned.fill(
      top: scope?.dock == EditorDock.top ? 80 : 0,
      left: scope?.dock == EditorDock.left ? 80 : 0,
      right: scope?.dock == EditorDock.right ? 80 : 0,
      bottom: (scope?.windowHeight ?? 0) +
          (scope?.dock == EditorDock.bottom ? 80 : 0),
      child: child,
    );
  }
}

class EditorToolbarDock extends StatelessWidget {
  const EditorToolbarDock({required this.child, super.key});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final AndroidEditorScope? scope = AndroidEditorScope.maybeOf(context);
    final EditorDock dock = scope?.dock ?? EditorDock.bottom;
    return Positioned(
      key: ValueKey<String>('editor-dock-${dock.name}'),
      left: dock == EditorDock.right ? null : 12,
      right: dock == EditorDock.left ? null : 12,
      top: dock == EditorDock.bottom ? null : 12,
      bottom: dock == EditorDock.top ? null : 14 + (scope?.windowHeight ?? 0),
      width: scope?.vertical == true ? 60 : null,
      child: child,
    );
  }
}

class EditorToolbarSlot extends StatelessWidget {
  const EditorToolbarSlot({required this.child, super.key});
  final Widget child;
  @override
  Widget build(BuildContext context) =>
      AndroidEditorScope.maybeOf(context)?.vertical == true
          ? Expanded(child: child)
          : child;
}

class WritingRegionOverlay extends StatelessWidget {
  const WritingRegionOverlay({required this.controller, super.key});
  final InkController controller;
  @override
  Widget build(BuildContext context) {
    final AndroidEditorScope? scope = AndroidEditorScope.maybeOf(context);
    final WritingWindowController? window = scope?.window;
    if (window == null || scope!.controller != controller) {
      return const SizedBox.shrink();
    }
    return Positioned.fill(
        child: ListenableBuilder(
      listenable: window,
      builder: (BuildContext context, Widget? child) =>
          Stack(children: <Widget>[
        if (window.picking)
          Positioned.fill(child: ColoredBox(color: Colors.blue.withAlpha(16))),
        Positioned.fromRect(
            rect: window.region,
            child: IgnorePointer(
                child: DecoratedBox(
              key: const ValueKey<String>('writing-region'),
              decoration: BoxDecoration(
                  border: Border.all(color: Colors.blue, width: 2),
                  color: Colors.blue.withAlpha(12)),
            ))),
      ]),
    ));
  }
}
