import 'dart:io';

import 'package:flutter/material.dart';

import '../model/ink_document.dart';
import '../storage/notebook_storage.dart';
import 'ink_controller.dart';
import 'direct_image_gesture.dart';
import 'selection_actions_overlay.dart';

class InkImageLayer extends StatefulWidget {
  const InkImageLayer({
    required this.storage,
    required this.controller,
    this.directGesture,
    this.enabled = true,
    super.key,
  });

  final NotebookStorage storage;
  final InkController controller;
  final DirectImageGesture? directGesture;
  final bool enabled;

  @override
  State<InkImageLayer> createState() => _InkImageLayerState();
}

class _InkImageLayerState extends State<InkImageLayer> {
  int _assetRevision = 0;

  @override
  void initState() {
    super.initState();
    widget.storage.assetChanges.addListener(_handleAssetChange);
  }

  @override
  void didUpdateWidget(InkImageLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.storage == widget.storage) return;
    oldWidget.storage.assetChanges.removeListener(_handleAssetChange);
    widget.storage.assetChanges.addListener(_handleAssetChange);
  }

  void _handleAssetChange() {
    if (mounted) setState(() => _assetRevision++);
  }

  @override
  void dispose() {
    widget.storage.assetChanges.removeListener(_handleAssetChange);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final InkController controller = widget.controller;
    final bool interactive = controller.tool == EditorTool.image;
    return Stack(
      clipBehavior: Clip.none,
      children: controller.visibleImageBlocks
          .map<Widget>(
            (InkImageBlock block) => Positioned(
              key: ValueKey<String>(block.id),
              left: block.dx,
              top: block.dy,
              width: block.width,
              height: block.height,
              child: Transform.rotate(
                angle: block.rotation,
                child: IgnorePointer(
                  ignoring: !widget.enabled ||
                      (widget.directGesture == null && !interactive) ||
                      !controller.layerEditable(block.layerId),
                  child: widget.directGesture != null
                      ? _DirectImageView(
                          storage: widget.storage,
                          block: block,
                          controller: controller,
                          gesture: widget.directGesture!,
                          revision: _assetRevision,
                        )
                      : _ImageBlockView(
                          key: ValueKey<String>(
                            '${block.id}-${block.assetId}-$_assetRevision',
                          ),
                          storage: widget.storage,
                          block: block,
                          selected: controller.selectedImageId == block.id ||
                              controller.selectedImageBlockIds
                                  .contains(block.id),
                          onSelect: () => controller.selectImage(block.id),
                          onMoveStart: () =>
                              controller.beginImageTransform(block.id),
                          onMoveUpdate: controller.moveSelectedImage,
                          onMoveEnd: controller.endImageTransform,
                          onMoveCancel: controller.cancelImageTransform,
                          onResizeStart: () =>
                              controller.beginImageTransform(block.id),
                          onResizeUpdate: controller.resizeSelectedImage,
                          onResizeEnd: controller.endImageTransform,
                          onResizeCancel: controller.cancelImageTransform,
                        ),
                ),
              ),
            ),
          )
          .toList()
        ..addAll([
          if (widget.enabled &&
              (controller.hasSelectedImage || controller.hasSelection))
            SelectionActionsOverlay(
                ink: controller, directGesture: widget.directGesture)
        ]),
    );
  }
}

class _DirectImageView extends StatelessWidget {
  const _DirectImageView(
      {required this.storage,
      required this.block,
      required this.controller,
      required this.gesture,
      required this.revision});
  final NotebookStorage storage;
  final InkImageBlock block;
  final InkController controller;
  final DirectImageGesture gesture;
  final int revision;

  @override
  Widget build(BuildContext context) {
    final selected = controller.selectedImageId == block.id;
    final outlined =
        selected || controller.selectedImageBlockIds.contains(block.id);
    final color = Theme.of(context).colorScheme.primary;
    return Semantics(
      label: 'Imagem ${block.sourceName}',
      selected: selected,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (event) {
          final p = event.localPosition;
          final radius = (block.bounds.shortestSide / 3).clamp(0, 22);
          Alignment? corner;
          if (selected) {
            final left = p.dx < radius, right = p.dx > block.width - radius;
            final top = p.dy < radius, bottom = p.dy > block.height - radius;
            if ((left || right) && (top || bottom)) {
              corner = Alignment(left ? -1 : 1, top ? -1 : 1);
            }
          }
          gesture.hit(controller, block, event, corner);
        },
        child: Stack(fit: StackFit.expand, children: [
          _StoredImage(
              key: ValueKey('${block.assetId}:$revision'),
              storage: storage,
              assetId: block.assetId),
          if (outlined)
            DecoratedBox(
                decoration:
                    BoxDecoration(border: Border.all(color: color, width: 2))),
          if (selected)
            for (final corner in [
              Alignment.topLeft,
              Alignment.topRight,
              Alignment.bottomLeft,
              Alignment.bottomRight
            ])
              Align(
                  alignment: corner,
                  child: Container(
                      width: 14,
                      height: 14,
                      decoration: BoxDecoration(
                          color: color,
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 2)))),
        ]),
      ),
    );
  }
}

