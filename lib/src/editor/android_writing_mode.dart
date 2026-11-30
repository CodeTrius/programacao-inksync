import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

// A temporary view mode: never synchronized or restored over the library.
final _writingOwner = ValueNotifier<Object?>(null);

class AndroidEditorScaffold extends StatefulWidget {
  const AndroidEditorScaffold(
      {required this.appBar, required this.body, super.key});
  final PreferredSizeWidget appBar;
  final Widget body;
  @override
  State<AndroidEditorScaffold> createState() => _AndroidEditorScaffoldState();
}

class _AndroidEditorScaffoldState extends State<AndroidEditorScaffold> {
  @override
  void dispose() {
    // Notify the outer tab strip after its route has finished unmounting.
    if (identical(_writingOwner.value, this)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (identical(_writingOwner.value, this)) _writingOwner.value = null;
      });
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Object?>(
        valueListenable: _writingOwner,
        builder: (context, owner, _) {
          final android =
              !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
          final focused = android && identical(owner, this);
          return _WritingModeScope(
            enabled: android,
            focused: focused,
            toggle: () => _writingOwner.value = focused ? null : this,
            child: Scaffold(
              appBar: focused ? null : widget.appBar,
              body: widget.body,
              floatingActionButton: focused
                  ? const Material(
                      shape: CircleBorder(),
                      elevation: 2,
                      child: AndroidWritingModeButton())
                  : null,
              floatingActionButtonLocation: FloatingActionButtonLocation.endTop,
            ),
          );
        },
      );
}

class _WritingModeScope extends InheritedWidget {
  const _WritingModeScope(
      {required this.enabled,
      required this.focused,
      required this.toggle,
      required super.child});
  final bool enabled, focused;
  final VoidCallback toggle;
  @override
  bool updateShouldNotify(_WritingModeScope oldWidget) =>
      focused != oldWidget.focused || enabled != oldWidget.enabled;
}

class AndroidWritingModeButton extends StatelessWidget {
  const AndroidWritingModeButton({super.key});
  @override
  Widget build(BuildContext context) {
    final scope =
        context.dependOnInheritedWidgetOfExactType<_WritingModeScope>();
    if (scope?.enabled != true) return const SizedBox.shrink();
    return IconButton(
      tooltip: scope!.focused ? 'Mostrar menus' : 'Modo de escrita',
      onPressed: scope.toggle,
      icon: Icon(scope.focused ? Icons.fullscreen_exit : Icons.fullscreen),
    );
  }
}

class WritingModeTabsHeader extends StatelessWidget {
  const WritingModeTabsHeader({required this.child, super.key});
  final Widget child;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Object?>(
        valueListenable: _writingOwner,
        child: child,
        builder: (_, owner, child) => !kIsWeb &&
                defaultTargetPlatform == TargetPlatform.android &&
                owner != null
            ? const SizedBox.shrink()
            : child!,
      );
}
