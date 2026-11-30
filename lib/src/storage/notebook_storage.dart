import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../model/ink_document.dart';
import '../model/notebook_library.dart';
import '../model/workspace_record.dart';

typedef DocumentsDirectoryProvider = Future<Directory> Function();

class ImportedPdfAsset {
  const ImportedPdfAsset({
    required this.id,
    required this.file,
    required this.sourceName,
  });

  final String id;
  final File file;
  final String sourceName;
}

class ImportedImageAsset {
  const ImportedImageAsset({
    required this.id,
    required this.file,
    required this.sourceName,
  });

  final String id;
  final File file;
  final String sourceName;
}

class NotebookStorage {
  NotebookStorage({DocumentsDirectoryProvider? documentsDirectoryProvider})
      : _documentsDirectoryProvider =
            documentsDirectoryProvider ?? getApplicationDocumentsDirectory;

  static const String _folderName = 'InkSync';
  static const String _libraryFileName = 'library.json';
  static const String _legacyFileName = 'first-page.ink.json';
  static const String _syncDeviceFileName = 'sync-device-id.txt';
  static const int _defaultNotebookColor = 0xFF6750A4;
  static final RegExp _validAssetId = RegExp(r'^[a-zA-Z0-9_-]{8,96}$');

  final DocumentsDirectoryProvider _documentsDirectoryProvider;
  final ValueNotifier<int> assetChanges = ValueNotifier<int>(0);
  final ValueNotifier<int> bookmarkChanges = ValueNotifier<int>(0);
  final ValueNotifier<int> libraryStructureChanges = ValueNotifier<int>(0);
  final ValueNotifier<int> snapshotImports = ValueNotifier<int>(0);
  final _pageObservers = <String, Set<ValueChanged<InkDocument>>>{};

  VoidCallback observePageWrites(
      String id, ValueChanged<InkDocument> listener) {
    final listeners = _pageObservers.putIfAbsent(id, () => {});
    listeners.add(listener);
    return () {
      listeners.remove(listener);
      if (listeners.isEmpty) _pageObservers.remove(id);
    };
  }

  final ValueNotifier<int> resourceChanges = ValueNotifier<int>(0);
  final ValueNotifier<int> toolbarChanges = ValueNotifier<int>(0);
  Future<void> _resourceWriteTail = Future<void>.value();
  Future<void> _offlineWriteTail = Future<void>.value();
  Future<void> _deviceWriteTail = Future<void>.value();
  Future<void> _libraryWriteTail = Future<void>.value();
  int _sequence = 0;

  /// UI state belongs to this device, not to the synchronized notebook.
  Future<Map<String, Object?>> loadDeviceState(String key) async {
    final file = File('${(await _rootDirectory()).path}/device-workspace.json');
    if (!await file.exists()) return {};
    try {
      final all = jsonDecode(await _retryFileAccess(file.readAsString));
      final value = all is Map ? all[key] : null;
      return value is Map ? Map<String, Object?>.from(value) : {};
    } on FormatException {
      return {}; // A damaged preference must never prevent opening notes.
    }
  }

  Future<void> saveDeviceState(String key, Map<String, Object?> value) {
    final encoded = jsonEncode(value); // Capture before queuing.
    final operation = _deviceWriteTail.then((_) async {
      final file =
          File('${(await _rootDirectory()).path}/device-workspace.json');
      Map<String, Object?> all = {};
      if (await file.exists()) {
        try {
          final decoded = jsonDecode(await file.readAsString());
          if (decoded is Map) all = Map<String, Object?>.from(decoded);
        } on FormatException {
          // Recover UI preferences only; no notebook content is touched.
        }
      }
      all[key] = jsonDecode(encoded);
      await _writeAtomically(file, jsonEncode(all));
      if (key.startsWith('toolbar:')) toolbarChanges.value++;
    });
    _deviceWriteTail =
        operation.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return operation;
  }

  Future<InkLibrary> loadLibrary() async {
    final File file = await _libraryFile();
    if (await file.exists()) {
      return InkLibrary.decode(await _retryFileAccess(file.readAsString));
    }
    return _migrateOrCreateLibrary();
  }

  Future<InkDocument> loadPage(String pageId) async {
    final File file = await _pageFile(pageId);
    if (!await file.exists()) {
      throw FileSystemException('Página não encontrada', file.path);
    }
    return InkDocument.decode(await _retryFileAccess(file.readAsString));
  }

  Future<int> pageBytes(String pageId) async {
    final file = await _pageFile(pageId);
    return await file.exists() ? file.length() : 0;
  }

  // Device-only preferences: deliberately excluded from exportSnapshot.
  Future<Map<String, Object?>> loadOfflinePreferences() async {
    final file =
        File('${(await _rootDirectory()).path}/offline-preferences.json');
    if (!await file.exists()) return {};
    return Map<String, Object?>.from(
        jsonDecode(await file.readAsString()) as Map);
  }

  Future<void> setOfflinePreference(String key, Object? value) {
    final operation = _offlineWriteTail.then((_) async {
      final prefs = await loadOfflinePreferences();
      prefs[key] = value;
      await _writeAtomically(
          File('${(await _rootDirectory()).path}/offline-preferences.json'),
          jsonEncode(prefs));
    });
    _offlineWriteTail =
        operation.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return operation;
  }

  Future<void> discardLocalAudioAsset(String id) async {
    final file = await findAudioAsset(id);
    if (file != null) {
      await file.delete();
      _notifyAssetChanged();
    }
  }

  Future<List<WorkspaceRecord>> loadResources() async {
    final File file =
        File('${(await _rootDirectory()).path}/workspace-resources.json');
    if (!await file.exists()) return [];
    return WorkspaceRecord.decodeList(
        jsonDecode(await _retryFileAccess(file.readAsString)));
  }

  Future<void> saveResource(WorkspaceRecord record) =>
      _updateResources([record], localEdit: true);

  Future<void> saveReviewProgress(
      WorkspaceRecord progress, WorkspaceRecord event) {
    if (progress.kind != 'review-progress' ||
        event.kind != 'review-event' ||
        progress.data['cardId'] != event.data['cardId']) {
      throw const FormatException('Revisão inválida.');
    }
    return _updateResources([progress, event], localEdit: true);
  }

  Future<void> saveResourceChecked(
          WorkspaceRecord record, WorkspaceRecord? expected) =>
      _updateResources([record],
          localEdit: true, checkExpected: true, expected: expected);

