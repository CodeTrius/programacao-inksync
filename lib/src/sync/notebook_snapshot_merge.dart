import 'dart:convert';

import '../model/ink_document.dart';
import '../model/notebook_library.dart';
import '../model/workspace_record.dart';

class NotebookSnapshot {
  NotebookSnapshot({
    required this.library,
    required Map<String, InkDocument> pages,
    List<WorkspaceRecord> resources = const <WorkspaceRecord>[],
    Set<String> deletedNotebookIds = const <String>{},
    Set<String> deletedPageIds = const <String>{},
    Set<String> deletedStrokeIds = const <String>{},
    Set<String> deletedImageIds = const <String>{},
    Map<String, DateTime> deletedPageTimes = const <String, DateTime>{},
    DateTime? exportedAt,
  })  : resources = List<WorkspaceRecord>.unmodifiable(
            WorkspaceRecord.merge(resources, const [])),
        pages = Map<String, InkDocument>.unmodifiable(pages),
        deletedNotebookIds = Set<String>.unmodifiable(deletedNotebookIds),
        deletedPageIds = Set<String>.unmodifiable(deletedPageIds),
        deletedStrokeIds = Set<String>.unmodifiable(deletedStrokeIds),
        deletedImageIds = Set<String>.unmodifiable(deletedImageIds),
        deletedPageTimes = Map<String, DateTime>.unmodifiable(
          deletedPageTimes.map(
            (String id, DateTime value) => MapEntry(id, value.toUtc()),
          ),
        ),
        exportedAt = (exportedAt ?? DateTime.now()).toUtc();

  final InkLibrary library;
  final List<WorkspaceRecord> resources;
  final Map<String, InkDocument> pages;
  final Set<String> deletedNotebookIds;
  final Set<String> deletedPageIds;
  final Set<String> deletedStrokeIds;
  final Set<String> deletedImageIds;
  final Map<String, DateTime> deletedPageTimes;
  final DateTime exportedAt;

  factory NotebookSnapshot.decode(String source) {
    final Map<String, Object?> json =
        Map<String, Object?>.from(jsonDecode(source) as Map);
    if (json['snapshotVersion'] != 1) {
      throw const FormatException('Versão de sincronização incompatível');
    }
    final Object? libraryJson = json['library'];
    final Object? pagesJson = json['pages'];
    if (libraryJson is! Map || pagesJson is! List) {
      throw const FormatException('Instantâneo inválido');
    }

    final InkLibrary library = InkLibrary.decode(
      jsonEncode(Map<String, Object?>.from(libraryJson)),
    );
    final Map<String, InkDocument> pages = <String, InkDocument>{};
    for (final Object? value in pagesJson) {
      if (value is! Map) {
        throw const FormatException('Página inválida no instantâneo');
      }
      final InkDocument document = InkDocument.decode(
        jsonEncode(Map<String, Object?>.from(value)),
      );
      if (pages.containsKey(document.id)) {
        throw FormatException('Página duplicada no instantâneo: ${document.id}');
      }
      pages[document.id] = document;
    }
    for (final InkNotebook notebook in library.notebooks) {
      for (final InkPageSummary page in notebook.pages) {
        if (!pages.containsKey(page.id)) {
          throw FormatException('Página ausente no instantâneo: ${page.id}');
        }
      }
    }

    final Object? deletedJson = json['deleted'];
    final Map<String, Object?> deleted = deletedJson is Map
        ? Map<String, Object?>.from(deletedJson)
        : const <String, Object?>{};
    final Object? deletedAtJson = json['deletedAt'];
    final Map<String, Object?> deletedAt = deletedAtJson is Map
        ? Map<String, Object?>.from(deletedAtJson)
        : const <String, Object?>{};
    final Map<String, DateTime> deletedPageTimes = _dateMap(deletedAt['pages']);
    return NotebookSnapshot(
      library: library,
      pages: pages,
      resources: WorkspaceRecord.decodeList(json['resources']),
      deletedNotebookIds: _stringSet(deleted['notebooks']),
      deletedPageIds: <String>{
        ..._stringSet(deleted['pages']),
        ...deletedPageTimes.keys,
      },
      deletedStrokeIds: _stringSet(deleted['strokes']),
      deletedImageIds: _stringSet(deleted['images']),
      deletedPageTimes: deletedPageTimes,
      exportedAt: DateTime.tryParse(json['exportedAt'] as String? ?? ''),
    );
  }

  String encode() {
    final List<Map<String, Object>> documents = <Map<String, Object>>[];
    final Set<String> added = <String>{};
    for (final InkNotebook notebook in library.notebooks) {
      for (final InkPageSummary page in notebook.pages) {
        if (!added.add(page.id)) continue;
        final InkDocument? document = pages[page.id];
        if (document == null) {
          throw FormatException('Página ausente no instantâneo: ${page.id}');
        }
        documents.add(document.toJson());
      }
    }
    return jsonEncode(<String, Object>{
      'snapshotVersion': 1,
      'exportedAt': exportedAt.toIso8601String(),
      'library': library.toJson(),
      'pages': documents,
      'resources': resources.map((r) => r.toJson()).toList(),
      'deleted': <String, Object>{
        'notebooks': deletedNotebookIds.toList()..sort(),
        'pages': deletedPageIds.toList()..sort(),
        'strokes': deletedStrokeIds.toList()..sort(),
        'images': deletedImageIds.toList()..sort(),
      },
      'deletedAt': <String, Object>{
        'pages': _encodedDates(deletedPageTimes),
      },
    });
  }

