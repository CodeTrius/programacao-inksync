import 'dart:math' as math;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'ink_controller.dart';
import 'direct_image_gesture.dart';

class SelectionActionsOverlay extends StatefulWidget {
  const SelectionActionsOverlay(
      {required this.ink, this.directGesture, super.key});
  final InkController ink;
  final DirectImageGesture? directGesture;
  @override
  State<SelectionActionsOverlay> createState() =>
      _SelectionActionsOverlayState();
}

class _SelectionActionsOverlayState extends State<SelectionActionsOverlay> {
  Offset? anchor;
  Offset delta = Offset.zero;
  bool imageDrag = false;
  void start() {
    final ink = widget.ink;
    imageDrag = ink.selectedImage != null;
    delta = Offset.zero;
    if (imageDrag) {
      ink.beginImageTransform(ink.selectedImage!.id, switchTool: false);
    } else {
      anchor = ink.selectionBounds?.center;
      if (anchor != null) {
        ink.begin(
            PointerDownEvent(kind: PointerDeviceKind.mouse, position: anchor!));
      }
    }
  }

  void move(DragUpdateDetails details) {
    if (imageDrag) {
      widget.ink.moveSelectedImage(details.delta);
    } else if (anchor != null) {
      delta += details.delta;
      widget.ink.update(PointerMoveEvent(
          kind: PointerDeviceKind.mouse, position: anchor! + delta));
    }
  }

  void finish({bool cancel = false}) {
    if (imageDrag) {
      if (cancel) {
        widget.ink.cancelImageTransform();
      } else {
        widget.ink.endImageTransform();
      }
    } else if (anchor != null) {
      if (cancel) {
        widget.ink.cancel();
      } else {
        widget.ink.end(PointerUpEvent(
            kind: PointerDeviceKind.mouse, position: anchor! + delta));
      }
    }
    anchor = null;
    imageDrag = false;
  }

  @override
  Widget build(BuildContext context) {
    final ink = widget.ink;
    final image = ink.selectedImage;
    final bounds = image?.bounds ?? ink.selectionBounds;
    if (bounds == null || ink.isDrawing && anchor == null && !imageDrag) {
      return const SizedBox.shrink();
    }
    final top = bounds.top >= 54 ? bounds.top - 52 : bounds.bottom + 8;
    return Positioned(
        left: bounds.left.clamp(0, math.max(0, ink.canvasSize.width - 192)),
        top: top.clamp(0, math.max(0, ink.canvasSize.height - 48)),
        width: 192,
        height: 48,
        child: Listener(
            onPointerDown: widget.directGesture?.controlDown,
            child: Material(
                elevation: 4,
                color: Theme.of(context).colorScheme.surfaceContainerHigh,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14)),
                child: Row(children: [
                  Tooltip(
                      message: 'Arraste para mover a seleção',
                      child: MouseRegion(
                          cursor: SystemMouseCursors.move,
                          child: GestureDetector(
                              key: const ValueKey('selection-move-handle'),
                              behavior: HitTestBehavior.opaque,
                              onPanStart: (_) => start(),
                              onPanUpdate: move,
                              onPanEnd: (_) => finish(),
                              onPanCancel: () => finish(cancel: true),
                              child: const SizedBox(
                                  width: 48,
                                  height: 48,
                                  child: Icon(Icons.open_with))))),
                  IconButton(
                      tooltip: 'Duplicar objeto selecionado',
                      icon: const Icon(Icons.copy_outlined),
                      onPressed: image != null
                          ? ink.duplicateSelectedImage
                          : ink.duplicateSelection),
                  IconButton(
                      tooltip: 'Excluir objeto selecionado',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: image != null
                          ? ink.deleteSelectedImage
                          : ink.deleteSelection),
                  IconButton(
                      tooltip: 'Concluir seleção',
                      icon: const Icon(Icons.check),
                      onPressed: () {
                        if (image != null) {
                          ink.selectImage(null, switchTool: false);
                        } else {
                          ink.selectTool(EditorTool.pen);
                        }
                      }),
                ]))));
  }
}