  Future<void> _updateResources(List<WorkspaceRecord> incoming,
      {bool localEdit = false,
      bool checkExpected = false,
      WorkspaceRecord? expected}) {
    final Future<void> operation = _resourceWriteTail.then((_) async {
      final List<WorkspaceRecord> current = await loadResources();
      if (checkExpected) {
        final old =
            current.where((r) => r.id == incoming.single.id).firstOrNull;
        if ((old == null) != (expected == null) ||
            (old != null &&
                jsonEncode(old.toJson()) != jsonEncode(expected!.toJson()))) {
          throw StateError('O recurso mudou em outro aparelho.');
        }
      }
      if (localEdit) {
        final DateTime latest = current.fold(
            DateTime.now().toUtc(),
            (DateTime clock, item) =>
                item.updatedAt.isAfter(clock) ? item.updatedAt : clock);
        incoming = incoming
            .map((r) => r.copyWith(
                updatedAt: latest.add(const Duration(microseconds: 1))))
            .toList();
      }
      final List<WorkspaceRecord> merged =
          WorkspaceRecord.merge(current, incoming);
      final encoded = jsonEncode(merged.map((r) => r.toJson()).toList());
      if (!localEdit &&
          encoded == jsonEncode(current.map((r) => r.toJson()).toList())) {
        return;
      }
      await _writeAtomically(
          File('${(await _rootDirectory()).path}/workspace-resources.json'),
          encoded);
      resourceChanges.value++;
    });
    _resourceWriteTail =
        operation.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return operation;
  }

  Future<File> audioAssetFile(String id) async {
    if (!_validAssetId.hasMatch(id)) {
      throw const FormatException('Áudio inválido.');
    }
    final Directory dir =
        Directory('${(await _rootDirectory()).path}/audio-assets');
    await dir.create(recursive: true);
    return File('${dir.path}/$id.m4a');
  }

  Future<InkPageSummary> createPageFromTemplate(
      String notebookId, WorkspaceRecord template,
      {String? folderId, String? importedPageId}) async {
    if (template.deleted || template.kind != 'template') {
      throw const FormatException('Modelo indisponível.');
    }
    final InkLibrary library = await loadLibrary();
    final InkNotebook notebook = _requireNotebook(library, notebookId);
    if (importedPageId != null) {
      if (!_validAssetId.hasMatch(importedPageId)) {
        throw const FormatException('Identificador de importação inválido.');
      }
      final existing =
          notebook.pages.where((p) => p.id == importedPageId).firstOrNull;
      if (existing != null) return existing;
    }
    if (folderId != null && !notebook.folders.any((f) => f.id == folderId)) {
      throw const FormatException('Pasta indisponível.');
    }
    final source = Map<String, Object?>.from(template.data['document'] as Map);
    final now = DateTime.now().toUtc();
    source['id'] = importedPageId ?? _newId('page');
    source['title'] = template.title;
    source['updatedAt'] = now.toIso8601String();
    for (final field in ['strokes', 'textBlocks', 'imageBlocks']) {
      source[field] = (source[field] as List? ?? [])
          .map((item) => {
                ...Map<String, Object?>.from(item as Map),
                'id': WorkspaceRecord.newId(field)
              })
          .toList();
    }
    final document = InkDocument.decode(jsonEncode(source));
    await _writePage(document);
    await _clonePageExtras(WorkspaceRecord.decodeList(template.data['extras']),
        notebookId, document.id);
    for (final table in WorkspaceRecord.decodeList(template.data['tables'])) {
      await saveResource(WorkspaceRecord(
          id: WorkspaceRecord.newId('table'),
          kind: 'table',
          title: table.title,
          notebookId: notebookId,
          pageId: document.id,
          updatedAt: now,
          data: table.data));
    }
    for (final layer in WorkspaceRecord.decodeList(template.data['layers'])) {
      await saveResource(WorkspaceRecord(
          id: WorkspaceRecord.newId('layer'),
          kind: 'layer',
          title: layer.title,
          notebookId: notebookId,
          pageId: document.id,
          updatedAt: now,
          data: layer.data));
    }
    final summary = InkPageSummary(
        id: document.id,
        title: document.title,
        createdAt: now,
        updatedAt: now,
        folderId: folderId);
    await _replaceNotebook(library,
        notebook.copyWith(pages: [...notebook.pages, summary], updatedAt: now));
    return summary;
  }

  Future<File?> findAudioAsset(String id) async {
    final File file = await audioAssetFile(id);
    return await file.exists() ? file : null;
  }

  Future<void> _clonePageExtras(
      List<WorkspaceRecord> records, String notebookId, String pageId) async {
    final lists = {
      for (final r in records.where((r) => !r.deleted && r.kind == 'checklist'))
        r.id: WorkspaceRecord.newId('checklist')
    };
    for (final r in records.where((r) =>
        !r.deleted &&
        ['checklist', 'check-item', 'pdf-link'].contains(r.kind))) {
      if (r.kind == 'check-item' && !lists.containsKey(r.data['listId'])) {
        continue;
      }
      await saveResource(WorkspaceRecord(
          id: lists[r.id] ?? WorkspaceRecord.newId(r.kind),
          kind: r.kind,
          title: r.title,
          notebookId: notebookId,
          pageId: pageId,
          updatedAt: DateTime.now().toUtc(),
          data: {
            ...r.data,
            if (r.kind == 'check-item') 'listId': lists[r.data['listId']]
          }));
    }
  }

  Future<void> saveAudioAssetStream(String id, Stream<List<int>> bytes) async {
    final File file = await audioAssetFile(id);
    if (await file.exists()) return;
    final File temporary = File('${file.path}.download');
    try {
      await bytes.pipe(temporary.openWrite());
      await temporary.rename(file.path);
      _notifyAssetChanged();
    } catch (_) {
      if (await temporary.exists()) await temporary.delete();
      rethrow;
    }
  }

  Future<Set<String>> referencedAudioAssetIds() async => (await loadResources())
      .where((r) => !r.deleted && r.kind == 'audio' && r.data['ready'] == true)
      .map((r) => r.data['assetId'])
      .whereType<String>()
      .toSet();

  Future<ImportedPdfAsset> importPdfAsset({
    required File source,
    required String sourceName,
  }) async {
    if (!await source.exists()) {
      throw FileSystemException('Arquivo PDF não encontrado', source.path);
    }
    final String assetId = _newId('pdf');
    final File destination = await _pdfAssetFile(assetId);
    final File temporary = File('${destination.path}.tmp');
    await source.copy(temporary.path);
    await temporary.rename(destination.path);
    _notifyAssetChanged();
    return ImportedPdfAsset(
      id: assetId,
      file: destination,
      sourceName: _safePdfName(sourceName),
    );
  }