  bool hasSameContent(NotebookSnapshot other) =>
      _contentEncoding() == other._contentEncoding();

  bool hasSameActiveContent(NotebookSnapshot other) =>
      _activeContentEncoding() == other._activeContentEncoding();

  String _contentEncoding() {
    final List<Map<String, Object>> documents = pages.values
        .map((InkDocument document) => document.toJson())
        .toList()
      ..sort((Map<String, Object> first, Map<String, Object> second) =>
          (first['id']! as String).compareTo(second['id']! as String));
    return jsonEncode(<String, Object>{
      'library': library.toJson(),
      'pages': documents,
      'resources': resources.map((r) => r.toJson()).toList(),
      'deleted': <String, Object>{
        'notebooks': deletedNotebookIds.toList()..sort(),
        'pages': deletedPageIds.toList()..sort(),
        'strokes': deletedStrokeIds.toList()..sort(),
        'images': deletedImageIds.toList()..sort(),
      },
      'deletedAt': <String, Object>{
        'pages': _encodedDates(deletedPageTimes),
      },
    });
  }

  String _activeContentEncoding() {
    final List<Map<String, Object>> documents = pages.values
        .map((InkDocument document) => document.toJson())
        .toList()
      ..sort((Map<String, Object> first, Map<String, Object> second) =>
          (first['id']! as String).compareTo(second['id']! as String));
    return jsonEncode(<String, Object>{
      'library': library.toJson(),
      'pages': documents,
      'resources': resources.map((r) => r.toJson()).toList(),
    });
  }

  NotebookSnapshot recordLocalDeletions(NotebookSnapshot base) {
    final Set<String> notebooks = <String>{
      ...base.deletedNotebookIds,
      ...deletedNotebookIds,
    };
    final Set<String> pagesDeleted = <String>{
      ...base.deletedPageIds,
      ...deletedPageIds,
    };
    final Map<String, DateTime> pageDeletionTimes = <String, DateTime>{
      ...base.deletedPageTimes,
      ...deletedPageTimes,
    };
    final Set<String> strokes = <String>{
      ...base.deletedStrokeIds,
      ...deletedStrokeIds,
    };
    final Set<String> images = <String>{
      ...base.deletedImageIds,
      ...deletedImageIds,
    };
    final Map<String, InkNotebook> currentNotebooks = _notebooksById(this);

    for (final InkNotebook baseNotebook in base.library.notebooks) {
      final InkNotebook? currentNotebook = currentNotebooks[baseNotebook.id];
      if (currentNotebook == null) {
        notebooks.add(baseNotebook.id);
        continue;
      }
      final Map<String, InkPageSummary> currentSummaries =
          _pageSummariesById(currentNotebook);
      for (final InkPageSummary basePage in baseNotebook.pages) {
        if (!currentSummaries.containsKey(basePage.id)) {
          pagesDeleted.add(basePage.id);
          pageDeletionTimes.putIfAbsent(
            basePage.id,
            () => currentNotebook.updatedAt.toUtc(),
          );
          continue;
        }
        final InkDocument? baseDocument = base.pages[basePage.id];
        final InkDocument? currentDocument = pages[basePage.id];
        if (baseDocument == null || currentDocument == null) continue;
        final Set<String> currentStrokeIds = currentDocument.strokes
            .map((InkStroke stroke) => stroke.id)
            .toSet();
        for (final InkStroke baseStroke in baseDocument.strokes) {
          if (!currentStrokeIds.contains(baseStroke.id)) {
            strokes.add(baseStroke.id);
          }
        }
        final Set<String> currentImageIds = currentDocument.imageBlocks
            .map((InkImageBlock block) => block.id)
            .toSet();
        for (final InkImageBlock baseImage in baseDocument.imageBlocks) {
          if (!currentImageIds.contains(baseImage.id)) {
            images.add(baseImage.id);
          }
        }
      }
    }

    return NotebookSnapshot(
      library: library,
      pages: pages,
      resources: resources,
      deletedNotebookIds: notebooks,
      deletedPageIds: pagesDeleted,
      deletedStrokeIds: strokes,
      deletedImageIds: images,
      deletedPageTimes: pageDeletionTimes,
      exportedAt: exportedAt,
    );
  }
}

NotebookSnapshot mergeNotebookSnapshotCollection({
  NotebookSnapshot? base,
  required NotebookSnapshot local,
  required Iterable<NotebookSnapshot> remotes,
}) {
  NotebookSnapshot merged = normalizeNotebookSnapshot(
    base == null ? local : local.recordLocalDeletions(base),
  );
  for (final NotebookSnapshot remote in remotes) {
    final NotebookSnapshot normalizedRemote = normalizeNotebookSnapshot(remote);
    if (merged.hasSameContent(normalizedRemote)) continue;
    merged = mergeNotebookSnapshots(
      base: base,
      local: merged,
      cloud: normalizedRemote,
    );
  }
  return normalizeNotebookSnapshot(merged);
}

