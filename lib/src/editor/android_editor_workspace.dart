import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../storage/android_editor_preferences.dart';
import '../storage/notebook_storage.dart';
import 'android_editor_scope.dart';
import 'finger_history_gestures.dart';
import 'handwriting_conversion_dialog.dart';
import 'ink_controller.dart';
import 'writing_window_controller.dart';
import 'writing_zoom_window.dart';
import 'desktop_editor_workspace.dart';

class AndroidEditorWorkspace extends StatefulWidget {
  const AndroidEditorWorkspace(
      {required this.child,
      required this.controller,
      required this.storage,
      this.pageId,
      this.preferences,
      super.key});
  final Widget child;
  final InkController? controller;
  final NotebookStorage storage;
  final String? pageId;
  final AndroidEditorPreferences? preferences;
  @override
  State<AndroidEditorWorkspace> createState() => _AndroidEditorWorkspaceState();
}

class _AndroidEditorWorkspaceState extends State<AndroidEditorWorkspace> {
  final WritingWindowController _window = WritingWindowController();
  final HistoryGestureGuard _historyGuard = HistoryGestureGuard();
  bool _showWindow = false;
  String? _windowPageId;
  AndroidEditorPreferences get _preferences =>
      widget.preferences ?? AndroidEditorPreferences.shared;
  bool get _android =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  void initState() {
    super.initState();
    _windowPageId = widget.pageId;
    if (_android) unawaited(_preferences.load().catchError((Object _) {}));
  }

  @override
  void didUpdateWidget(AndroidEditorWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller ||
        oldWidget.pageId != widget.pageId) {
      _historyGuard.suspendUntilNextFrame();
      if (widget.controller != null) {
        if (widget.pageId != null && widget.pageId == _windowPageId) {
          _window.updatePageSize(widget.controller!.canvasSize);
        } else {
          _window.reset(pageSize: widget.controller!.canvasSize);
        }
        _windowPageId = widget.pageId;
      }
    }
  }

  void _onPageInteraction(InkController controller) {
    if (controller != widget.controller) _historyGuard.suspendUntilNextFrame();
  }

  void _placeWindow(InkController controller, Offset position) {
    if (controller == widget.controller) {
      _window.place(position);
    } else {
      // Activation is synchronous, but the workspace receives its new page
      // at the next build. Position after that reset, using the new page size.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _showWindow && widget.controller == controller) {
          _window.place(position);
        }
      });
    }
  }

  Future<void> _savePreferences({EditorDock? dock, bool? gestures}) async {
    try {
      await _preferences.update(dock: dock, historyGestures: gestures);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text(
                'Não foi possível salvar a preferência. Tente novamente.')));
      }
    }
  }

  Future<void> _chooseDock() async {
    final EditorDock? dock = await showModalBottomSheet<EditorDock>(
        context: context,
        showDragHandle: true,
        builder: (BuildContext context) => SafeArea(
                child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
                const ListTile(title: Text('Posição da barra de ferramentas')),
                for (final EditorDock dock in EditorDock.values)
                  ListTile(
                      title: Text(switch (dock) {
                        EditorDock.bottom => 'Embaixo',
                        EditorDock.top => 'Em cima',
                        EditorDock.left => 'Lateral esquerda',
                        EditorDock.right => 'Lateral direita',
                      }),
                      selected: _preferences.dock == dock,
                      trailing: _preferences.dock == dock
                          ? const Icon(Icons.check)
                          : null,
                      onTap: () => Navigator.of(context).pop(dock)),
              ]),
            )));
    if (dock != null && mounted) await _savePreferences(dock: dock);
  }

  void _toggleWindow() {
    if (widget.controller?.isDrawing == true) return;
    setState(() => _showWindow = !_showWindow);
    if (_showWindow &&
        widget.controller?.tool != EditorTool.pen &&
        widget.controller?.tool != EditorTool.highlighter &&
        widget.controller?.tool != EditorTool.eraser) {
      widget.controller?.selectTool(EditorTool.pen);
    }
  }

  @override
  void dispose() {
    _window.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final InkController? controller = widget.controller;
    if (controller == null) return widget.child;
    if (!_android) {
      return DesktopEditorWorkspace(
          storage: widget.storage,
          ink: controller,
          pageId: widget.pageId,
          child: widget.child);
    }
    return ListenableBuilder(
      listenable: _preferences,
      builder: (BuildContext context, Widget? child) => LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
        // Leave usable page space in portrait, landscape and split study panes.
        final double height =
            _showWindow ? math.min(260, constraints.maxHeight * 0.43) : 0;
        return AndroidEditorScope(
          controller: controller,
          dock: _preferences.dock,
          window: _showWindow ? _window : null,
          windowHeight: height,
          historyGestures: _preferences.historyGestures,
          onToggleWindow: _toggleWindow,
          onDockSettings: _chooseDock,
          onToggleHistoryGestures: () =>
              _savePreferences(gestures: !_preferences.historyGestures),
          onConvert: () => showHandwritingConversion(context, controller),
          onPageInteraction: _onPageInteraction,
          onPlaceWindow: _placeWindow,
          child: FingerHistoryGestures(
              controller: controller,
              enabled: _preferences.historyGestures,
              guard: _historyGuard,
              isHistoryArea: (Offset point) {
                final EditorDock dock = _preferences.dock;
                final Rect page = Rect.fromLTRB(
                    dock == EditorDock.left ? 80 : 0,
                    dock == EditorDock.top ? 80 : 0,
                    constraints.maxWidth - (dock == EditorDock.right ? 80 : 0),
                    constraints.maxHeight -
                        height -
                        (dock == EditorDock.bottom ? 80 : 0));
                final Rect input = Rect.fromLTRB(
                    8,
                    constraints.maxHeight - height + 52,
                    constraints.maxWidth - 8,
                    constraints.maxHeight - 4);
                return page.contains(point) ||
                    (_showWindow && input.contains(point));
              },
              child: Stack(children: <Widget>[
                Positioned.fill(child: widget.child),
                if (_showWindow)
                  Positioned(
                      left: 8,
                      right: 8,
                      bottom: 4,
                      height: math.max(60, height - 8),
                      child: WritingZoomWindow(
                          controller: controller,
                          window: _window,
                          storage: widget.storage,
                          onClose: _toggleWindow)),
              ])),
        );
      }),
    );
  }
}
