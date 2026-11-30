import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:parse_server_sdk_flutter/parse_server_sdk_flutter.dart';
import 'package:flutter/foundation.dart';

import '../storage/notebook_storage.dart';
import 'notebook_snapshot_merge.dart';

enum SyncResolution { useLocal, useCloud }

enum SyncOutcome { uploaded, downloaded, merged, upToDate, conflict }

typedef SnapshotMergeWork = ({
  NotebookSnapshot? base,
  NotebookSnapshot local,
  NotebookSnapshot original,
  List<NotebookSnapshot> remotes,
  NotebookSnapshot? own
});
typedef SnapshotMergeOutput = ({
  NotebookSnapshot snapshot,
  String source,
  bool changed,
  bool sameOwn
});

@visibleForTesting
SnapshotMergeOutput mergeSnapshotOffUi(SnapshotMergeWork work) {
  final merged = mergeNotebookSnapshotCollection(
      base: work.base, local: work.local, remotes: work.remotes);
  return (
    snapshot: merged,
    source: merged.encode(),
    changed: !work.original.hasSameActiveContent(merged),
    sameOwn: work.own?.hasSameContent(merged) ?? false
  );
}

@visibleForTesting
({String payload, int bytes}) compressSnapshotOffUi(String source) {
  final compressed = gzip.encode(utf8.encode(source));
  return (payload: base64Encode(compressed), bytes: compressed.length);
}

class SyncResult {
  const SyncResult({
    required this.outcome,
    required this.localUpdatedAt,
    this.cloudUpdatedAt,
  });

  final SyncOutcome outcome;
  final DateTime localUpdatedAt;
  final DateTime? cloudUpdatedAt;
}

class SyncFailure implements Exception {
  const SyncFailure(this.message);

  final String message;

  @override
  String toString() => message;
}

class Back4AppSyncService {
  Back4AppSyncService({
    required this.storage,
    required this.user,
  });

  static const String _className = 'InkSyncSnapshot';
  static const int _maximumEncodedPayloadLength = 12000000;
  static final RegExp _validDeviceId = RegExp(r'^[a-zA-Z0-9_-]{16,64}$');

  final NotebookStorage storage;
  final ParseUser user;

  Future<SyncResult> synchronize({SyncResolution? resolution}) async {
    final String? userId = user.objectId;
    if (userId == null) {
      throw const SyncFailure('A sessão da conta é inválida.');
    }

    final String deviceId = await _loadOrCreateDeviceId();
    final String localSource = await storage.exportSnapshot();
    final NotebookSnapshot decodedLocal = _decodeSnapshot(
      localSource,
      failureMessage: 'Os dados locais não puderam ser preparados.',
    );
    final NotebookSnapshot local = normalizeNotebookSnapshot(decodedLocal);
    final NotebookSnapshot? loadedBase = await _loadBaseSnapshot(userId);
    final NotebookSnapshot? base =
        loadedBase == null ? null : normalizeNotebookSnapshot(loadedBase);
    final NotebookSnapshot preparedLocal = normalizeNotebookSnapshot(
      base == null ? local : local.recordLocalDeletions(base),
    );

    final List<ParseObject> objects = await _findRemotes(userId);
    final List<_RemoteSnapshot> remotes = _selectRemoteSnapshots(objects);
    _RemoteSnapshot? ownRemote;
    for (final _RemoteSnapshot remote in remotes) {
      if (remote.deviceId == deviceId) {
        ownRemote = remote;
        break;
      }
    }

    final List<NotebookSnapshot> otherSnapshots = remotes
        .where((_RemoteSnapshot remote) => !identical(remote, ownRemote))
        .map((_RemoteSnapshot remote) => remote.snapshot)
        .toList();
    final work = await compute(mergeSnapshotOffUi, (
      base: base,
      local: preparedLocal,
      original: decodedLocal,
      remotes: otherSnapshots,
      own: ownRemote?.snapshot
    ));
    final NotebookSnapshot merged = work.snapshot;
    final String mergedSource = work.source;
    final bool activeContentChanged = work.changed;

    if (activeContentChanged) {
      await _importMergedSnapshot(mergedSource);
    }

    if (ownRemote != null && work.sameOwn) {
      await _saveCheckpoint(
        userId: userId,
        remoteObjectId: ownRemote.object.objectId,
        contentUpdatedAt: ownRemote.contentUpdatedAt,
        snapshot: mergedSource,
      );
      return SyncResult(
        outcome:
            activeContentChanged ? SyncOutcome.merged : SyncOutcome.upToDate,
        localUpdatedAt: merged.library.updatedAt.toUtc(),
        cloudUpdatedAt: _latestRemoteUpdate(remotes),
      );
    }

    final SyncOutcome outcome;
    if (remotes.isEmpty) {
      outcome =
          activeContentChanged ? SyncOutcome.merged : SyncOutcome.uploaded;
    } else if (activeContentChanged) {
      outcome = SyncOutcome.merged;
    } else {
      outcome = ownRemote == null ? SyncOutcome.uploaded : SyncOutcome.upToDate;
    }
    return _upload(
      userId: userId,
      deviceId: deviceId,
      snapshot: merged,
      snapshotSource: mergedSource,
      remote: ownRemote?.object,
      outcome: outcome,
      cloudUpdatedAt: _latestRemoteUpdate(remotes),
    );
  }