NotebookSnapshot normalizeNotebookSnapshot(NotebookSnapshot source) {
  final List<InkNotebook> orderedNotebooks =
      List<InkNotebook>.of(source.library.notebooks)
        ..sort((InkNotebook first, InkNotebook second) {
          final int byCreation =
              first.createdAt.toUtc().compareTo(second.createdAt.toUtc());
          return byCreation != 0 ? byCreation : first.id.compareTo(second.id);
        });
  final List<InkNotebook> notebooks = <InkNotebook>[];
  final Map<String, InkDocument> documents = <String, InkDocument>{};
  final RegExp automaticTitle = RegExp(r'^Página \d+$');

  for (final InkNotebook notebook in orderedNotebooks) {
    final List<InkPageSummary> creationOrder =
        List<InkPageSummary>.of(notebook.pages)
          ..sort((InkPageSummary first, InkPageSummary second) {
            final int byCreation =
                first.createdAt.toUtc().compareTo(second.createdAt.toUtc());
            return byCreation != 0 ? byCreation : first.id.compareTo(second.id);
          });
    final bool hasManualOrder =
        notebook.pageOrderUpdatedAt.isAfter(notebook.createdAt);
    final List<InkPageSummary> orderedPages =
        hasManualOrder ? notebook.pages : creationOrder;
    final List<InkPageSummary> pages = <InkPageSummary>[];
    final Map<String, int> automaticPositions = <String, int>{};
    final Map<String, int> pageNumbers = <String, int>{};
    // Moving a thumbnail changes its position, not its name.
    for (final InkPageSummary summary in creationOrder) {
      final InkDocument document = source.pages[summary.id]!;
      final String collectionKey = document.pdfBackground == null
          ? summary.folderId ?? 'root'
          : 'pdf:${document.pdfBackground!.assetId}';
      final int position = (automaticPositions[collectionKey] ?? 0) + 1;
      automaticPositions[collectionKey] = position;
      pageNumbers[summary.id] = position;
    }
    for (final InkPageSummary summary in orderedPages) {
      final InkDocument document = source.pages[summary.id]!;
      final String title = automaticTitle.hasMatch(document.title)
          ? 'Página ${pageNumbers[summary.id]}'
          : document.title;
      final InkDocument normalizedDocument = title == document.title
          ? document
          : InkDocument(
              id: document.id,
              title: title,
              strokes: document.strokes,
              paperStyle: document.paperStyle,
              paperColorValue: document.paperColorValue,
              paper: document.paper,
              pageWidth: document.pageWidth,
              pageHeight: document.pageHeight,
              pdfBackground: document.pdfBackground,
              textBlocks: document.textBlocks,
              imageBlocks: document.imageBlocks,
              updatedAt: document.updatedAt,
            );
      documents[summary.id] = normalizedDocument;
      pages.add(InkPageSummary(
        id: summary.id,
        title: title,
        createdAt: summary.createdAt,
        updatedAt: _latest(<DateTime>[
          summary.updatedAt,
          normalizedDocument.updatedAt,
        ]),
        folderId: summary.folderId,
        isFavorite: summary.isFavorite,
        bookmarkLabel: summary.bookmarkLabel,
        bookmarkUpdatedAt: summary.bookmarkUpdatedAt,
      ));
    }
    notebooks.add(InkNotebook(
      id: notebook.id,
      title: notebook.title,
      colorValue: notebook.colorValue,
      createdAt: notebook.createdAt,
      updatedAt: notebook.updatedAt,
      pages: pages,
      folders: notebook.folders,
      deletedFolderIds: notebook.deletedFolderIds,
      viewMode: notebook.viewMode,
      pageOrder: orderedPages.map((InkPageSummary page) => page.id).toList(),
      pageOrderUpdatedAt: notebook.pageOrderUpdatedAt,
    ));
  }

  return NotebookSnapshot(
    library: InkLibrary(
      notebooks: notebooks,
      updatedAt: source.library.updatedAt,
    ),
    pages: documents,
    resources: source.resources,
    deletedNotebookIds: source.deletedNotebookIds,
    deletedPageIds: source.deletedPageIds,
    deletedStrokeIds: source.deletedStrokeIds,
    deletedImageIds: source.deletedImageIds,
    deletedPageTimes: <String, DateTime>{
      for (final MapEntry<String, DateTime> entry
          in source.deletedPageTimes.entries)
        if (source.deletedPageIds.contains(entry.key)) entry.key: entry.value,
    },
    exportedAt: source.exportedAt,
  );
}