  Future<List<InkPageSummary>> createPdfPages(
    String notebookId, {
    required List<PdfPageBackground> backgrounds,
  }) async {
    if (backgrounds.isEmpty) {
      throw const FormatException('O PDF não contém páginas.');
    }
    final InkLibrary library = await loadLibrary();
    final InkNotebook notebook = _requireNotebook(library, notebookId);
    final DateTime importedAt = DateTime.now().toUtc();
    final List<InkPageSummary> summaries = <InkPageSummary>[];
    final List<InkDocument> documents = <InkDocument>[];
    final String baseTitle = _pdfTitle(backgrounds.first.sourceName);

    for (int index = 0; index < backgrounds.length; index++) {
      final DateTime pageTime = importedAt.add(Duration(microseconds: index));
      final InkDocument document = InkDocument(
        id: _newId('page'),
        title: '$baseTitle · ${backgrounds[index].pageNumber}',
        strokes: const <InkStroke>[],
        paperStyle: PaperStyle.blank,
        pdfBackground: backgrounds[index],
        updatedAt: pageTime,
      );
      documents.add(document);
      summaries.add(_summaryFromDocument(document, createdAt: pageTime));
    }

    for (final InkDocument document in documents) {
      await _writePage(document);
    }
    await _replaceNotebook(
      library,
      notebook.copyWith(
        pages: <InkPageSummary>[...notebook.pages, ...summaries],
        updatedAt: summaries.last.updatedAt,
      ),
    );
    return summaries;
  }

  Future<File?> findPdfAsset(String assetId) async {
    final File file = await _pdfAssetFile(assetId);
    return await file.exists() ? file : null;
  }

  Future<bool> hasPdfAsset(String assetId) async =>
      await findPdfAsset(assetId) != null;

  Future<void> savePdfAsset(String assetId, List<int> bytes) async {
    await savePdfAssetStream(assetId, Stream<List<int>>.value(bytes));
  }

  Future<void> savePdfAssetStream(
    String assetId,
    Stream<List<int>> bytes,
  ) async {
    final File destination = await _pdfAssetFile(assetId);
    if (await destination.exists()) return;
    final File temporary = File('${destination.path}.tmp');
    if (await temporary.exists()) await temporary.delete();
    try {
      await bytes.pipe(temporary.openWrite());
      if (await destination.exists()) {
        await temporary.delete();
        return;
      }
      await temporary.rename(destination.path);
      _notifyAssetChanged();
    } catch (_) {
      if (await temporary.exists()) await temporary.delete();
      rethrow;
    }
  }

  Future<void> discardPdfAsset(String assetId) async {
    final File? file = await findPdfAsset(assetId);
    if (file != null) {
      await file.delete();
      _notifyAssetChanged();
    }
  }

  Future<Set<String>> referencedPdfAssetIds() async {
    final InkLibrary library = await loadLibrary();
    final Set<String> assetIds = <String>{};
    for (final InkNotebook notebook in library.notebooks) {
      for (final InkPageSummary page in notebook.pages) {
        try {
          final InkDocument document = await loadPage(page.id);
          final String? assetId = document.pdfBackground?.assetId;
          if (assetId != null) assetIds.add(assetId);
        } on FileSystemException {
          // A sincronização dos cadernos cuidará de páginas ainda ausentes.
        }
      }
    }
    for (final record in await loadResources()) {
      if (!record.deleted &&
          record.kind == 'pdf-link' &&
          record.data['assetId'] is String) {
        assetIds.add(record.data['assetId'] as String);
      }
      if (record.deleted || record.kind != 'template') continue;
      final doc = InkDocument.decode(jsonEncode(record.data['document']));
      if (doc.pdfBackground != null) assetIds.add(doc.pdfBackground!.assetId);
      for (final extra in WorkspaceRecord.decodeList(record.data['extras'])) {
        if (!extra.deleted &&
            extra.kind == 'pdf-link' &&
            extra.data['assetId'] is String) {
          assetIds.add(extra.data['assetId'] as String);
        }
      }
    }
    return assetIds;
  }

  Future<ImportedImageAsset> importImageAsset({
    required File source,
    required String sourceName,
  }) async {
    if (!await source.exists()) {
      throw FileSystemException(
          'Arquivo de imagem não encontrado', source.path);
    }
    final String assetId = _newId('image');
    final File destination = await _imageAssetFile(assetId);
    final File temporary = File('${destination.path}.tmp');
    await source.copy(temporary.path);
    await temporary.rename(destination.path);
    _notifyAssetChanged();
    return ImportedImageAsset(
      id: assetId,
      file: destination,
      sourceName: _safeAssetName(sourceName, 'Imagem'),
    );
  }

  Future<ImportedImageAsset> importImageBytes({
    required List<int> bytes,
    required String sourceName,
  }) async {
    if (bytes.isEmpty) {
      throw const FormatException('A imagem está vazia.');
    }
    final String assetId = _newId('image');
    final File destination = await _imageAssetFile(assetId);
    final File temporary = File('${destination.path}.tmp');
    if (await temporary.exists()) await temporary.delete();
    try {
      await temporary.writeAsBytes(bytes, flush: true);
      await temporary.rename(destination.path);
      _notifyAssetChanged();
      return ImportedImageAsset(
        id: assetId,
        file: destination,
        sourceName: _safeAssetName(sourceName, 'Imagem'),
      );
    } catch (_) {
      if (await temporary.exists()) await temporary.delete();
      rethrow;
    }
  }

  Future<File?> findImageAsset(String assetId) async {
    final File file = await _imageAssetFile(assetId);
    return await file.exists() ? file : null;
  }

  Future<void> saveImageAssetStream(
    String assetId,
    Stream<List<int>> bytes,
  ) async {
    final File destination = await _imageAssetFile(assetId);
    if (await destination.exists()) return;
    final File temporary = File('${destination.path}.tmp');
    if (await temporary.exists()) await temporary.delete();
    try {
      await bytes.pipe(temporary.openWrite());
      if (await destination.exists()) {
        await temporary.delete();
        return;
      }
      await temporary.rename(destination.path);
      _notifyAssetChanged();
    } catch (_) {
      if (await temporary.exists()) await temporary.delete();
      rethrow;
    }
  }

  Future<void> discardImageAsset(String assetId) async {
    final File? file = await findImageAsset(assetId);
    if (file != null) {
      await file.delete();
      _notifyAssetChanged();
    }
  }

