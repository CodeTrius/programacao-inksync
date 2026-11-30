import 'dart:convert';

import 'package:flutter/foundation.dart';

enum NotebookViewMode { singlePage, continuousVertical }

@immutable
class InkPageFolder {
  const InkPageFolder({
    required this.id,
    required this.title,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String title;
  final DateTime createdAt;
  final DateTime updatedAt;

  InkPageFolder copyWith({String? title, DateTime? updatedAt}) => InkPageFolder(
        id: id,
        title: title ?? this.title,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
      );

  Map<String, Object> toJson() => <String, Object>{
        'id': id,
        'title': title,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
      };

  factory InkPageFolder.fromJson(Map<String, Object?> json) {
    final DateTime updatedAt = DateTime.parse(json['updatedAt']! as String);
    return InkPageFolder(
      id: json['id']! as String,
      title: json['title']! as String,
      createdAt: json['createdAt'] == null
          ? updatedAt
          : DateTime.parse(json['createdAt']! as String),
      updatedAt: updatedAt,
    );
  }
}

@immutable
class InkPageSummary {
  const InkPageSummary({
    required this.id,
    required this.title,
    required this.createdAt,
    required this.updatedAt,
    this.folderId,
    this.isFavorite = false,
    this.bookmarkLabel = '',
    this.bookmarkUpdatedAt,
  });

  final String id;
  final String title;
  final DateTime createdAt;
  final DateTime updatedAt;
  final String? folderId;
  final bool isFavorite;
  final String bookmarkLabel;
  final DateTime? bookmarkUpdatedAt;

  InkPageSummary copyWith({
    String? title,
    DateTime? updatedAt,
    String? folderId,
    bool removeFromFolder = false,
    bool? isFavorite,
    String? bookmarkLabel,
    DateTime? bookmarkUpdatedAt,
  }) =>
      InkPageSummary(
        id: id,
        title: title ?? this.title,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        folderId: removeFromFolder ? null : folderId ?? this.folderId,
        isFavorite: isFavorite ?? this.isFavorite,
        bookmarkLabel: bookmarkLabel ?? this.bookmarkLabel,
        bookmarkUpdatedAt: bookmarkUpdatedAt ?? this.bookmarkUpdatedAt,
      );

  // Bookmark changes have their own clock: writing on a page must not
  // restore a removed favorite or discard a marker from another device.
  InkPageSummary mergeBookmark(InkPageSummary other) {
    final DateTime epoch = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    final int comparison = (bookmarkUpdatedAt ?? epoch)
        .compareTo(other.bookmarkUpdatedAt ?? epoch);
    final bool preferOther = comparison < 0 ||
        (comparison == 0 &&
            ((isFavorite && !other.isFavorite) ||
                (isFavorite == other.isFavorite &&
                    bookmarkLabel.compareTo(other.bookmarkLabel) < 0)));
    if (!preferOther) return this;
    return copyWith(
      isFavorite: other.isFavorite,
      bookmarkLabel: other.bookmarkLabel,
      bookmarkUpdatedAt: other.bookmarkUpdatedAt,
    );
  }

  Map<String, Object> toJson() => <String, Object>{
        'id': id,
        'title': title,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
        if (folderId != null) 'folderId': folderId!,
        'isFavorite': isFavorite,
        'bookmarkLabel': bookmarkLabel,
        if (bookmarkUpdatedAt != null)
          'bookmarkUpdatedAt': bookmarkUpdatedAt!.toUtc().toIso8601String(),
      };

  factory InkPageSummary.fromJson(Map<String, Object?> json) {
    final DateTime updatedAt = DateTime.parse(json['updatedAt']! as String);
    return InkPageSummary(
      id: json['id']! as String,
      title: json['title']! as String,
      createdAt: json['createdAt'] == null
          ? updatedAt
          : DateTime.parse(json['createdAt']! as String),
      updatedAt: updatedAt,
      folderId: json['folderId'] as String?,
      isFavorite: json['isFavorite'] == true,
      bookmarkLabel: json['bookmarkLabel'] as String? ?? '',
      bookmarkUpdatedAt:
          DateTime.tryParse(json['bookmarkUpdatedAt'] as String? ?? ''),
    );
  }
}

@immutable
class InkNotebook {
  InkNotebook({
    required this.id,
    required this.title,
    required this.colorValue,
    required this.createdAt,
    required this.updatedAt,
    required List<InkPageSummary> pages,
    List<InkPageFolder> folders = const <InkPageFolder>[],
    Set<String> deletedFolderIds = const <String>{},
    this.viewMode = NotebookViewMode.singlePage,
    List<String>? pageOrder,
    DateTime? pageOrderUpdatedAt,
  })  : pageOrder = List<String>.unmodifiable(
          _normalizedPageOrder(pages, pageOrder),
        ),
        pageOrderUpdatedAt = pageOrderUpdatedAt ?? createdAt,
        pages = List<InkPageSummary>.unmodifiable(
          _orderedPages(pages, pageOrder).map((page) =>
              deletedFolderIds.contains(page.folderId)
                  ? page.copyWith(removeFromFolder: true)
                  : page),
        ),
        folders = List<InkPageFolder>.unmodifiable(
            folders.where((folder) => !deletedFolderIds.contains(folder.id))),
        deletedFolderIds = Set<String>.unmodifiable(deletedFolderIds);

  final String id;
  final String title;
  final int colorValue;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<InkPageSummary> pages;
  final List<InkPageFolder> folders;
  final Set<String> deletedFolderIds;
  final NotebookViewMode viewMode;
  final List<String> pageOrder;
  final DateTime pageOrderUpdatedAt;

  InkNotebook copyWith({
    String? title,
    int? colorValue,
    DateTime? updatedAt,
    List<InkPageSummary>? pages,
    List<InkPageFolder>? folders,
    Set<String>? deletedFolderIds,
    NotebookViewMode? viewMode,
    List<String>? pageOrder,
    DateTime? pageOrderUpdatedAt,
  }) =>
      InkNotebook(
        id: id,
        title: title ?? this.title,
        colorValue: colorValue ?? this.colorValue,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        pages: pages ?? this.pages,
        folders: folders ?? this.folders,
        deletedFolderIds: deletedFolderIds ?? this.deletedFolderIds,
        viewMode: viewMode ?? this.viewMode,
        pageOrder: pageOrder ??
            (pages == null
                ? this.pageOrder
                : pages.map((InkPageSummary page) => page.id).toList()),
        pageOrderUpdatedAt: pageOrderUpdatedAt ?? this.pageOrderUpdatedAt,
      );

  Map<String, Object> toJson() => <String, Object>{
        'id': id,
        'title': title,
        'color': colorValue,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
        'viewMode': viewMode.name,
        'pageOrderUpdatedAt': pageOrderUpdatedAt.toIso8601String(),
        'pageOrder': pageOrder,
        'folders':
            folders.map((InkPageFolder folder) => folder.toJson()).toList(),
        if (deletedFolderIds.isNotEmpty)
          'deletedFolderIds': deletedFolderIds.toList()..sort(),
        'pages': pages.map((InkPageSummary page) => page.toJson()).toList(),
      };

  factory InkNotebook.fromJson(Map<String, Object?> json) {
    final DateTime createdAt = DateTime.parse(json['createdAt']! as String);
    final List<InkPageSummary> pages = (json['pages']! as List<Object?>)
        .cast<Map<String, Object?>>()
        .map(InkPageSummary.fromJson)
        .toList();
    return InkNotebook(
      id: json['id']! as String,
      title: json['title']! as String,
      colorValue: (json['color'] as num).toInt(),
      createdAt: createdAt,
      updatedAt: DateTime.parse(json['updatedAt']! as String),
      viewMode: NotebookViewMode.values.firstWhere(
        (NotebookViewMode mode) => mode.name == json['viewMode'],
        orElse: () => NotebookViewMode.singlePage,
      ),
      folders: (json['folders'] as List<Object?>? ?? const <Object?>[])
          .cast<Map<String, Object?>>()
          .map(InkPageFolder.fromJson)
          .toList(),
      deletedFolderIds: (json['deletedFolderIds'] as List? ?? const [])
          .whereType<String>()
          .toSet(),
      pages: pages,
      pageOrder:
          (json['pageOrder'] as List<Object?>?)?.whereType<String>().toList(),
      pageOrderUpdatedAt: DateTime.tryParse(
            json['pageOrderUpdatedAt'] as String? ?? '',
          ) ??
          createdAt,
    );
  }
}

List<String> _normalizedPageOrder(
  List<InkPageSummary> pages,
  List<String>? requestedOrder,
) {
  final Set<String> available =
      pages.map((InkPageSummary page) => page.id).toSet();
  final Set<String> added = <String>{};
  return <String>[
    for (final String id in requestedOrder ?? const <String>[])
      if (available.contains(id) && added.add(id)) id,
    for (final InkPageSummary page in pages)
      if (added.add(page.id)) page.id,
  ];
}

List<InkPageSummary> _orderedPages(
  List<InkPageSummary> pages,
  List<String>? requestedOrder,
) {
  final Map<String, InkPageSummary> byId = <String, InkPageSummary>{
    for (final InkPageSummary page in pages) page.id: page,
  };
  return _normalizedPageOrder(pages, requestedOrder)
      .map((String id) => byId[id]!)
      .toList();
}

@immutable
class InkLibrary {
  InkLibrary({
    required List<InkNotebook> notebooks,
    required this.updatedAt,
  }) : notebooks = List<InkNotebook>.unmodifiable(notebooks);

  final List<InkNotebook> notebooks;
  final DateTime updatedAt;

  Map<String, Object> toJson() => <String, Object>{
        'schemaVersion': 4,
        'updatedAt': updatedAt.toIso8601String(),
        'notebooks':
            notebooks.map((InkNotebook notebook) => notebook.toJson()).toList(),
      };

  String encode() => jsonEncode(toJson());

  factory InkLibrary.decode(String source) {
    final Map<String, Object?> json =
        jsonDecode(source) as Map<String, Object?>;
    return InkLibrary(
      updatedAt: DateTime.parse(json['updatedAt']! as String),
      notebooks: (json['notebooks']! as List<Object?>)
          .cast<Map<String, Object?>>()
          .map(InkNotebook.fromJson)
          .toList(),
    );
  }
}