NotebookSnapshot mergeNotebookSnapshots({
  NotebookSnapshot? base,
  required NotebookSnapshot local,
  required NotebookSnapshot cloud,
}) {
  final NotebookSnapshot localVersion =
      base == null ? local : local.recordLocalDeletions(base);
  final Map<String, InkNotebook> baseNotebooks = _notebooksById(base);
  final Map<String, InkNotebook> localNotebooks = _notebooksById(localVersion);
  final Map<String, InkNotebook> cloudNotebooks = _notebooksById(cloud);
  final List<String> notebookIds = _orderedIds(
    localVersion.library.notebooks.map((InkNotebook notebook) => notebook.id),
    cloud.library.notebooks.map((InkNotebook notebook) => notebook.id),
    base?.library.notebooks.map((InkNotebook notebook) => notebook.id),
  );
  final List<InkNotebook> notebooks = <InkNotebook>[];
  final Map<String, InkDocument> pages = <String, InkDocument>{};
  final Set<String> deletedNotebooks = <String>{
    ...localVersion.deletedNotebookIds,
    ...cloud.deletedNotebookIds,
  };
  final Set<String> deletedPages = <String>{
    ...localVersion.deletedPageIds,
    ...cloud.deletedPageIds,
  };
  final Set<String> deletedStrokes = <String>{
    ...localVersion.deletedStrokeIds,
    ...cloud.deletedStrokeIds,
  };
  final Set<String> deletedImages = <String>{
    ...localVersion.deletedImageIds,
    ...cloud.deletedImageIds,
  };
  final Map<String, DateTime> deletedPageTimes = _mergeDeletionTimes(
    localVersion.deletedPageTimes,
    cloud.deletedPageTimes,
  );

  for (final String notebookId in notebookIds) {
    final InkNotebook? baseNotebook = baseNotebooks[notebookId];
    final InkNotebook? localNotebook = localNotebooks[notebookId];
    final InkNotebook? cloudNotebook = cloudNotebooks[notebookId];
    final bool localDeleted =
        localVersion.deletedNotebookIds.contains(notebookId);
    final bool cloudDeleted = cloud.deletedNotebookIds.contains(notebookId);

    if (localNotebook == null && cloudNotebook == null) continue;
    if (localNotebook == null) {
      if (localDeleted &&
          baseNotebook != null &&
          _notebookHasSameContent(
            cloudNotebook!,
            baseNotebook,
            cloud.pages,
            base!.pages,
          )) {
        continue;
      }
      deletedNotebooks.remove(notebookId);
      _copyNotebook(cloudNotebook!, cloud.pages, notebooks, pages);
      continue;
    }
    if (cloudNotebook == null) {
      if (cloudDeleted &&
          baseNotebook != null &&
          _notebookHasSameContent(
            localNotebook,
            baseNotebook,
            localVersion.pages,
            base!.pages,
          )) {
        continue;
      }
      deletedNotebooks.remove(notebookId);
      _copyNotebook(localNotebook, localVersion.pages, notebooks, pages);
      continue;
    }

    deletedNotebooks.remove(notebookId);
    final _MergedNotebook merged = _mergeNotebook(
      baseNotebook: baseNotebook,
      localNotebook: localNotebook,
      cloudNotebook: cloudNotebook,
      basePages: base?.pages ?? const <String, InkDocument>{},
      localPages: localVersion.pages,
      cloudPages: cloud.pages,
      localDeletedPages: localVersion.deletedPageIds,
      cloudDeletedPages: cloud.deletedPageIds,
      localDeletedPageTimes: localVersion.deletedPageTimes,
      cloudDeletedPageTimes: cloud.deletedPageTimes,
      localDeletedStrokes: localVersion.deletedStrokeIds,
      cloudDeletedStrokes: cloud.deletedStrokeIds,
      localDeletedImages: localVersion.deletedImageIds,
      cloudDeletedImages: cloud.deletedImageIds,
      mergedDeletedPages: deletedPages,
      mergedDeletedPageTimes: deletedPageTimes,
      mergedDeletedStrokes: deletedStrokes,
      mergedDeletedImages: deletedImages,
    );
    notebooks.add(merged.notebook);
    pages.addAll(merged.pages);
  }

  final DateTime updatedAt = _latest(<DateTime>[
    DateTime.now().toUtc(),
    localVersion.library.updatedAt,
    cloud.library.updatedAt,
  ]);
  return normalizeNotebookSnapshot(NotebookSnapshot(
    library: InkLibrary(notebooks: notebooks, updatedAt: updatedAt),
    pages: pages,
    resources: WorkspaceRecord.merge(localVersion.resources, cloud.resources),
    deletedNotebookIds: deletedNotebooks,
    deletedPageIds: deletedPages,
    deletedStrokeIds: deletedStrokes,
    deletedImageIds: deletedImages,
    deletedPageTimes: deletedPageTimes,
  ));
}

class _MergedNotebook {
  const _MergedNotebook(this.notebook, this.pages);

  final InkNotebook notebook;
  final Map<String, InkDocument> pages;
}

