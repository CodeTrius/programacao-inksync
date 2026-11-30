import 'package:flutter/widgets.dart';

/// Applies a zoom anchor during layout, before the resized page is painted.
class ZoomScrollController extends ScrollController {
  ZoomScrollController({super.initialScrollOffset});

  double? _pendingOffset;
  bool get hasPendingZoom => _pendingOffset != null;
  double get anchorOffset => _pendingOffset ?? offset;

  void queueZoomOffset(double offset) {
    _pendingOffset = offset;
    if (hasClients) (position as ScrollPositionWithSingleContext).goIdle();
  }

  @override
  ScrollPosition createScrollPosition(ScrollPhysics physics,
          ScrollContext context, ScrollPosition? oldPosition) =>
      _ZoomScrollPosition(
        owner: this,
        physics: physics,
        context: context,
        initialPixels: initialScrollOffset,
        keepScrollOffset: keepScrollOffset,
        oldPosition: oldPosition,
      );
}

class _ZoomScrollPosition extends ScrollPositionWithSingleContext {
  _ZoomScrollPosition({
    required this.owner,
    required super.physics,
    required super.context,
    required super.initialPixels,
    required super.keepScrollOffset,
    super.oldPosition,
  });

  final ZoomScrollController owner;

  @override
  bool applyContentDimensions(double minScrollExtent, double maxScrollExtent) {
    final target = owner._pendingOffset;
    if (target == null) {
      return super.applyContentDimensions(minScrollExtent, maxScrollExtent);
    }
    owner._pendingOffset = null;
    final next = target.clamp(minScrollExtent, maxScrollExtent).toDouble();
    final changed = next != pixels;
    if (changed) correctPixels(next);
    final accepted =
        super.applyContentDimensions(minScrollExtent, maxScrollExtent);
    return accepted && !changed;
  }
}