  Future<Set<String>> referencedImageAssetIds() async {
    final InkLibrary library = await loadLibrary();
    final Set<String> assetIds = <String>{};
    for (final InkNotebook notebook in library.notebooks) {
      for (final InkPageSummary page in notebook.pages) {
        try {
          final InkDocument document = await loadPage(page.id);
          assetIds.addAll(
            document.imageBlocks.map((InkImageBlock block) => block.assetId),
          );
        } on FileSystemException {
          // A sincronização dos cadernos cuidará de páginas ainda ausentes.
        }
      }
    }
    for (final record in await loadResources()) {
      if (record.deleted) continue;
      if (record.kind == 'sticker' && record.data['assetId'] is String) {
        assetIds.add(record.data['assetId'] as String);
      }
      if (record.kind == 'template' || record.kind == 'fragment') {
        final doc = InkDocument.decode(jsonEncode(record.data['document']));
        assetIds.addAll(doc.imageBlocks.map((b) => b.assetId));
      }
    }
    return assetIds;
  }

  Future<InkNotebook> createNotebook({
    required String title,
    required int colorValue,
  }) async {
    final InkLibrary library = await loadLibrary();
    final DateTime now = DateTime.now().toUtc();
    final String notebookId = _newId('notebook');
    final String pageId = _newId('page');
    final InkDocument firstPage = InkDocument(
      id: pageId,
      title: 'Página 1',
      strokes: const <InkStroke>[],
      updatedAt: now,
    );
    final InkNotebook notebook = InkNotebook(
      id: notebookId,
      title: _normalizedTitle(title, 'Novo caderno'),
      colorValue: colorValue,
      createdAt: now,
      updatedAt: now,
      pages: <InkPageSummary>[_summaryFromDocument(firstPage, createdAt: now)],
    );
    await _writePage(firstPage);
    await _writeLibrary(InkLibrary(
      notebooks: <InkNotebook>[...library.notebooks, notebook],
      updatedAt: now,
    ));
    return notebook;
  }

  Future<void> renameNotebook(String notebookId, String title) async {
    final InkLibrary library = await loadLibrary();
    final DateTime now = DateTime.now().toUtc();
    final List<InkNotebook> notebooks = library.notebooks
        .map((InkNotebook notebook) => notebook.id == notebookId
            ? notebook.copyWith(
                title: _normalizedTitle(title, notebook.title),
                updatedAt: now,
              )
            : notebook)
        .toList();
    await _writeLibrary(InkLibrary(notebooks: notebooks, updatedAt: now));
  }

  Future<void> setNotebookViewMode(
    String notebookId,
    NotebookViewMode viewMode,
  ) async {
    final InkLibrary library = await loadLibrary();
    final InkNotebook notebook = _requireNotebook(library, notebookId);
    if (notebook.viewMode == viewMode) return;
    final DateTime now = DateTime.now().toUtc();
    await _replaceNotebook(
      library,
      notebook.copyWith(viewMode: viewMode, updatedAt: now),
    );
  }

  Future<void> deleteNotebook(String notebookId) async {
    final InkLibrary library = await loadLibrary();
    final InkNotebook? notebook = _findNotebook(library, notebookId);
    if (notebook == null) return;
    for (final InkPageSummary page in notebook.pages) {
      final File file = await _pageFile(page.id);
      if (await file.exists()) await file.delete();
    }
    await _writeLibrary(InkLibrary(
      notebooks: library.notebooks
          .where((InkNotebook item) => item.id != notebookId)
          .toList(),
      updatedAt: DateTime.now().toUtc(),
    ));
  }

  Future<InkPageSummary> createPage(
    String notebookId, {
    String? folderId,
  }) async {
    final InkLibrary library = await loadLibrary();
    final InkNotebook notebook = _requireNotebook(library, notebookId);
    if (folderId != null &&
        !notebook.folders
            .any((InkPageFolder folder) => folder.id == folderId)) {
      throw StateError('Pasta não encontrada: $folderId');
    }
    final DateTime now = DateTime.now().toUtc();
    final int position = await _nextRegularPagePosition(
      notebook,
      folderId: folderId,
    );
    final InkDocument document = InkDocument(
      id: _newId('page'),
      title: 'Página $position',
      strokes: const <InkStroke>[],
      updatedAt: now,
    );
    final InkPageSummary page = _summaryFromDocument(
      document,
      createdAt: now,
      folderId: folderId,
    );
    await _writePage(document);
    await _replaceNotebook(
      library,
      notebook.copyWith(
        pages: <InkPageSummary>[...notebook.pages, page],
        updatedAt: now,
      ),
    );
    return page;
  }

  Future<InkPageFolder> createFolder(
    String notebookId,
    String title,
  ) async {
    final InkLibrary library = await loadLibrary();
    final InkNotebook notebook = _requireNotebook(library, notebookId);
    final DateTime now = DateTime.now().toUtc();
    final InkPageFolder folder = InkPageFolder(
      id: _newId('folder'),
      title: _normalizedTitle(title, 'Nova pasta'),
      createdAt: now,
      updatedAt: now,
    );
    await _replaceNotebook(
      library,
      notebook.copyWith(
        folders: <InkPageFolder>[...notebook.folders, folder],
        updatedAt: now,
      ),
    );
    return folder;
  }

  /// Delete the container only; all of its pages remain in the notebook root.
  Future<void> deleteFolder(String notebookId, String folderId) async {
    final library = await loadLibrary();
    final now = DateTime.now().toUtc();
    await _writeLibrary(library, updateCurrent: (latest) {
      final notebook = _requireNotebook(latest, notebookId);
      if (!notebook.folders.any((folder) => folder.id == folderId)) {
        return latest;
      }
      final replacement = notebook.copyWith(
        deletedFolderIds: {...notebook.deletedFolderIds, folderId},
        pages: notebook.pages
            .map((page) => page.folderId == folderId
                ? page.copyWith(removeFromFolder: true, updatedAt: now)
                : page)
            .toList(),
        updatedAt: now,
      );
      return InkLibrary(
          updatedAt: now,
          notebooks: latest.notebooks
              .map((n) => n.id == notebookId ? replacement : n)
              .toList());
    });
  }

  Future<void> renameFolder(
    String notebookId,
    String folderId,
    String title,
  ) async {
    final InkLibrary library = await loadLibrary();
    final InkNotebook notebook = _requireNotebook(library, notebookId);
    final DateTime now = DateTime.now().toUtc();
    await _replaceNotebook(
      library,
      notebook.copyWith(
        folders: notebook.folders
            .map((InkPageFolder folder) => folder.id == folderId
                ? folder.copyWith(
                    title: _normalizedTitle(title, folder.title),
                    updatedAt: now,
                  )
                : folder)
            .toList(),
        updatedAt: now,
      ),
    );
  }