_MergedNotebook _mergeNotebook({
  required InkNotebook? baseNotebook,
  required InkNotebook localNotebook,
  required InkNotebook cloudNotebook,
  required Map<String, InkDocument> basePages,
  required Map<String, InkDocument> localPages,
  required Map<String, InkDocument> cloudPages,
  required Set<String> localDeletedPages,
  required Set<String> cloudDeletedPages,
  required Map<String, DateTime> localDeletedPageTimes,
  required Map<String, DateTime> cloudDeletedPageTimes,
  required Set<String> localDeletedStrokes,
  required Set<String> cloudDeletedStrokes,
  required Set<String> localDeletedImages,
  required Set<String> cloudDeletedImages,
  required Set<String> mergedDeletedPages,
  required Map<String, DateTime> mergedDeletedPageTimes,
  required Set<String> mergedDeletedStrokes,
  required Set<String> mergedDeletedImages,
}) {
  final Map<String, InkPageSummary> baseSummaries =
      _pageSummariesById(baseNotebook);
  final Map<String, InkPageSummary> localSummaries =
      _pageSummariesById(localNotebook);
  final Map<String, InkPageSummary> cloudSummaries =
      _pageSummariesById(cloudNotebook);
  final List<String> pageIds = _orderedIds(
    localNotebook.pages.map((InkPageSummary page) => page.id),
    cloudNotebook.pages.map((InkPageSummary page) => page.id),
    baseNotebook?.pages.map((InkPageSummary page) => page.id),
  );
  final List<InkPageSummary> summaries = <InkPageSummary>[];
  final Map<String, InkDocument> documents = <String, InkDocument>{};

  for (final String pageId in pageIds) {
    final InkPageSummary? baseSummary = baseSummaries[pageId];
    final InkPageSummary? localSummary = localSummaries[pageId];
    final InkPageSummary? cloudSummary = cloudSummaries[pageId];
    final InkDocument? baseDocument = basePages[pageId];
    final InkDocument? localDocument = localPages[pageId];
    final InkDocument? cloudDocument = cloudPages[pageId];
    final bool localDeleted = localDeletedPages.contains(pageId);
    final bool cloudDeleted = cloudDeletedPages.contains(pageId);

    if (localSummary == null || localDocument == null) {
      if (cloudSummary == null || cloudDocument == null) continue;
      if (_pageDeletionApplies(
        deleted: localDeleted,
        deletedAt: localDeletedPageTimes[pageId],
        activeSummary: cloudSummary,
        activeDocument: cloudDocument,
        baseSummary: baseSummary,
        baseDocument: baseDocument,
      )) {
        continue;
      }
      mergedDeletedPages.remove(pageId);
      mergedDeletedPageTimes.remove(pageId);
      summaries.add(cloudSummary);
      documents[pageId] = cloudDocument;
      continue;
    }
    if (cloudSummary == null || cloudDocument == null) {
      if (_pageDeletionApplies(
        deleted: cloudDeleted,
        deletedAt: cloudDeletedPageTimes[pageId],
        activeSummary: localSummary,
        activeDocument: localDocument,
        baseSummary: baseSummary,
        baseDocument: baseDocument,
      )) {
        continue;
      }
      mergedDeletedPages.remove(pageId);
      mergedDeletedPageTimes.remove(pageId);
      summaries.add(localSummary);
      documents[pageId] = localDocument;
      continue;
    }

    mergedDeletedPages.remove(pageId);
    mergedDeletedPageTimes.remove(pageId);
    final InkDocument mergedDocument = _mergeDocument(
      base: baseDocument,
      local: localDocument,
      cloud: cloudDocument,
      localDeletedStrokes: localDeletedStrokes,
      cloudDeletedStrokes: cloudDeletedStrokes,
      mergedDeletedStrokes: mergedDeletedStrokes,
      localDeletedImages: localDeletedImages,
      cloudDeletedImages: cloudDeletedImages,
      mergedDeletedImages: mergedDeletedImages,
    );
    final DateTime createdAt =
        _earliest(<DateTime>[localSummary.createdAt, cloudSummary.createdAt]);
    final InkPageSummary preferredSummary =
        localSummary.updatedAt.isBefore(cloudSummary.updatedAt)
            ? cloudSummary
            : localSummary;
    final InkPageSummary bookmark = localSummary.mergeBookmark(cloudSummary);
    summaries.add(InkPageSummary(
      id: pageId,
      title: mergedDocument.title,
      createdAt: createdAt,
      updatedAt: _latest(<DateTime>[
        mergedDocument.updatedAt,
        preferredSummary.updatedAt,
      ]),
      folderId: preferredSummary.folderId,
      isFavorite: bookmark.isFavorite,
      bookmarkLabel: bookmark.bookmarkLabel,
      bookmarkUpdatedAt: bookmark.bookmarkUpdatedAt,
    ));
    documents[pageId] = mergedDocument;
  }

  final InkNotebook preferred =
      localNotebook.updatedAt.isBefore(cloudNotebook.updatedAt)
          ? cloudNotebook
          : localNotebook;
  final int orderTimeComparison = localNotebook.pageOrderUpdatedAt
      .compareTo(cloudNotebook.pageOrderUpdatedAt);
  // Equal timestamps must choose the same order on both devices.
  final bool cloudOrderWins = orderTimeComparison < 0 ||
      (orderTimeComparison == 0 &&
          jsonEncode(localNotebook.pageOrder)
                  .compareTo(jsonEncode(cloudNotebook.pageOrder)) <
              0);
  final InkNotebook preferredOrder =
      cloudOrderWins ? cloudNotebook : localNotebook;
  final InkNotebook secondaryOrder =
      identical(preferredOrder, localNotebook) ? cloudNotebook : localNotebook;
  final Set<String> survivingPageIds =
      summaries.map((InkPageSummary page) => page.id).toSet();
  final List<String> mergedPageOrder = _orderedIds(
    preferredOrder.pageOrder,
    secondaryOrder.pageOrder,
    baseNotebook?.pageOrder,
  ).where(survivingPageIds.contains).toList();
  final DateTime updatedAt = _latest(<DateTime>[
    localNotebook.updatedAt,
    cloudNotebook.updatedAt,
    ...summaries.map((InkPageSummary page) => page.updatedAt),
  ]);
  return _MergedNotebook(
    InkNotebook(
      id: localNotebook.id,
      title: preferred.title,
      colorValue: preferred.colorValue,
      createdAt: _earliest(
        <DateTime>[localNotebook.createdAt, cloudNotebook.createdAt],
      ),
      updatedAt: updatedAt,
      pages: summaries,
      folders: _mergeFolders(localNotebook.folders, cloudNotebook.folders),
      deletedFolderIds: {
        ...?baseNotebook?.deletedFolderIds,
        ...localNotebook.deletedFolderIds,
        ...cloudNotebook.deletedFolderIds,
      },
      viewMode: preferred.viewMode,
      pageOrder: mergedPageOrder,
      pageOrderUpdatedAt: _latest(<DateTime>[
        localNotebook.pageOrderUpdatedAt,
        cloudNotebook.pageOrderUpdatedAt,
      ]),
    ),
    documents,
  );
}

