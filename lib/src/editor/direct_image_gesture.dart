import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../model/ink_document.dart';
import 'ink_controller.dart';

/// The image identifies the target. The enclosing page supplies deltas in
/// paper coordinates, regardless of the zoom or rotation of the image.
class DirectImageGesture {
  DirectImageGesture(this.onNavigationChanged);
  final VoidCallback onNavigationChanged;
  final Set<int> _touches = {};
  final Set<int> _controls = {};
  InkController? _ink;
  String? _id;
  int? _pointer;
  Offset _start = Offset.zero, _delta = Offset.zero;
  Alignment? _corner;
  bool _dragAllowed = false, _moving = false, _moved = false;

  bool get blocksNavigation =>
      _controls.isNotEmpty || _pointer != null && _dragAllowed;
  bool owns(int pointer) => pointer == _pointer || _controls.contains(pointer);

  void controlDown(PointerDownEvent event) {
    _controls.add(event.pointer);
    onNavigationChanged();
  }

  void viewportDown(PointerDownEvent event) {
    if (event.kind != PointerDeviceKind.touch) return;
    _touches.add(event.pointer);
    if (_touches.length > 1) cancel();
  }

  void viewportEnd(PointerEvent event) {
    _touches.remove(event.pointer);
    if (_controls.remove(event.pointer)) onNavigationChanged();
    // The original page may have been replaced while the pointer was down.
    if (owns(event.pointer)) cancel();
  }

  void hit(InkController ink, InkImageBlock image, PointerDownEvent event,
      Alignment? corner) {
    final mouse = event.kind == PointerDeviceKind.mouse;
    final touch = event.kind == PointerDeviceKind.touch;
    final explicit = ink.tool == EditorTool.image;
    if ((!touch && !mouse && !explicit) ||
        (mouse && event.buttons != kPrimaryMouseButton) ||
        _touches.isNotEmpty ||
        _pointer != null ||
        ink.isDrawing ||
        !ink.layerEditable(image.layerId) ||
        (mouse && ink.tool == EditorTool.lasso)) {
      return;
    }
    _pointer = event.pointer;
    _ink = ink;
    _id = image.id;
    _corner = corner;
    _start = event.position;
    _delta = Offset.zero;
    _dragAllowed = mouse || explicit || ink.selectedImageId == image.id;
    if (mouse) _select();
    if (_dragAllowed) onNavigationChanged();
  }

  void _select() {
    FocusManager.instance.primaryFocus?.unfocus();
    if (_ink?.isDisposed == false) _ink!.selectImage(_id, switchTool: false);
  }

  bool move(PointerMoveEvent event) {
    if (_controls.contains(event.pointer)) return true;
    if (!owns(event.pointer)) return false;
    if (_ink!.isDisposed) {
      _release();
      return true;
    }
    _delta += event.localDelta;
    final slop = event.kind == PointerDeviceKind.mouse ? 2.0 : kTouchSlop;
    _moved |= (event.position - _start).distance > slop;
    if (!_moved || !_dragAllowed) return true;
    final ink = _ink!;
    final first = !_moving;
    if (first) {
      ink.beginImageTransform(_id!, switchTool: false);
      _moving = true;
    }
    if (_corner case final corner?) {
      ink.resizeImageFromCorner(corner, _delta);
    } else {
      ink.moveSelectedImage(first ? _delta : event.localDelta);
    }
    return true;
  }

  bool end(PointerEvent event) {
    if (_controls.contains(event.pointer)) return true;
    if (!owns(event.pointer)) return false;
    if (_moving && !_ink!.isDisposed) {
      _ink!.endImageTransform();
    } else if (!_moved) {
      _select();
    }
    _release();
    return true;
  }

  void cancel() {
    if (_moving && _ink?.isDisposed == false) _ink!.cancelImageTransform();
    _release();
  }

  void _release() {
    final blocked = blocksNavigation;
    _pointer = null;
    _ink = null;
    _id = null;
    _moving = _dragAllowed = _moved = false;
    if (blocked) onNavigationChanged();
  }

  void pageDown(InkController ink, PointerDownEvent event) {
    if (owns(event.pointer)) return;
    if (event.kind == PointerDeviceKind.stylus ||
        event.kind == PointerDeviceKind.invertedStylus) {
      cancel();
    } else if (_touches.isEmpty &&
        ink.hasSelectedImage &&
        (event.kind == PointerDeviceKind.touch ||
            (event.kind == PointerDeviceKind.mouse &&
                event.buttons == kPrimaryMouseButton))) {
      ink.selectImage(null, switchTool: false);
    }
    ink.begin(event);
  }

  void pageMove(InkController ink, PointerMoveEvent event) {
    if (!move(event)) ink.update(event);
  }

  void pageUp(InkController ink, PointerUpEvent event) {
    if (!end(event)) ink.end(event);
  }

  void pageCancel(InkController ink, PointerCancelEvent event) {
    if (_controls.contains(event.pointer)) return;
    if (owns(event.pointer)) {
      cancel();
    } else {
      ink.cancelPointer(event);
    }
  }
}

bool nudgeImageWithKey(InkController ink, KeyEvent event) {
  if ((event is! KeyDownEvent && event is! KeyRepeatEvent) ||
      HardwareKeyboard.instance.isControlPressed ||
      HardwareKeyboard.instance.isAltPressed ||
      HardwareKeyboard.instance.isMetaPressed) {
    return false;
  }
  final step = {
    LogicalKeyboardKey.arrowLeft: const Offset(-1, 0),
    LogicalKeyboardKey.arrowRight: const Offset(1, 0),
    LogicalKeyboardKey.arrowUp: const Offset(0, -1),
    LogicalKeyboardKey.arrowDown: const Offset(0, 1),
  }[event.logicalKey];
  return step != null && ink.nudgeImage(step);
}