  Future<void> _importMergedSnapshot(String source) async {
    try {
      await storage.importSnapshot(source);
    } on FormatException {
      throw const SyncFailure('Não foi possível mesclar os cadernos.');
    } on FileSystemException {
      throw const SyncFailure(
        'Não foi possível salvar os cadernos mesclados neste aparelho.',
      );
    }
  }

  Future<List<ParseObject>> _findRemotes(String userId) async {
    final QueryBuilder<ParseObject> query = QueryBuilder<ParseObject>(
      ParseObject(_className),
    )
      ..whereEqualTo('ownerId', userId)
      ..orderByDescending('contentUpdatedAt')
      ..setLimit(100);
    final ParseResponse response = await query.query();
    if (!response.success) throw SyncFailure(_messageFor(response));
    final List<dynamic> results = response.results ?? const <dynamic>[];
    final List<ParseObject> objects = results.whereType<ParseObject>().toList();
    if (objects.length != results.length) {
      throw const SyncFailure('A resposta da nuvem é inválida.');
    }
    return objects;
  }

  List<_RemoteSnapshot> _selectRemoteSnapshots(List<ParseObject> objects) {
    final Map<String, ParseObject> newestByDevice = <String, ParseObject>{};
    for (final ParseObject object in objects) {
      final String? deviceId = _remoteDeviceId(object);
      if (deviceId != null) newestByDevice.putIfAbsent(deviceId, () => object);
    }

    final List<ParseObject> selected;
    if (newestByDevice.isNotEmpty) {
      selected = newestByDevice.values.toList()
        ..sort((ParseObject first, ParseObject second) =>
            _remoteDeviceId(first)!.compareTo(_remoteDeviceId(second)!));
    } else {
      selected =
          objects.isEmpty ? <ParseObject>[] : <ParseObject>[objects.first];
    }

    return selected.map((_decodeRemoteSnapshot)).toList();
  }

  _RemoteSnapshot _decodeRemoteSnapshot(ParseObject object) {
    final String source = _remoteSnapshotSource(object);
    final NotebookSnapshot decoded = _decodeSnapshot(
      source,
      failureMessage: 'O instantâneo da nuvem está corrompido.',
    );
    return _RemoteSnapshot(
      object: object,
      deviceId: _remoteDeviceId(object),
      contentUpdatedAt: _contentUpdatedAt(object),
      snapshot: normalizeNotebookSnapshot(decoded),
    );
  }

  Future<SyncResult> _upload({
    required String userId,
    required String deviceId,
    required NotebookSnapshot snapshot,
    required String snapshotSource,
    required SyncOutcome outcome,
    ParseObject? remote,
    DateTime? cloudUpdatedAt,
  }) async {
    final compressed = await compute(compressSnapshotOffUi, snapshotSource);
    final String payload = compressed.payload;
    if (payload.length > _maximumEncodedPayloadLength) {
      throw const SyncFailure(
        'Os cadernos ultrapassaram o limite desta versão de sincronização.',
      );
    }

    final DateTime contentUpdatedAt = snapshot.library.updatedAt.toUtc();
    final ParseObject object = remote ?? ParseObject(_className);
    object
      ..set<String>('ownerId', userId)
      ..set<ParseUser>('owner', user)
      ..set<String>('deviceId', deviceId)
      ..set<int>('formatVersion', 1)
      ..set<String>('payloadEncoding', 'gzip+base64')
      ..set<int>('payloadBytes', compressed.bytes)
      ..set<String>('payload', payload)
      ..set<DateTime>('contentUpdatedAt', contentUpdatedAt)
      ..setACL<ParseACL>(ParseACL(owner: user));

    final ParseResponse response = await object.save();
    if (!response.success) throw SyncFailure(_messageFor(response));
    await _saveCheckpoint(
      userId: userId,
      remoteObjectId: object.objectId,
      contentUpdatedAt: contentUpdatedAt,
      snapshot: snapshotSource,
    );
    return SyncResult(
      outcome: outcome,
      localUpdatedAt: contentUpdatedAt,
      cloudUpdatedAt:
          cloudUpdatedAt == null || cloudUpdatedAt.isBefore(contentUpdatedAt)
              ? contentUpdatedAt
              : cloudUpdatedAt,
    );
  }

