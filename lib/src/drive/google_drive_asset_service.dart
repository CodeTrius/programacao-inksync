import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'package:googleapis/drive/v3.dart' as drive;
import 'package:http/http.dart' as http;

import '../storage/notebook_storage.dart';
import '../storage/offline_assets.dart';
import '../sync/notebook_snapshot_merge.dart';
import 'google_drive_auth_service.dart';

class GoogleDriveAssetSyncResult {
  const GoogleDriveAssetSyncResult({
    this.uploaded = 0,
    this.downloaded = 0,
    this.skipped = false,
  });

  final int uploaded;
  final int downloaded;
  final bool skipped;
}

enum AssetTransferState {
  checking,
  uploading,
  downloading,
  available,
  missingRemote,
  downloadDisabled,
  error
}

class AssetTransferObservation {
  AssetTransferObservation(this.state) : checkedAt = DateTime.now().toUtc();
  final AssetTransferState state;
  final DateTime checkedAt;
}

class GoogleDriveAssetService {
  GoogleDriveAssetService({
    required this.storage,
    GoogleDriveAuthService? authService,
    this.clientProvider,
  }) : authService = authService ?? GoogleDriveAuthService.instance {
    this.authService.addListener(_connectionChanged);
  }

  void _connectionChanged() {
    if (!authService.isConnected) {
      _knownRemoteIds.clear();
      observations.value = {};
    }
  }

  void dispose() => authService.removeListener(_connectionChanged);

  final NotebookStorage storage;
  final GoogleDriveAuthService authService;
  final Future<http.Client?> Function()? clientProvider;
  final Map<String, String> _knownRemoteIds = <String, String>{};
  final ValueNotifier<Map<String, AssetTransferObservation>> observations =
      ValueNotifier({});
  bool get synchronizing => _synchronizing;
  String? lastError;
  void _observe(String key, AssetTransferState state) {
    observations.value = {
      ...observations.value,
      key: AssetTransferObservation(state)
    };
  }

  bool _synchronizing = false;

  Future<GoogleDriveAssetSyncResult> synchronize() async {
    if (_synchronizing ||
        (clientProvider == null && !authService.isConnected)) {
      return const GoogleDriveAssetSyncResult(skipped: true);
    }
    _synchronizing = true;
    lastError = null;
    http.Client? client;
    try {
      client = await (clientProvider?.call() ?? authService.authorizedClient());
      if (client == null) {
        return const GoogleDriveAssetSyncResult(skipped: true);
      }
      final drive.DriveApi api = drive.DriveApi(client);
      int uploaded = 0;
      int downloaded = 0;
      final inventory = await OfflineAssets(storage).inventory();
      final preferences = await storage.loadOfflinePreferences();
      final skippedDownloads = inventory.assets
          .where((a) => !OfflineAssets.shouldDownload(a, preferences))
          .map((a) => a.key)
          .toSet();
      final (int, int) pdfResult = await _synchronizeAssets(
        api,
        type: _DriveAssetType.pdf,
        assetIds: inventory.assets
            .where((a) => a.kind == OfflineAssetKind.pdf)
            .map((a) => a.id)
            .toSet(),
        skippedDownloads: skippedDownloads,
      );
      uploaded += pdfResult.$1;
      downloaded += pdfResult.$2;
      final (int, int) imageResult = await _synchronizeAssets(
        api,
        type: _DriveAssetType.image,
        assetIds: inventory.assets
            .where((a) => a.kind == OfflineAssetKind.image)
            .map((a) => a.id)
            .toSet(),
        skippedDownloads: skippedDownloads,
      );
      uploaded += imageResult.$1;
      downloaded += imageResult.$2;
      final audioResult = await _synchronizeAssets(api,
          type: _DriveAssetType.audio,
          assetIds: inventory.assets
              .where((a) => a.kind == OfflineAssetKind.audio && !a.unfinished)
              .map((a) => a.id)
              .toSet(),
          skippedDownloads: skippedDownloads);
      uploaded += audioResult.$1;
      downloaded += audioResult.$2;
      return GoogleDriveAssetSyncResult(
        uploaded: uploaded,
        downloaded: downloaded,
      );
    } catch (_) {
      lastError =
          'A transferência não terminou. Os arquivos locais foram mantidos.';
      rethrow;
    } finally {
      client?.close();
      _synchronizing = false;
    }
  }