InkDocument _mergeDocument({
  required InkDocument? base,
  required InkDocument local,
  required InkDocument cloud,
  required Set<String> localDeletedStrokes,
  required Set<String> cloudDeletedStrokes,
  required Set<String> mergedDeletedStrokes,
  required Set<String> localDeletedImages,
  required Set<String> cloudDeletedImages,
  required Set<String> mergedDeletedImages,
}) {
  final Map<String, InkStroke> baseStrokes = _strokesById(base);
  final Map<String, InkStroke> localStrokes = _strokesById(local);
  final Map<String, InkStroke> cloudStrokes = _strokesById(cloud);
  final List<String> strokeIds = _orderedIds(
    local.strokes.map((InkStroke stroke) => stroke.id),
    cloud.strokes.map((InkStroke stroke) => stroke.id),
    base?.strokes.map((InkStroke stroke) => stroke.id),
  );
  final List<InkStroke> strokes = <InkStroke>[];

  for (final String strokeId in strokeIds) {
    final InkStroke? baseStroke = baseStrokes[strokeId];
    final InkStroke? localStroke = localStrokes[strokeId];
    final InkStroke? cloudStroke = cloudStrokes[strokeId];
    final bool localDeleted = localDeletedStrokes.contains(strokeId);
    final bool cloudDeleted = cloudDeletedStrokes.contains(strokeId);
    if (localStroke == null && cloudStroke == null) continue;
    if (localStroke == null) {
      if (localDeleted &&
          baseStroke != null &&
          _strokeEquals(cloudStroke!, baseStroke)) {
        continue;
      }
      mergedDeletedStrokes.remove(strokeId);
      strokes.add(cloudStroke!);
      continue;
    }
    if (cloudStroke == null) {
      if (cloudDeleted &&
          baseStroke != null &&
          _strokeEquals(localStroke, baseStroke)) {
        continue;
      }
      mergedDeletedStrokes.remove(strokeId);
      strokes.add(localStroke);
      continue;
    }
    mergedDeletedStrokes.remove(strokeId);
    if (baseStroke != null) {
      final localChanged = !_strokeEquals(localStroke, baseStroke);
      final cloudChanged = !_strokeEquals(cloudStroke, baseStroke);
      if (localChanged != cloudChanged) {
        strokes.add(localChanged ? localStroke : cloudStroke);
        continue;
      }
    }
    if (_strokeEquals(localStroke, cloudStroke) ||
        !local.updatedAt.isBefore(cloud.updatedAt)) {
      strokes.add(localStroke);
    } else {
      strokes.add(cloudStroke);
    }
  }

  final InkDocument preferred =
      local.updatedAt.isBefore(cloud.updatedAt) ? cloud : local;
  InkDocument paperDocument = preferred;
  if (base != null) {
    bool changed(InkDocument page) =>
        page.paper != base.paper ||
        page.paperStyle != base.paperStyle ||
        page.paperColorValue != base.paperColorValue;
    if (changed(local) && !changed(cloud)) paperDocument = local;
    if (changed(cloud) && !changed(local)) paperDocument = cloud;
  }
  List<InkTextBlock> textBlocks = preferred.textBlocks;
  if (base != null) {
    final bool localTextChanged =
        !_textBlocksEqual(local.textBlocks, base.textBlocks);
    final bool cloudTextChanged =
        !_textBlocksEqual(cloud.textBlocks, base.textBlocks);
    if (localTextChanged && !cloudTextChanged) {
      textBlocks = local.textBlocks;
    } else if (cloudTextChanged && !localTextChanged) {
      textBlocks = cloud.textBlocks;
    }
  }
  final List<InkImageBlock> imageBlocks = _mergeImageBlocks(
    base?.imageBlocks ?? const <InkImageBlock>[],
    local.imageBlocks,
    cloud.imageBlocks,
    preferLocal: !local.updatedAt.isBefore(cloud.updatedAt),
    localDeletedImages: localDeletedImages,
    cloudDeletedImages: cloudDeletedImages,
    mergedDeletedImages: mergedDeletedImages,
  );
  return InkDocument(
    id: local.id,
    title: preferred.title,
    strokes: strokes,
    paperStyle: paperDocument.paperStyle,
    paperColorValue: paperDocument.paperColorValue,
    paper: paperDocument.paper,
    pageWidth: preferred.pageWidth,
    pageHeight: preferred.pageHeight,
    pdfBackground: preferred.pdfBackground,
    textBlocks: textBlocks,
    imageBlocks: imageBlocks,
    updatedAt: _latest(<DateTime>[local.updatedAt, cloud.updatedAt]),
  );
}