  String _remoteSnapshotSource(ParseObject remote) {
    final String? payload = remote.get<String>('payload');
    final int? formatVersion = remote.get<int>('formatVersion');
    if (payload == null || formatVersion != 1) {
      throw const SyncFailure('O instantâneo da nuvem é incompatível.');
    }
    try {
      final List<int> compressed = base64Decode(payload);
      return utf8.decode(gzip.decode(compressed));
    } on FormatException {
      throw const SyncFailure('O instantâneo da nuvem está corrompido.');
    }
  }

  NotebookSnapshot _decodeSnapshot(
    String source, {
    required String failureMessage,
  }) {
    try {
      return NotebookSnapshot.decode(source);
    } on FormatException {
      throw SyncFailure(failureMessage);
    }
  }

  Future<NotebookSnapshot?> _loadBaseSnapshot(String userId) async {
    final String? source = await storage.loadSyncBaseSnapshot(userId);
    if (source == null) return null;
    try {
      return NotebookSnapshot.decode(source);
    } on FormatException {
      return null;
    }
  }

  Future<String> _loadOrCreateDeviceId() async {
    final String? existing = await storage.loadSyncDeviceId();
    if (existing != null && _validDeviceId.hasMatch(existing)) return existing;

    final Random random = Random.secure();
    final List<int> bytes = List<int>.generate(
      18,
      (_) => random.nextInt(256),
    );
    final String deviceId = base64UrlEncode(bytes).replaceAll('=', '');
    await storage.saveSyncDeviceId(deviceId);
    return deviceId;
  }

  String? _remoteDeviceId(ParseObject remote) {
    final String? value = remote.get<String>('deviceId')?.trim();
    return value == null || value.isEmpty ? null : value;
  }

  DateTime _contentUpdatedAt(ParseObject remote) {
    final Object? value = remote.get<dynamic>('contentUpdatedAt');
    if (value is DateTime) return value.toUtc();
    if (value is String) {
      final DateTime? parsed = DateTime.tryParse(value);
      if (parsed != null) return parsed.toUtc();
    }
    throw const SyncFailure('A data do instantâneo da nuvem é inválida.');
  }

  DateTime? _latestRemoteUpdate(List<_RemoteSnapshot> remotes) {
    DateTime? latest;
    for (final _RemoteSnapshot remote in remotes) {
      if (latest == null || latest.isBefore(remote.contentUpdatedAt)) {
        latest = remote.contentUpdatedAt;
      }
    }
    return latest;
  }

  Future<void> _saveCheckpoint({
    required String userId,
    required String? remoteObjectId,
    required DateTime contentUpdatedAt,
    required String snapshot,
  }) async {
    await storage.saveSyncBaseSnapshot(userId, snapshot);
    await storage.saveSyncState(userId, <String, Object?>{
      'remoteObjectId': remoteObjectId,
      'lastSyncedContentUpdatedAt': contentUpdatedAt.toUtc().toIso8601String(),
      'syncedAt': DateTime.now().toUtc().toIso8601String(),
    });
  }

  String _messageFor(ParseResponse response) {
    if (response.error?.code == 100) {
      return 'Sem conexão com a internet. Os dados continuam salvos localmente.';
    }
    if (response.error?.code == 209) {
      return 'Sua sessão expirou. Feche, abra o aplicativo e entre novamente.';
    }
    return response.error?.message ??
        'Não foi possível sincronizar com o Back4App.';
  }
}

class _RemoteSnapshot {
  const _RemoteSnapshot({
    required this.object,
    required this.deviceId,
    required this.contentUpdatedAt,
    required this.snapshot,
  });

  final ParseObject object;
  final String? deviceId;
  final DateTime contentUpdatedAt;
  final NotebookSnapshot snapshot;
}