class _ImageBlockView extends StatelessWidget {
  const _ImageBlockView({
    required this.storage,
    required this.block,
    required this.selected,
    required this.onSelect,
    required this.onMoveStart,
    required this.onMoveUpdate,
    required this.onMoveEnd,
    required this.onMoveCancel,
    required this.onResizeStart,
    required this.onResizeUpdate,
    required this.onResizeEnd,
    required this.onResizeCancel,
    super.key,
  });

  final NotebookStorage storage;
  final InkImageBlock block;
  final bool selected;
  final VoidCallback onSelect;
  final VoidCallback onMoveStart;
  final ValueChanged<Offset> onMoveUpdate;
  final VoidCallback onMoveEnd;
  final VoidCallback onMoveCancel;
  final VoidCallback onResizeStart;
  final ValueChanged<Offset> onResizeUpdate;
  final VoidCallback onResizeEnd;
  final VoidCallback onResizeCancel;

  @override
  Widget build(BuildContext context) {
    final Color primary = Theme.of(context).colorScheme.primary;
    return Semantics(
      label: 'Imagem ${block.sourceName}',
      child: Stack(
        fit: StackFit.expand,
        clipBehavior: Clip.none,
        children: <Widget>[
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onSelect,
            onPanStart: (_) {
              onSelect();
              onMoveStart();
            },
            onPanUpdate: (DragUpdateDetails details) =>
                onMoveUpdate(details.delta),
            onPanEnd: (_) => onMoveEnd(),
            onPanCancel: onMoveCancel,
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border.all(
                  color: selected ? primary : Colors.transparent,
                  width: selected ? 4 : 0,
                ),
              ),
              child: _StoredImage(
                storage: storage,
                assetId: block.assetId,
              ),
            ),
          ),
          if (selected)
            Positioned(
              right: 0,
              bottom: 0,
              width: 42,
              height: 42,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanStart: (_) => onResizeStart(),
                onPanUpdate: (DragUpdateDetails details) =>
                    onResizeUpdate(details.delta),
                onPanEnd: (_) => onResizeEnd(),
                onPanCancel: onResizeCancel,
                child: Align(
                  alignment: Alignment.bottomRight,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: primary,
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 3),
                    ),
                    child: const SizedBox(width: 26, height: 26),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Rebuilding the editor during typing must not restart image disk lookups.
class _StoredImage extends StatefulWidget {
  const _StoredImage({required this.storage, required this.assetId, super.key});

  final NotebookStorage storage;
  final String assetId;

  @override
  State<_StoredImage> createState() => _StoredImageState();
}

class _StoredImageState extends State<_StoredImage> {
  late Future<File?> _file;

  @override
  void initState() {
    super.initState();
    _file = widget.storage.findImageAsset(widget.assetId);
  }

  @override
  void didUpdateWidget(covariant _StoredImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.storage != widget.storage ||
        oldWidget.assetId != widget.assetId) {
      _file = widget.storage.findImageAsset(widget.assetId);
    }
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: FutureBuilder<File?>(
          future: _file,
          builder: (BuildContext context, AsyncSnapshot<File?> snapshot) {
            final File? file = snapshot.data;
            if (file == null) {
              return ColoredBox(
                color: Theme.of(context).colorScheme.surfaceContainerHigh,
                child: Center(
                  child: snapshot.connectionState == ConnectionState.done
                      ? const Icon(Icons.broken_image_outlined, size: 48)
                      : const CircularProgressIndicator(),
                ),
              );
            }
            return Image.file(
              file,
              fit: BoxFit.fill,
              gaplessPlayback: true,
              errorBuilder: (_, __, ___) => const ColoredBox(
                color: Color(0xFFE8EAED),
                child:
                    Center(child: Icon(Icons.broken_image_outlined, size: 48)),
              ),
            );
          },
        ),
      );
}
