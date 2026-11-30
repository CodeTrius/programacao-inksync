import 'dart:ui';
import '../model/workspace_record.dart';

List<Rect> highlightRects(WorkspaceRecord record, Size size) {
  final result = <Rect>[];
  for (final raw in (record.data['rects'] as List? ?? const [])) {
    if (raw is! List ||
        raw.length != 4 ||
        raw.any((v) => v is! num || !v.isFinite)) {
      continue;
    }
    final r = Rect.fromLTWH(
            (raw[0] as num).toDouble(),
            (raw[1] as num).toDouble(),
            (raw[2] as num).toDouble(),
            (raw[3] as num).toDouble())
        .intersect(const Rect.fromLTWH(0, 0, 1, 1));
    if (!r.isEmpty) {
      result.add(Rect.fromLTWH(r.left * size.width, r.top * size.height,
          r.width * size.width, r.height * size.height));
    }
  }
  return result;
}

Iterable<WorkspaceRecord> pdfHighlights(
        Iterable<WorkspaceRecord> records, String assetId, int pageNumber) =>
    records.where((r) =>
        !r.deleted &&
        r.kind == 'pdf-highlight' &&
        r.data['assetId'] == assetId &&
        r.data['pageNumber'] == pageNumber);