  Future<(int, int)> _synchronizeAssets(
    drive.DriveApi api, {
    required _DriveAssetType type,
    required Set<String> assetIds,
    required Set<String> skippedDownloads,
  }) async {
    int uploaded = 0;
    int downloaded = 0;
    for (final String assetId in assetIds) {
      final File? local = switch (type) {
        _DriveAssetType.pdf => await storage.findPdfAsset(assetId),
        _DriveAssetType.image => await storage.findImageAsset(assetId),
        _DriveAssetType.audio => await storage.findAudioAsset(assetId),
      };
      final String cacheKey = '${type.name}:$assetId';
      if (local == null && skippedDownloads.contains(cacheKey)) {
        _observe(cacheKey, AssetTransferState.downloadDisabled);
        continue;
      }
      try {
        _observe(cacheKey, AssetTransferState.checking);
        String? remoteId = _knownRemoteIds[cacheKey];
        remoteId ??= await _findRemoteId(api, assetId, type);

        if (local != null) {
          if (remoteId == null) {
            _observe(cacheKey, AssetTransferState.uploading);
            remoteId = await _upload(api, assetId, local, type);
            uploaded++;
          }
          _knownRemoteIds[cacheKey] = remoteId;
          _observe(cacheKey, AssetTransferState.available);
          continue;
        }

        if (remoteId != null) {
          _observe(cacheKey, AssetTransferState.downloading);
          await _download(api, assetId, remoteId, type);
          _knownRemoteIds[cacheKey] = remoteId;
          downloaded++;
          _observe(cacheKey, AssetTransferState.available);
        } else {
          _observe(cacheKey, AssetTransferState.missingRemote);
        }
      } catch (_) {
        _observe(cacheKey, AssetTransferState.error);
        rethrow;
      }
    }
    return (uploaded, downloaded);
  }

  Future<String?> _findRemoteId(
    drive.DriveApi api,
    String assetId,
    _DriveAssetType type,
  ) async {
    final String name = _remoteName(assetId, type);
    final drive.FileList result = await api.files.list(
      spaces: 'appDataFolder',
      q: "name = '${_escapeQuery(name)}' and trashed = false",
      pageSize: 2,
      $fields: 'files(id,name)',
    );
    final List<drive.File> files = result.files ?? <drive.File>[];
    for (final drive.File file in files) {
      if (file.name == name && file.id != null) return file.id;
    }
    return null;
  }

  Future<String> _upload(
    drive.DriveApi api,
    String assetId,
    File local,
    _DriveAssetType type,
  ) async {
    final String mimeType = switch (type) {
      _DriveAssetType.pdf => 'application/pdf',
      _DriveAssetType.image => 'application/octet-stream',
      _DriveAssetType.audio => 'audio/mp4',
    };
    final int length = await local.length();
    final drive.File created = await api.files.create(
      drive.File(
        name: _remoteName(assetId, type),
        mimeType: mimeType,
        parents: const <String>['appDataFolder'],
        appProperties: <String, String?>{
          'inksyncAssetId': assetId,
          'inksyncAssetType': type.name,
        },
      ),
      uploadMedia: drive.Media(
        local.openRead(),
        length,
        contentType: mimeType,
      ),
      uploadOptions: drive.UploadOptions.resumable,
      $fields: 'id',
    );
    final String? remoteId = created.id;
    if (remoteId == null || remoteId.isEmpty) {
      throw const GoogleDriveAuthFailure(
        'O Google Drive não confirmou o envio do arquivo.',
      );
    }
    return remoteId;
  }

  Future<void> _download(
    drive.DriveApi api,
    String assetId,
    String remoteId,
    _DriveAssetType type,
  ) async {
    final Object response = await api.files.get(
      remoteId,
      downloadOptions: drive.DownloadOptions.fullMedia,
    );
    if (response is! drive.Media) {
      throw const GoogleDriveAuthFailure(
        'O Google Drive não retornou o conteúdo do arquivo.',
      );
    }
    if (type == _DriveAssetType.pdf) {
      await storage.savePdfAssetStream(assetId, response.stream);
    } else if (type == _DriveAssetType.audio) {
      await storage.saveAudioAssetStream(assetId, response.stream);
    } else {
      await storage.saveImageAssetStream(assetId, response.stream);
    }
  }