  Future<void> movePagesToFolder(
    String notebookId,
    Set<String> pageIds,
    String? folderId,
  ) async {
    if (pageIds.isEmpty) return;
    final InkLibrary library = await loadLibrary();
    final InkNotebook notebook = _requireNotebook(library, notebookId);
    if (folderId != null &&
        !notebook.folders
            .any((InkPageFolder folder) => folder.id == folderId)) {
      throw StateError('Pasta não encontrada: $folderId');
    }
    final DateTime now = DateTime.now().toUtc();
    await _replaceNotebook(
      library,
      notebook.copyWith(
        pages: notebook.pages
            .map((InkPageSummary page) => pageIds.contains(page.id)
                ? page.copyWith(
                    folderId: folderId,
                    removeFromFolder: folderId == null,
                    updatedAt: now,
                  )
                : page)
            .toList(),
        updatedAt: now,
      ),
    );
  }

  Future<void> setPageBookmark(
    String notebookId,
    String pageId, {
    required bool isFavorite,
    String label = '',
  }) async {
    final InkLibrary library = await loadLibrary();
    final InkNotebook notebook = _requireNotebook(library, notebookId);
    final InkPageSummary page =
        notebook.pages.firstWhere((InkPageSummary page) => page.id == pageId);
    final String normalizedLabel = isFavorite ? label.trim() : '';
    if (normalizedLabel.length > 120) {
      throw const FormatException('Use até 120 caracteres no marcador.');
    }
    if (page.isFavorite == isFavorite &&
        page.bookmarkLabel == normalizedLabel) {
      return;
    }
    final DateTime now = DateTime.now().toUtc();
    final DateTime previous = page.bookmarkUpdatedAt ?? page.createdAt;
    final DateTime changedAt = now.isAfter(previous)
        ? now
        : previous.add(const Duration(microseconds: 1));
    await _writeLibrary(library, updateCurrent: (InkLibrary latest) {
      final InkNotebook target = _requireNotebook(latest, notebookId);
      if (!target.pages
          .any((InkPageSummary candidate) => candidate.id == pageId)) {
        throw StateError('A página foi excluída.');
      }
      return InkLibrary(
        updatedAt: changedAt,
        notebooks: latest.notebooks
            .map((InkNotebook candidate) => candidate.id != notebookId
                ? candidate
                : candidate.copyWith(
                    pages: candidate.pages
                        .map((InkPageSummary summary) => summary.id == pageId
                            ? summary.copyWith(
                                isFavorite: isFavorite,
                                bookmarkLabel: normalizedLabel,
                                bookmarkUpdatedAt: changedAt,
                              )
                            : summary)
                        .toList(),
                    updatedAt: changedAt,
                  ))
            .toList(),
      );
    });
  }

  Future<void> reorderPages(
    String notebookId,
    List<String> orderedPageIds,
  ) async {
    if (orderedPageIds.length < 2) return;
    final Set<String> requestedIds = orderedPageIds.toSet();
    if (requestedIds.length != orderedPageIds.length) {
      throw const FormatException('A ordem contém páginas repetidas.');
    }
    final InkLibrary library = await loadLibrary();
    final InkNotebook notebook = _requireNotebook(library, notebookId);
    final Map<String, InkPageSummary> requestedPages = <String, InkPageSummary>{
      for (final InkPageSummary page in notebook.pages)
        if (requestedIds.contains(page.id)) page.id: page,
    };
    if (requestedPages.length != requestedIds.length) {
      throw const FormatException('A ordem contém uma página desconhecida.');
    }
    final Set<String?> folders = requestedPages.values
        .map((InkPageSummary page) => page.folderId)
        .toSet();
    if (folders.length != 1) {
      throw const FormatException(
        'Só é possível ordenar páginas do mesmo local.',
      );
    }
    final List<String> currentOrder = notebook.pages
        .where((InkPageSummary page) => requestedIds.contains(page.id))
        .map((InkPageSummary page) => page.id)
        .toList();
    if (listEquals(currentOrder, orderedPageIds)) return;

    final Iterator<String> replacements = orderedPageIds.iterator;
    final List<InkPageSummary> reordered = notebook.pages.map(
      (InkPageSummary page) {
        if (!requestedIds.contains(page.id)) return page;
        replacements.moveNext();
        return requestedPages[replacements.current]!;
      },
    ).toList();
    final DateTime now = DateTime.now().toUtc();
    final DateTime orderTime = now.isAfter(notebook.pageOrderUpdatedAt)
        ? now
        : notebook.pageOrderUpdatedAt.add(const Duration(microseconds: 1));
    await _replaceNotebook(
      library,
      notebook.copyWith(
        pages: reordered,
        pageOrder: reordered.map((InkPageSummary page) => page.id).toList(),
        pageOrderUpdatedAt: orderTime,
        updatedAt: orderTime,
      ),
    );
  }

  Future<InkPageSummary> duplicatePage(
    String notebookId,
    String pageId,
  ) async {
    final InkLibrary library = await loadLibrary();
    final InkNotebook notebook = _requireNotebook(library, notebookId);
    final InkDocument source = await loadPage(pageId);
    final DateTime now = DateTime.now().toUtc();
    final InkDocument copy = InkDocument(
      id: _newId('page'),
      title: 'Cópia de ${source.title}',
      strokes: source.strokes,
      paperStyle: source.paperStyle,
      paperColorValue: source.paperColorValue,
      paper: source.paper,
      pageWidth: source.pageWidth,
      pageHeight: source.pageHeight,
      pdfBackground: source.pdfBackground,
      textBlocks: source.textBlocks,
      imageBlocks: source.imageBlocks,
      updatedAt: now,
    );
    final int sourceSummaryIndex =
        notebook.pages.indexWhere((InkPageSummary page) => page.id == pageId);
    final String? sourceFolderId = sourceSummaryIndex < 0
        ? null
        : notebook.pages[sourceSummaryIndex].folderId;
    final InkPageSummary summary = _summaryFromDocument(
      copy,
      createdAt: now,
      folderId: sourceFolderId,
    );
    final int sourceIndex =
        notebook.pages.indexWhere((InkPageSummary page) => page.id == pageId);
    final List<InkPageSummary> pages = List<InkPageSummary>.of(notebook.pages);
    pages.insert(sourceIndex < 0 ? pages.length : sourceIndex + 1, summary);
    await _writePage(copy);
    await _clonePageExtras(
        (await loadResources()).where((r) => r.pageId == pageId).toList(),
        notebookId,
        copy.id);
    for (final layer in (await loadResources()).where((r) =>
        !r.deleted &&
        ['layer', 'table', 'tag'].contains(r.kind) &&
        r.pageId == pageId)) {
      await saveResource(WorkspaceRecord(
          id: layer.kind == 'tag'
              ? layer.id.replaceFirst(pageId, copy.id)
              : WorkspaceRecord.newId(layer.kind),
          kind: layer.kind,
          title: layer.title,
          notebookId: notebookId,
          pageId: copy.id,
          updatedAt: now,
          data: layer.data));
    }
    await _replaceNotebook(
      library,
      notebook.copyWith(pages: pages, updatedAt: now),
    );
    return summary;
  }

