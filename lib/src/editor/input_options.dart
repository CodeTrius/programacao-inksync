import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../storage/notebook_storage.dart';
import '../model/pen_response.dart';
export '../model/pen_response.dart';

class InputOptions extends ChangeNotifier {
  InputOptions._(this.storage);
  static final _cache = Expando<InputOptions>();
  static InputOptions of(NotebookStorage storage) =>
      _cache[storage] ??= InputOptions._(storage)..load();
  final NotebookStorage storage;
  PenResponse pen = const PenResponse();
  bool calibrated = false, guides = true, snap = false;
  Future<void>? _loading;
  Future<void> _updates = Future<void>.value();
  Future<void> load() => _loading ??= _load();
  Future<void> _load() async {
    try {
      final data = await storage.loadDeviceState('input-options');
      pen = PenResponse.fromJson(data['pen'] as Map? ?? {});
      calibrated = data['calibrated'] == true;
      guides = data['guides'] != false;
      snap = data['snap'] == true;
      notifyListeners();
    } catch (_) {
      /* Keep usable defaults; a later explicit save can repair them. */
    }
  }

  Future<void> update({PenResponse? pen, bool? guides, bool? snap}) {
    final operation =
        _updates.then((_) => _update(pen: pen, guides: guides, snap: snap));
    _updates =
        operation.then<void>((_) {}, onError: (Object _, StackTrace stack) {});
    return operation;
  }

  Future<void> _update({PenResponse? pen, bool? guides, bool? snap}) async {
    await load();
    final nextPen = pen ?? this.pen;
    final nextGuides = guides ?? this.guides;
    final nextSnap = snap ?? this.snap;
    await storage.saveDeviceState('input-options', {
      'pen': nextPen.toJson(),
      'calibrated': calibrated || pen != null,
      'guides': nextGuides,
      'snap': nextSnap,
    });
    this.pen = nextPen;
    calibrated = calibrated || pen != null;
    this.guides = nextGuides;
    this.snap = nextSnap;
    notifyListeners();
  }
}

class AlignmentGuide {
  const AlignmentGuide(this.vertical, this.position,
      {this.equalSpacing = false});
  final bool vertical, equalSpacing;
  final double position;
}

typedef AlignedObject = ({Rect rect, List<AlignmentGuide> guides});

AlignedObject alignObject(Rect moving, Size page, Iterable<Rect> objects,
    {bool snap = false, bool verticalSnap = true, double tolerance = 10}) {
  final others =
      objects.where((r) => r.isFinite && !r.isEmpty).take(80).toList();
  final guides = <AlignmentGuide>[];
  double correction(bool x) {
    final starts = [
      x ? moving.left : moving.top,
      x ? moving.center.dx : moving.center.dy,
      x ? moving.right : moving.bottom
    ];
    final targets = <(double, bool)>[
      (24, false),
      ((x ? page.width : page.height) / 2, false),
      ((x ? page.width : page.height) - 24, false),
      for (final r in others) ...[
        (x ? r.left : r.top, false),
        (x ? r.center.dx : r.center.dy, false),
        (x ? r.right : r.bottom, false),
      ],
    ];
    double delta = tolerance + 1;
    AlignmentGuide? match;
    for (final target in targets) {
      for (final start in starts) {
        final d = target.$1 - start;
        if (d.abs() < delta.abs() && d.abs() <= tolerance) {
          delta = d;
          match = AlignmentGuide(x, target.$1);
        }
      }
    }
    // Equal gaps between two neighbours on the same row/column.
    final peers = others
        .where((r) => x
            ? r.top < moving.bottom && r.bottom > moving.top
            : r.left < moving.right && r.right > moving.left)
        .toList()
      ..sort((a, b) => (x ? a.left : a.top).compareTo(x ? b.left : b.top));
    for (var i = 1; i < peers.length; i++) {
      final before = x ? peers[i - 1].right : peers[i - 1].bottom;
      final after = x ? peers[i].left : peers[i].top;
      final extent = x ? moving.width : moving.height;
      if (after - before < extent) continue;
      final middle = (before + after) / 2;
      final d = middle - (x ? moving.center.dx : moving.center.dy);
      if (d.abs() < delta.abs() && d.abs() <= tolerance) {
        delta = d;
        match = AlignmentGuide(x, middle, equalSpacing: true);
      }
    }
    if (match == null) return 0;
    guides.add(match);
    return snap && (x || verticalSnap) ? delta : 0;
  }

  final shifted = moving.shift(Offset(correction(true), correction(false)));
  final clamped = Rect.fromLTWH(
      shifted.left.clamp(0, math.max(0, page.width - moving.width)),
      shifted.top.clamp(0, math.max(0, page.height - moving.height)),
      moving.width,
      moving.height);
  return (rect: clamped, guides: guides);
}

class AlignmentGuidePainter extends CustomPainter {
  AlignmentGuidePainter(this.guides);
  final List<AlignmentGuide> guides;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFF008A98)
      ..strokeWidth = 2;
    for (final guide in guides) {
      canvas.drawLine(
          guide.vertical
              ? Offset(guide.position, 0)
              : Offset(0, guide.position),
          guide.vertical
              ? Offset(guide.position, size.height)
              : Offset(size.width, guide.position),
          paint);
      if (guide.equalSpacing) {
        final label = TextPainter(
            text: const TextSpan(
                text: 'Espaços iguais',
                style: TextStyle(color: Color(0xFF006B77), fontSize: 22)),
            textDirection: TextDirection.ltr)
          ..layout();
        label.paint(
            canvas,
            guide.vertical
                ? Offset(guide.position + 4, 24)
                : Offset(24, guide.position + 4));
        label.dispose();
      }
    }
  }

  @override
  bool shouldRepaint(covariant AlignmentGuidePainter oldDelegate) => true;
}
