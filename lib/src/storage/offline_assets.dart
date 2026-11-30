import 'dart:convert';
import 'dart:io';
import '../model/ink_document.dart';
import '../model/workspace_record.dart';
import 'notebook_storage.dart';

enum OfflineAssetKind { pdf, image, audio }

class OfflineAsset {
  OfflineAsset({required this.id, required this.kind, required this.title});
  final String id, title;
  final OfflineAssetKind kind;
  final Set<String> notebookIds = {};
  bool unfinished = false;
  File? local;
  int bytes = 0;
  String get key => '${kind.name}:$id';
}

class OfflineInventory {
  OfflineInventory(this.assets, this.notebookNames, this.noteBytes);
  final List<OfflineAsset> assets;
  final Map<String, String> notebookNames;
  final Map<String, int> noteBytes;
  int get totalBytes =>
      assets.fold(0, (n, a) => n + a.bytes) +
      noteBytes.values.fold(0, (a, b) => a + b);
  int notebookBytes(String id) =>
      (noteBytes[id] ?? 0) +
      assets
          .where((a) => a.notebookIds.contains(id))
          .fold(0, (n, a) => n + a.bytes);
}

class OfflineAssets {
  const OfflineAssets(this.storage);
  final NotebookStorage storage;
  Future<File?> localFile(OfflineAssetKind kind, String id) => switch (kind) {
        OfflineAssetKind.pdf => storage.findPdfAsset(id),
        OfflineAssetKind.image => storage.findImageAsset(id),
        OfflineAssetKind.audio => storage.findAudioAsset(id),
      };
  static bool isPinned(OfflineAsset asset, Map<String, Object?> prefs) =>
      prefs['pin:${asset.key}'] == true ||
      asset.notebookIds.any((id) => prefs['notebook:$id'] == true);
  static bool shouldDownload(OfflineAsset asset, Map<String, Object?> prefs) =>
      isPinned(asset, prefs) || prefs['download:${asset.key}'] != false;

  Future<OfflineInventory> inventory() async {
    final library = await storage.loadLibrary();
    final resources = await storage.loadResources();
    final items = <String, OfflineAsset>{};
    final notes = <String, int>{};
    OfflineAsset add(
        OfflineAssetKind kind, String id, String title, String? notebookId) {
      final item = items.putIfAbsent('${kind.name}:$id',
          () => OfflineAsset(id: id, kind: kind, title: title));
      if (notebookId != null) item.notebookIds.add(notebookId);
      return item;
    }

    void document(InkDocument doc, String? notebookId) {
      final pdf = doc.pdfBackground;
      if (pdf != null) {
        add(OfflineAssetKind.pdf, pdf.assetId, pdf.sourceName, notebookId);
      }
      for (final image in doc.imageBlocks) {
        add(OfflineAssetKind.image, image.assetId, image.sourceName,
            notebookId);
      }
    }

    for (final notebook in library.notebooks) {
      notes[notebook.id] = 0;
      for (final page in notebook.pages) {
        try {
          document(await storage.loadPage(page.id), notebook.id);
          notes[notebook.id] =
              notes[notebook.id]! + await storage.pageBytes(page.id);
        } on FileSystemException {
          /* Missing pages cannot authorize eviction. */
        }
      }
    }
    for (final record in resources.where((r) => !r.deleted)) {
      if (record.kind == 'pdf-link') {
        add(
            OfflineAssetKind.pdf,
            record.data['assetId'] as String,
            record.data['sourceName'] as String? ?? 'PDF de origem',
            record.notebookId);
      }
      if (record.kind == 'template' || record.kind == 'fragment') {
        document(InkDocument.decode(jsonEncode(record.data['document'])), null);
        for (final extra in WorkspaceRecord.decodeList(record.data['extras'])) {
          if (!extra.deleted && extra.kind == 'pdf-link') {
            add(OfflineAssetKind.pdf, extra.data['assetId'] as String,
                extra.data['sourceName'] as String? ?? 'PDF de origem', null);
          }
        }
      }
      if (record.kind == 'sticker') {
        add(OfflineAssetKind.image, record.data['assetId'] as String,
            record.title, null);
      }
      if (record.kind == 'audio') {
        add(OfflineAssetKind.audio, record.data['assetId'] as String,
                record.title, record.notebookId)
            .unfinished |= record.data['ready'] != true;
      }
    }
    for (final item in items.values) {
      item.local = await localFile(item.kind, item.id);
      item.bytes = await item.local?.length() ?? 0;
    }
    return OfflineInventory(
        items.values.toList()..sort((a, b) => b.bytes.compareTo(a.bytes)),
        {for (final n in library.notebooks) n.id: n.title},
        notes);
  }
}

String formatStorageBytes(int bytes) => bytes >= 1024 * 1024 * 1024
    ? '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB'
    : bytes >= 1024 * 1024
        ? '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB'
        : '${(bytes / 1024).toStringAsFixed(1)} KB';