  Future<void> renamePage(
    String notebookId,
    String pageId,
    String title,
  ) async {
    final InkLibrary library = await loadLibrary();
    final InkNotebook notebook = _requireNotebook(library, notebookId);
    final InkDocument current = await loadPage(pageId);
    final DateTime now = DateTime.now().toUtc();
    final String nextTitle = _normalizedTitle(title, current.title);
    final InkDocument next = InkDocument(
      id: current.id,
      title: nextTitle,
      strokes: current.strokes,
      paperStyle: current.paperStyle,
      paperColorValue: current.paperColorValue,
      paper: current.paper,
      pageWidth: current.pageWidth,
      pageHeight: current.pageHeight,
      pdfBackground: current.pdfBackground,
      textBlocks: current.textBlocks,
      imageBlocks: current.imageBlocks,
      updatedAt: now,
    );
    await _writePage(next);
    await _replaceNotebook(
      library,
      notebook.copyWith(
        pages: notebook.pages
            .map((InkPageSummary page) => page.id == pageId
                ? page.copyWith(title: nextTitle, updatedAt: now)
                : page)
            .toList(),
        updatedAt: now,
      ),
    );
  }

  Future<void> resizePage(
    String notebookId,
    String pageId,
    double width,
    double height,
  ) async {
    if (!width.isFinite ||
        !height.isFinite ||
        width < 300 ||
        height < 300 ||
        width > 10000 ||
        height > 10000) {
      throw const FormatException('Tamanho de página inválido.');
    }
    final InkDocument current = await loadPage(pageId);
    if (current.pdfBackground != null) {
      throw const FormatException('O tamanho de uma página de PDF é fixo.');
    }
    await savePage(
      notebookId,
      InkDocument(
        id: current.id,
        title: current.title,
        strokes: current.strokes,
        paperStyle: current.paperStyle,
        paperColorValue: current.paperColorValue,
        paper: current.paper,
        pageWidth: width,
        pageHeight: height,
        textBlocks: current.textBlocks,
        imageBlocks: current.imageBlocks,
        updatedAt: DateTime.now().toUtc(),
      ),
    );
  }

  Future<InkPageSummary?> deletePage(
    String notebookId,
    String pageId,
  ) =>
      deletePages(notebookId, <String>{pageId});

  Future<InkPageSummary?> deletePages(
    String notebookId,
    Set<String> pageIds,
  ) async {
    if (pageIds.isEmpty) return null;
    final InkLibrary library = await loadLibrary();
    final InkNotebook notebook = _requireNotebook(library, notebookId);
    final Set<String> existingIds =
        notebook.pages.map((InkPageSummary page) => page.id).toSet();
    final Set<String> removedIds = pageIds.intersection(existingIds);
    if (removedIds.isEmpty) return null;

    final Set<String> removedAssetIds = <String>{};
    final Set<String> removedImageAssetIds = <String>{};
    for (final String pageId in removedIds) {
      try {
        final InkDocument document = await loadPage(pageId);
        final String? assetId = document.pdfBackground?.assetId;
        if (assetId != null) removedAssetIds.add(assetId);
        removedImageAssetIds.addAll(
          document.imageBlocks.map((InkImageBlock block) => block.assetId),
        );
      } on FileSystemException {
        // O arquivo já ausente também deve desaparecer da biblioteca.
      }
    }

    final List<InkPageSummary> pages = notebook.pages
        .where((InkPageSummary page) => !removedIds.contains(page.id))
        .toList();
    for (final String pageId in removedIds) {
      final File file = await _pageFile(pageId);
      if (await file.exists()) await file.delete();
    }

    InkPageSummary? replacement;
    if (pages.isEmpty) {
      final DateTime now = DateTime.now().toUtc();
      final InkDocument blank = InkDocument(
        id: _newId('page'),
        title: 'Página 1',
        strokes: const <InkStroke>[],
        updatedAt: now,
      );
      replacement = _summaryFromDocument(blank, createdAt: now);
      pages.add(replacement);
      await _writePage(blank);
    }
    final DateTime now = DateTime.now().toUtc();
    await _replaceNotebook(
      library,
      notebook.copyWith(pages: pages, updatedAt: now),
    );
    if (removedAssetIds.isNotEmpty) {
      await _discardUnreferencedPdfAssets(removedAssetIds);
    }
    if (removedImageAssetIds.isNotEmpty) {
      await _discardUnreferencedImageAssets(removedImageAssetIds);
    }
    return replacement;
  }

  Future<void> _discardUnreferencedPdfAssets(Set<String> candidates) async {
    final Set<String> referenced = await referencedPdfAssetIds();
    for (final String assetId in candidates.difference(referenced)) {
      await discardPdfAsset(assetId);
    }
  }

  Future<void> _discardUnreferencedImageAssets(Set<String> candidates) async {
    final Set<String> referenced = await referencedImageAssetIds();
    for (final String assetId in candidates.difference(referenced)) {
      await discardImageAsset(assetId);
    }
  }

  Future<void> savePage(String notebookId, InkDocument document) async {
    await _writePage(document);
    final InkLibrary library = await loadLibrary();
    final InkNotebook notebook = _requireNotebook(library, notebookId);
    final DateTime now = document.updatedAt;
    await _replaceNotebook(
      library,
      notebook.copyWith(
        pages: notebook.pages
            .map((InkPageSummary page) => page.id == document.id
                ? page.copyWith(title: document.title, updatedAt: now)
                : page)
            .toList(),
        updatedAt: now,
      ),
    );
  }

  Future<String> exportSnapshot() async {
    final InkLibrary library = await loadLibrary();
    final List<Map<String, Object>> pages = <Map<String, Object>>[];
    final Set<String> exportedPageIds = <String>{};
    for (final InkNotebook notebook in library.notebooks) {
      for (final InkPageSummary page in notebook.pages) {
        if (!exportedPageIds.add(page.id)) continue;
        pages.add((await loadPage(page.id)).toJson());
      }
    }
    return jsonEncode(<String, Object>{
      'snapshotVersion': 1,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'library': library.toJson(),
      'pages': pages,
      'resources': (await loadResources()).map((r) => r.toJson()).toList(),
    });
  }