  String _remoteName(String assetId, _DriveAssetType type) =>
      'inksync-$assetId.${switch (type) {
        _DriveAssetType.pdf => 'pdf',
        _DriveAssetType.image => 'img',
        _DriveAssetType.audio => 'm4a'
      }}';

  String _escapeQuery(String value) =>
      value.replaceAll(r'\', r'\\').replaceAll("'", r"\'");

  /// Deletes only the local immutable binary after fresh remote AND metadata checks.
  /// No Drive delete operation exists in this service.
  Future<void> removeLocalCopy(String key, {required String userId}) async {
    if (_synchronizing) {
      throw const GoogleDriveAuthFailure('Aguarde a sincronização terminar.');
    }
    if (clientProvider == null && !authService.isConnected) {
      throw const GoogleDriveAuthFailure(
          'Conecte o Google Drive para verificar a cópia.');
    }
    _synchronizing = true;
    http.Client? client;
    try {
      final assets = OfflineAssets(storage);
      final item = (await assets.inventory())
          .assets
          .where((a) => a.key == key)
          .firstOrNull;
      if (item == null || item.local == null) {
        throw const GoogleDriveAuthFailure('Arquivo local indisponível.');
      }
      final prefs = await storage.loadOfflinePreferences();
      if (item.unfinished || OfflineAssets.isPinned(item, prefs)) {
        throw const GoogleDriveAuthFailure(
            'Arquivo protegido: finalize a gravação ou desative Manter offline.');
      }
      await _requireSyncedMetadata(userId);
      final local = item.local!;
      final length = await local.length();
      final digest = (await md5.bind(local.openRead()).first).toString();
      client = await (clientProvider?.call() ?? authService.authorizedClient());
      if (client == null) {
        throw const GoogleDriveAuthFailure(
            'Não foi possível verificar o Drive.');
      }
      final api = drive.DriveApi(client);
      final type = _DriveAssetType.values.byName(item.kind.name);
      // Do not trust cached IDs, previous uploads, size alone, or another account.
      final remoteId = await _findRemoteId(api, item.id, type);
      if (remoteId == null) {
        throw const GoogleDriveAuthFailure(
            'Não existe cópia confirmada deste arquivo no Drive conectado.');
      }
      final remote = await api.files.get(remoteId,
          $fields: 'id,name,size,md5Checksum,trashed') as drive.File;
      if (remote.trashed == true ||
          remote.name != _remoteName(item.id, type) ||
          remote.size != length.toString() ||
          remote.md5Checksum != digest) {
        throw const GoogleDriveAuthFailure(
            'A cópia no Drive não corresponde ao arquivo local. Nada foi removido.');
      }
      await _requireSyncedMetadata(userId);
      if (length != await local.length() ||
          digest != (await md5.bind(local.openRead()).first).toString()) {
        throw const GoogleDriveAuthFailure(
            'O arquivo mudou durante a verificação. Nada foi removido.');
      }
      // Persist first: a crash must never redownload everything on restart.
      await storage.setOfflinePreference('download:$key', false);
      switch (item.kind) {
        case OfflineAssetKind.pdf:
          await storage.discardPdfAsset(item.id);
        case OfflineAssetKind.image:
          await storage.discardImageAsset(item.id);
        case OfflineAssetKind.audio:
          await storage.discardLocalAudioAsset(item.id);
      }
    } finally {
      client?.close();
      _synchronizing = false;
    }
  }

  Future<void> _requireSyncedMetadata(String userId) async {
    final base = await storage.loadSyncBaseSnapshot(userId);
    if (base == null ||
        !normalizeNotebookSnapshot(
                NotebookSnapshot.decode(await storage.exportSnapshot()))
            .hasSameActiveContent(
                normalizeNotebookSnapshot(NotebookSnapshot.decode(base)))) {
      throw const GoogleDriveAuthFailure(
          'Há alterações pendentes. Sincronize os cadernos antes de liberar espaço.');
    }
  }
}

enum _DriveAssetType { pdf, image, audio }