List<InkImageBlock> _mergeImageBlocks(
  List<InkImageBlock> base,
  List<InkImageBlock> local,
  List<InkImageBlock> cloud, {
  required bool preferLocal,
  required Set<String> localDeletedImages,
  required Set<String> cloudDeletedImages,
  required Set<String> mergedDeletedImages,
}) {
  final Map<String, InkImageBlock> baseById = <String, InkImageBlock>{
    for (final InkImageBlock block in base) block.id: block,
  };
  final Map<String, InkImageBlock> localById = <String, InkImageBlock>{
    for (final InkImageBlock block in local) block.id: block,
  };
  final Map<String, InkImageBlock> cloudById = <String, InkImageBlock>{
    for (final InkImageBlock block in cloud) block.id: block,
  };
  final List<String> ids = _orderedIds(
    local.map((InkImageBlock block) => block.id),
    cloud.map((InkImageBlock block) => block.id),
    base.map((InkImageBlock block) => block.id),
  );
  final List<InkImageBlock> merged = <InkImageBlock>[];
  for (final String id in ids) {
    final InkImageBlock? baseBlock = baseById[id];
    final InkImageBlock? localBlock = localById[id];
    final InkImageBlock? cloudBlock = cloudById[id];
    if (localBlock == null && localDeletedImages.contains(id)) {
      continue;
    }
    if (cloudBlock == null && cloudDeletedImages.contains(id)) {
      continue;
    }
    if (localBlock != null && cloudBlock != null) {
      mergedDeletedImages.remove(id);
    }
    if (baseBlock == null) {
      final InkImageBlock? added = localBlock == null
          ? cloudBlock
          : cloudBlock == null
              ? localBlock
              : preferLocal
                  ? localBlock
                  : cloudBlock;
      if (added != null) {
        mergedDeletedImages.remove(id);
        merged.add(added);
      }
      continue;
    }
    final bool localChanged = !_imageBlockEquals(localBlock, baseBlock);
    final bool cloudChanged = !_imageBlockEquals(cloudBlock, baseBlock);
    final InkImageBlock? selected = !localChanged
        ? cloudBlock
        : !cloudChanged
            ? localBlock
            : preferLocal
                ? localBlock
                : cloudBlock;
    if (selected != null) {
      mergedDeletedImages.remove(id);
      merged.add(selected);
    }
  }
  return merged;
}

bool _imageBlockEquals(InkImageBlock? first, InkImageBlock? second) {
  if (first == null || second == null) return first == second;
  return first.id == second.id &&
      first.layerId == second.layerId &&
      first.groupId == second.groupId &&
      first.assetId == second.assetId &&
      first.sourceName == second.sourceName &&
      first.formula == second.formula &&
      first.dx == second.dx &&
      first.dy == second.dy &&
      first.width == second.width &&
      first.height == second.height &&
      first.rotation == second.rotation;
}

List<InkPageFolder> _mergeFolders(
  List<InkPageFolder> local,
  List<InkPageFolder> cloud,
) {
  final Map<String, InkPageFolder> cloudById = <String, InkPageFolder>{
    for (final InkPageFolder folder in cloud) folder.id: folder,
  };
  final List<InkPageFolder> merged = <InkPageFolder>[];
  final Set<String> added = <String>{};
  for (final InkPageFolder folder in <InkPageFolder>[...local, ...cloud]) {
    if (!added.add(folder.id)) continue;
    final InkPageFolder? remote = cloudById[folder.id];
    merged.add(
      remote != null && folder.updatedAt.isBefore(remote.updatedAt)
          ? remote
          : folder,
    );
  }
  return merged;
}

Map<String, InkNotebook> _notebooksById(NotebookSnapshot? snapshot) =>
    <String, InkNotebook>{
      for (final InkNotebook notebook
          in snapshot?.library.notebooks ?? const <InkNotebook>[])
        notebook.id: notebook,
    };

Map<String, InkPageSummary> _pageSummariesById(InkNotebook? notebook) =>
    <String, InkPageSummary>{
      for (final InkPageSummary page
          in notebook?.pages ?? const <InkPageSummary>[])
        page.id: page,
    };

Map<String, InkStroke> _strokesById(InkDocument? document) =>
    <String, InkStroke>{
      for (final InkStroke stroke in document?.strokes ?? const <InkStroke>[])
        stroke.id: stroke,
    };

List<String> _orderedIds(
  Iterable<String> first,
  Iterable<String> second,
  Iterable<String>? third,
) {
  final List<String> result = <String>[];
  final Set<String> added = <String>{};
  for (final Iterable<String> values in <Iterable<String>>[
    first,
    second,
    if (third != null) third,
  ]) {
    for (final String value in values) {
      if (added.add(value)) result.add(value);
    }
  }
  return result;
}

