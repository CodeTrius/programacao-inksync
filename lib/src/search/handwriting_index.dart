import 'dart:convert';
import 'package:crypto/crypto.dart';
import '../model/ink_document.dart';
import '../model/workspace_record.dart';

List<InkStroke> searchableStrokes(List<InkStroke> strokes) => strokes
    .where((s) =>
        s.points.isNotEmpty &&
        s.style != InkStrokeStyle.highlighter &&
        s.style != InkStrokeStyle.laser)
    .toList();

String handwritingFingerprint(List<InkStroke> strokes) => sha256
    .convert(utf8.encode(
        jsonEncode(searchableStrokes(strokes).map((s) => s.toJson()).toList())))
    .toString();

String indexedHandwriting(
    InkDocument? document, List<WorkspaceRecord> records) {
  if (document == null) return '';
  final record = records
      .where((r) =>
          !r.deleted &&
          r.kind == 'handwriting-index' &&
          r.pageId == document.id)
      .firstOrNull;
  if (record == null ||
      record.data['fingerprint'] != handwritingFingerprint(document.strokes)) {
    return '';
  }
  return record.data['text'] as String? ?? '';
}
