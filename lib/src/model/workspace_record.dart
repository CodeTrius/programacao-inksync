import 'dart:convert';
import 'dart:math';

/// Independent, timestamped records: ink saves cannot overwrite study tools.
class WorkspaceRecord {
  WorkspaceRecord(
      {required this.id,
      required this.kind,
      required this.title,
      required this.updatedAt,
      this.notebookId,
      this.pageId,
      Map<String, Object?> data = const {},
      this.deleted = false})
      : data = _freeze(data) as Map<String, Object?>;
  final String id, kind, title;
  final String? notebookId, pageId;
  final DateTime updatedAt;
  final Map<String, Object?> data;
  final bool deleted;

  static Object? _freeze(Object? value) {
    if (value is Map) {
      final keys = value.keys.cast<String>().toList()..sort();
      return Map<String, Object?>.unmodifiable(
          {for (final key in keys) key: _freeze(value[key])});
    }
    if (value is List) return List<Object?>.unmodifiable(value.map(_freeze));
    return value;
  }

  static String newId(String prefix) {
    final Random random = Random.secure();
    return '$prefix-${List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';
  }

  WorkspaceRecord copyWith(
          {String? title,
          Map<String, Object?>? data,
          DateTime? updatedAt,
          bool? deleted}) =>
      WorkspaceRecord(
          id: id,
          kind: kind,
          title: title ?? this.title,
          notebookId: notebookId,
          pageId: pageId,
          data: data ?? this.data,
          updatedAt: updatedAt ?? this.updatedAt,
          deleted: deleted ?? this.deleted);

  Map<String, Object?> toJson() => {
        'id': id,
        'kind': kind,
        'title': title,
        'notebookId': notebookId,
        'pageId': pageId,
        'updatedAt': updatedAt.toUtc().toIso8601String(),
        'deleted': deleted,
        'data': data
      };
  factory WorkspaceRecord.fromJson(Map<String, Object?> json) =>
      WorkspaceRecord(
          id: json['id'] as String,
          kind: json['kind'] as String,
          title: json['title'] as String? ?? '',
          notebookId: json['notebookId'] as String?,
          pageId: json['pageId'] as String?,
          updatedAt: DateTime.parse(json['updatedAt'] as String),
          deleted: json['deleted'] == true,
          data: Map<String, Object?>.from(json['data'] as Map? ?? const {}));

  static List<WorkspaceRecord> decodeList(Object? value) {
    if (value == null) return [];
    if (value is! List) throw const FormatException('Recursos inválidos.');
    return value
        .map((item) =>
            WorkspaceRecord.fromJson(Map<String, Object?>.from(item as Map)))
        .toList();
  }

  static List<WorkspaceRecord> merge(
      Iterable<WorkspaceRecord> a, Iterable<WorkspaceRecord> b) {
    final Map<String, WorkspaceRecord> records = {};
    for (final WorkspaceRecord item in [...a, ...b]) {
      final WorkspaceRecord? old = records[item.id];
      final int clock =
          old == null ? 1 : item.updatedAt.compareTo(old.updatedAt);
      if (old == null ||
          clock > 0 ||
          (clock == 0 &&
              ((item.deleted && !old.deleted) ||
                  (item.deleted == old.deleted &&
                      jsonEncode(item.toJson())
                              .compareTo(jsonEncode(old.toJson())) >
                          0)))) {
        records[item.id] = item;
      }
    }
    return records.values.toList()..sort((a, b) => a.id.compareTo(b.id));
  }
}