void _copyNotebook(
  InkNotebook notebook,
  Map<String, InkDocument> sourcePages,
  List<InkNotebook> targetNotebooks,
  Map<String, InkDocument> targetPages,
) {
  targetNotebooks.add(notebook);
  for (final InkPageSummary page in notebook.pages) {
    final InkDocument? document = sourcePages[page.id];
    if (document != null) targetPages[page.id] = document;
  }
}

bool _notebookHasSameContent(
  InkNotebook first,
  InkNotebook second,
  Map<String, InkDocument> firstPages,
  Map<String, InkDocument> secondPages,
) {
  // Marking a page is not a content edit that should restore a deleted notebook.
  Map<String, Object> content(InkNotebook notebook) => notebook.toJson()
    ..remove('updatedAt')
    ..['pages'] = notebook.pages
        .map((InkPageSummary page) => page.toJson()
          ..remove('isFavorite')
          ..remove('bookmarkLabel')
          ..remove('bookmarkUpdatedAt'))
        .toList();
  if (jsonEncode(content(first)) != jsonEncode(content(second))) return false;
  for (final InkPageSummary page in first.pages) {
    final InkDocument? firstDocument = firstPages[page.id];
    final InkDocument? secondDocument = secondPages[page.id];
    if (firstDocument == null ||
        secondDocument == null ||
        jsonEncode(firstDocument.toJson()) !=
            jsonEncode(secondDocument.toJson())) {
      return false;
    }
  }
  return true;
}

bool _pageHasSameContent(
  InkPageSummary firstSummary,
  InkDocument firstDocument,
  InkPageSummary secondSummary,
  InkDocument secondDocument,
) =>
    jsonEncode(firstSummary.toJson()) == jsonEncode(secondSummary.toJson()) &&
    jsonEncode(firstDocument.toJson()) == jsonEncode(secondDocument.toJson());

bool _pageChangedAfterBase(
  InkPageSummary candidateSummary,
  InkDocument candidateDocument,
  InkPageSummary baseSummary,
  InkDocument baseDocument,
) {
  if (_pageHasSameContent(
    candidateSummary,
    candidateDocument,
    baseSummary,
    baseDocument,
  )) {
    return false;
  }
  final DateTime candidateUpdatedAt = _latest(<DateTime>[
    candidateSummary.updatedAt,
    candidateDocument.updatedAt,
  ]);
  final DateTime baseUpdatedAt = _latest(<DateTime>[
    baseSummary.updatedAt,
    baseDocument.updatedAt,
  ]);
  return candidateUpdatedAt.isAfter(baseUpdatedAt);
}

bool _pageDeletionApplies({
  required bool deleted,
  required DateTime? deletedAt,
  required InkPageSummary activeSummary,
  required InkDocument activeDocument,
  required InkPageSummary? baseSummary,
  required InkDocument? baseDocument,
}) {
  if (!deleted) return false;
  if (deletedAt != null) {
    final DateTime activeUpdatedAt = _latest(<DateTime>[
      activeSummary.updatedAt,
      activeDocument.updatedAt,
    ]);
    return !activeUpdatedAt.isAfter(deletedAt.toUtc());
  }
  if (baseSummary == null || baseDocument == null) return false;
  return !_pageChangedAfterBase(
    activeSummary,
    activeDocument,
    baseSummary,
    baseDocument,
  );
}

bool _strokeEquals(InkStroke first, InkStroke second) =>
    jsonEncode(first.toJson()) == jsonEncode(second.toJson());

bool _textBlocksEqual(
  List<InkTextBlock> first,
  List<InkTextBlock> second,
) =>
    jsonEncode(first.map((InkTextBlock block) => block.toJson()).toList()) ==
    jsonEncode(second.map((InkTextBlock block) => block.toJson()).toList());

Set<String> _stringSet(Object? value) {
  if (value is! List) return const <String>{};
  return value.whereType<String>().toSet();
}

Map<String, DateTime> _dateMap(Object? value) {
  if (value is! Map) return const <String, DateTime>{};
  final Map<String, DateTime> result = <String, DateTime>{};
  for (final MapEntry<Object?, Object?> entry in value.entries) {
    if (entry.key is! String || entry.value is! String) continue;
    final DateTime? parsed = DateTime.tryParse(entry.value! as String);
    if (parsed != null) result[entry.key! as String] = parsed.toUtc();
  }
  return result;
}

Map<String, String> _encodedDates(Map<String, DateTime> values) {
  final List<String> ids = values.keys.toList()..sort();
  return <String, String>{
    for (final String id in ids) id: values[id]!.toUtc().toIso8601String(),
  };
}

Map<String, DateTime> _mergeDeletionTimes(
  Map<String, DateTime> first,
  Map<String, DateTime> second,
) {
  final Map<String, DateTime> result = <String, DateTime>{...first};
  for (final MapEntry<String, DateTime> entry in second.entries) {
    final DateTime? existing = result[entry.key];
    if (existing == null || existing.isBefore(entry.value)) {
      result[entry.key] = entry.value.toUtc();
    }
  }
  return result;
}

DateTime _latest(List<DateTime> values) => values
    .map((DateTime value) => value.toUtc())
    .reduce((DateTime first, DateTime second) =>
        first.isBefore(second) ? second : first);

DateTime _earliest(List<DateTime> values) => values
    .map((DateTime value) => value.toUtc())
    .reduce((DateTime first, DateTime second) =>
        first.isAfter(second) ? second : first);