  Future<void> importSnapshot(String source) async {
    final Map<String, Object?> snapshot =
        jsonDecode(source) as Map<String, Object?>;
    if (snapshot['snapshotVersion'] != 1) {
      throw const FormatException('Versão de sincronização incompatível');
    }
    final Object? libraryJson = snapshot['library'];
    final Object? pagesJson = snapshot['pages'];
    if (libraryJson is! Map<String, Object?> || pagesJson is! List<Object?>) {
      throw const FormatException('Instantâneo inválido');
    }

    final InkLibrary library = InkLibrary.decode(jsonEncode(libraryJson));
    final resources = WorkspaceRecord.decodeList(snapshot['resources']);
    final Map<String, InkDocument> documents = <String, InkDocument>{};
    for (final Object? value in pagesJson) {
      if (value is! Map<String, Object?>) {
        throw const FormatException('Página inválida no instantâneo');
      }
      final InkDocument document = InkDocument.decode(jsonEncode(value));
      documents[document.id] = document;
    }
    for (final InkNotebook notebook in library.notebooks) {
      for (final InkPageSummary page in notebook.pages) {
        if (!documents.containsKey(page.id)) {
          throw FormatException('Página ausente no instantâneo: ${page.id}');
        }
      }
    }

    for (final InkDocument document in documents.values) {
      await _writePage(document);
    }
    await _writeLibrary(library);
    await _updateResources(resources);
    snapshotImports.value++;
  }

  Future<Map<String, Object?>?> loadSyncState(String userId) async {
    final File file = await _syncStateFile(userId);
    if (!await file.exists()) return null;
    return jsonDecode(await file.readAsString()) as Map<String, Object?>;
  }

  Future<void> saveSyncState(
    String userId,
    Map<String, Object?> state,
  ) async {
    await _writeAtomically(await _syncStateFile(userId), jsonEncode(state));
  }

  Future<String?> loadSyncBaseSnapshot(String userId) async {
    final File file = await _syncBaseFile(userId);
    if (!await file.exists()) return null;
    return file.readAsString();
  }

  Future<void> saveSyncBaseSnapshot(String userId, String snapshot) async {
    await _writeAtomically(await _syncBaseFile(userId), snapshot);
  }

  Future<String?> loadSyncDeviceId() async {
    final File file = await _syncDeviceFile();
    if (!await file.exists()) return null;
    final String value = (await file.readAsString()).trim();
    return value.isEmpty ? null : value;
  }

  Future<void> saveSyncDeviceId(String deviceId) async {
    await _writeAtomically(await _syncDeviceFile(), deviceId);
  }

  Future<InkLibrary> _migrateOrCreateLibrary() async {
    final Directory root = await _rootDirectory();
    final File legacy = File('${root.path}/$_legacyFileName');
    final DateTime now = DateTime.now().toUtc();
    final InkDocument page = await legacy.exists()
        ? InkDocument.decode(await legacy.readAsString())
        : InkDocument(
            id: 'first-page',
            title: 'Minha primeira página',
            strokes: const <InkStroke>[],
            updatedAt: now,
          );
    final InkPageSummary summary = _summaryFromDocument(
      page,
      createdAt: page.updatedAt,
    );
    final InkNotebook notebook = InkNotebook(
      id: 'notebook-personal',
      title: 'Meu caderno',
      colorValue: _defaultNotebookColor,
      createdAt: page.updatedAt,
      updatedAt: page.updatedAt,
      pages: <InkPageSummary>[summary],
    );
    final InkLibrary library = InkLibrary(
      notebooks: <InkNotebook>[notebook],
      updatedAt: page.updatedAt,
    );
    await _writePage(page);
    await _writeLibrary(library);
    return library;
  }

  Future<void> _replaceNotebook(
    InkLibrary library,
    InkNotebook replacement,
  ) async {
    await _writeLibrary(InkLibrary(
      notebooks: library.notebooks
          .map((InkNotebook notebook) =>
              notebook.id == replacement.id ? replacement : notebook)
          .toList(),
      updatedAt: replacement.updatedAt,
    ));
  }

  InkNotebook _requireNotebook(InkLibrary library, String notebookId) {
    final InkNotebook? notebook = _findNotebook(library, notebookId);
    if (notebook == null) {
      throw StateError('Caderno não encontrado: $notebookId');
    }
    return notebook;
  }

  InkNotebook? _findNotebook(InkLibrary library, String notebookId) {
    for (final InkNotebook notebook in library.notebooks) {
      if (notebook.id == notebookId) return notebook;
    }
    return null;
  }

  InkPageSummary _summaryFromDocument(
    InkDocument document, {
    required DateTime createdAt,
    String? folderId,
  }) =>
      InkPageSummary(
        id: document.id,
        title: document.title,
        createdAt: createdAt,
        updatedAt: document.updatedAt,
        folderId: folderId,
      );

  String _normalizedTitle(String value, String fallback) {
    final String title = value.trim();
    return title.isEmpty ? fallback : title;
  }

  Future<int> _nextRegularPagePosition(
    InkNotebook notebook, {
    required String? folderId,
  }) async {
    int position = 0;
    for (final InkPageSummary page in notebook.pages) {
      if (page.folderId != folderId) continue;
      try {
        if ((await loadPage(page.id)).pdfBackground != null) continue;
      } catch (_) {
        // A interface exibe páginas sem arquivo como páginas comuns; elas
        // também devem ocupar uma posição para evitar títulos duplicados.
      }
      position++;
    }
    return position + 1;
  }

  String _newId(String prefix) =>
      '$prefix-${DateTime.now().microsecondsSinceEpoch}-${_sequence++}';

  Future<Directory> _rootDirectory() async {
    final Directory documents = await _documentsDirectoryProvider();
    final Directory root = Directory('${documents.path}/$_folderName');
    if (!await root.exists()) await root.create(recursive: true);
    return root;
  }

  Future<Directory> _pagesDirectory() async {
    final Directory root = await _rootDirectory();
    final Directory pages = Directory('${root.path}/pages');
    if (!await pages.exists()) await pages.create(recursive: true);
    return pages;
  }

  Future<Directory> _pdfAssetsDirectory() async {
    final Directory root = await _rootDirectory();
    final Directory assets = Directory('${root.path}/pdf-assets');
    if (!await assets.exists()) await assets.create(recursive: true);
    return assets;
  }

  Future<Directory> _imageAssetsDirectory() async {
    final Directory root = await _rootDirectory();
    final Directory assets = Directory('${root.path}/image-assets');
    if (!await assets.exists()) await assets.create(recursive: true);
    return assets;
  }

  Future<File> _libraryFile() async {
    final Directory root = await _rootDirectory();
    return File('${root.path}/$_libraryFileName');
  }

  Future<File> _pageFile(String pageId) async {
    final Directory pages = await _pagesDirectory();
    return File('${pages.path}/$pageId.ink.json');
  }

  Future<File> _pdfAssetFile(String assetId) async {
    if (!_validAssetId.hasMatch(assetId)) {
      throw const FormatException('Identificador de PDF inválido.');
    }
    final Directory assets = await _pdfAssetsDirectory();
    return File('${assets.path}/$assetId.pdf');
  }

  Future<File> _imageAssetFile(String assetId) async {
    if (!_validAssetId.hasMatch(assetId)) {
      throw const FormatException('Identificador de imagem inválido.');
    }
    final Directory assets = await _imageAssetsDirectory();
    return File('${assets.path}/$assetId.img');
  }

  Future<File> _syncStateFile(String userId) async {
    final Directory root = await _rootDirectory();
    final String safeUserId = userId.replaceAll(RegExp('[^a-zA-Z0-9_-]'), '_');
    return File('${root.path}/sync-state-$safeUserId.json');
  }

  Future<File> _syncBaseFile(String userId) async {
    final Directory root = await _rootDirectory();
    final String safeUserId = userId.replaceAll(RegExp('[^a-zA-Z0-9_-]'), '_');
    return File('${root.path}/sync-base-$safeUserId.json');
  }

  Future<File> _syncDeviceFile() async {
    final Directory root = await _rootDirectory();
    return File('${root.path}/$_syncDeviceFileName');
  }

  Future<void> _writeLibrary(
    InkLibrary library, {
    InkLibrary Function(InkLibrary current)? updateCurrent,
  }) {
    final Future<void> write = _libraryWriteTail.then((_) async {
      final File file = await _libraryFile();
      final InkLibrary? current = await file.exists()
          ? InkLibrary.decode(await _retryFileAccess(file.readAsString))
          : null;
      if (updateCurrent != null) {
        if (current == null) throw StateError('Biblioteca não encontrada.');
        library = updateCurrent(current);
      }
      final Map<String, InkPageSummary> currentPages = <String, InkPageSummary>{
        for (final InkNotebook notebook
            in current?.notebooks ?? <InkNotebook>[])
          for (final InkPageSummary page in notebook.pages) page.id: page,
      };
      // A debounced content save may have read the library before a star tap.
      // Keep the newer bookmark, but never reinsert deleted pages.
      final currentDeletedFolders = {
        for (final notebook in current?.notebooks ?? <InkNotebook>[])
          if (notebook.deletedFolderIds.isNotEmpty)
            notebook.id: notebook.deletedFolderIds,
      };
      final InkLibrary merged = InkLibrary(
        updatedAt: library.updatedAt,
        notebooks: library.notebooks
            .map((InkNotebook notebook) => notebook.copyWith(
                    deletedFolderIds: {
                      ...notebook.deletedFolderIds,
                      ...?currentDeletedFolders[notebook.id],
                    },
                    pages: notebook.pages
                        .map((InkPageSummary page) =>
                            currentPages.containsKey(page.id)
                                ? page.mergeBookmark(currentPages[page.id]!)
                                : page)
                        .toList()))
            .toList(),
      );
      await _writeAtomically(file, merged.encode());
      String structure(InkLibrary? value) => jsonEncode({
            for (final n in value?.notebooks ?? <InkNotebook>[])
              n.id: {
                'pages': n.pages.map((p) => [p.id, p.folderId]).toList(),
                'folders': n.folders.map((f) => [f.id, f.title]).toList(),
              }
          });
      if (structure(current) != structure(merged)) {
        libraryStructureChanges.value++;
      }
      if (_bookmarkState(current) != _bookmarkState(merged)) {
        bookmarkChanges.value++;
      }
    });
    _libraryWriteTail =
        write.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return write;
  }

  String _bookmarkState(InkLibrary? library) => jsonEncode(<String, Object>{
        for (final InkNotebook notebook
            in library?.notebooks ?? <InkNotebook>[])
          for (final InkPageSummary page in notebook.pages)
            if (page.isFavorite || page.bookmarkUpdatedAt != null)
              page.id: <Object?>[
                page.isFavorite,
                page.bookmarkLabel,
                page.bookmarkUpdatedAt?.toIso8601String()
              ],
      });

  Future<void> _writePage(InkDocument document) async {
    await _writeAtomically(await _pageFile(document.id), document.encode());
    final listeners = _pageObservers[document.id];
    if (listeners != null) {
      for (final listener in listeners.toList()) {
        listener(document);
      }
    }
  }

  Future<void> _writeAtomically(File destination, String contents) async {
    final File temporary = File('${destination.path}.${_newId('write')}.tmp');
    await temporary.writeAsString(contents, flush: true);
    // Rename replaces the file without leaving a missing-library window
    // in which a concurrent reader could recreate the initial notebook.
    await _retryFileAccess(() => temporary.rename(destination.path));
  }

  Future<T> _retryFileAccess<T>(Future<T> Function() operation) async {
    for (int attempt = 0;; attempt++) {
      try {
        return await operation();
      } on FileSystemException catch (error) {
        final int? code = error.osError?.errorCode;
        // Windows readers can briefly hold a handle without delete sharing.
        if (!Platform.isWindows ||
            (code != 5 && code != 32 && code != 33) ||
            attempt >= 7) {
          rethrow;
        }
        await Future<void>.delayed(Duration(milliseconds: 25 * (attempt + 1)));
      }
    }
  }

  void _notifyAssetChanged() {
    assetChanges.value++;
  }

  String _safePdfName(String value) {
    return _safeAssetName(value, 'Documento.pdf');
  }

  String _safeAssetName(String value, String fallback) {
    final String name = value.split(RegExp(r'[/\\]')).last.trim();
    return name.isEmpty ? fallback : name;
  }

  String _pdfTitle(String sourceName) {
    final String withoutExtension = _safePdfName(sourceName)
        .replaceFirst(RegExp(r'\.pdf$', caseSensitive: false), '');
    return withoutExtension.trim().isEmpty
        ? 'Documento PDF'
        : withoutExtension.trim();
  }
}
