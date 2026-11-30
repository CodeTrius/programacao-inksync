import 'dart:async';
import 'dart:io';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/widgets.dart';
import 'package:record/record.dart';
import '../model/workspace_record.dart';
import '../storage/notebook_storage.dart';

abstract class NoteRecorder {
  Future<bool> hasPermission();
  Future<void> start(String path);
  Future<String?> stop();
  Future<void> dispose();
}

class DeviceNoteRecorder implements NoteRecorder {
  final AudioRecorder _recorder = AudioRecorder();
  @override
  Future<bool> hasPermission() => _recorder.hasPermission();
  @override
  Future<void> start(String path) => _recorder.start(
      const RecordConfig(
          encoder: AudioEncoder.aacLc,
          bitRate: 64000,
          sampleRate: 44100,
          numChannels: 1),
      path: path);
  @override
  Future<String?> stop() => _recorder.stop();
  @override
  Future<void> dispose() => _recorder.dispose();
}

/// Records only after an explicit action. Pausing the app stops and saves it.
class NoteAudioSession extends ChangeNotifier with WidgetsBindingObserver {
  NoteAudioSession(
      {required this.storage,
      required this.onSaved,
      NoteRecorder Function()? recorderFactory})
      : _factory = recorderFactory ?? DeviceNoteRecorder.new {
    WidgetsBinding.instance.addObserver(this);
  }
  final NotebookStorage storage;
  final VoidCallback onSaved;
  final NoteRecorder Function() _factory;
  NoteRecorder? _recorder;
  final Stopwatch _clock = Stopwatch();
  Timer? _timer;
  Future<bool>? _stopping;
  Future<void> _checkpoints = Future<void>.value();
  WorkspaceRecord? _record;
  final List<Map<String, Object?>> _markers = [];
  bool recording = false, busy = false, _disposed = false, _finalized = false;
  bool _backgrounded = false;
  String? error;
  Duration get elapsed => _clock.elapsed;
  bool get pending => _record != null;
  void clearError() {
    error = null;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> start(String notebookId, String pageId, String title) async {
    if (busy || pending) return;
    busy = true;
    error = null;
    _notify();
    try {
      _recorder ??= _factory();
      if (!await _recorder!.hasPermission()) {
        throw const FileSystemException(
            'Permissão de microfone não concedida.');
      }
      final id = WorkspaceRecord.newId('audio');
      final file = await storage.audioAssetFile(id);
      _record = WorkspaceRecord(
          id: id,
          kind: 'audio',
          title: title,
          notebookId: notebookId,
          pageId: pageId,
          updatedAt: DateTime.now().toUtc(),
          data: {
            'assetId': id,
            'ready': false,
            'durationMs': 0,
            'markers': <Object>[]
          });
      // Persist the recovery entry before starting, never publish partial media.
      await storage.saveResource(_record!);
      await _recorder!.start(file.path);
      _markers.clear();
      _finalized = false;
      _clock
        ..reset()
        ..start();
      recording = true;
      _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
        _notify();
        if (timer.tick % 5 == 0) _checkpoint();
      });
      onSaved();
    } catch (e) {
      error = 'Não foi possível gravar. Confira o microfone e a permissão.';
      if (_record != null) {
        try {
          await storage.saveResource(_record!.copyWith(deleted: true));
          _record = null;
        } catch (_) {}
      }
    } finally {
      busy = false;
      _notify();
    }
    if (_backgrounded && recording) await stop();
  }

  void mark(
      {required String notebookId,
      required String pageId,
      required String label,
      String? strokeId,
      double x = 0,
      double y = 0}) {
    if (!recording || _markers.length >= 3000) return;
    // Automatic marks at most once every two seconds; explicit marks always work.
    if (strokeId != null &&
        _markers.isNotEmpty &&
        elapsed.inMilliseconds - (_markers.last['ms'] as int) < 2000) {
      return;
    }
    _markers.add({
      'ms': elapsed.inMilliseconds,
      'notebookId': notebookId,
      'pageId': pageId,
      'label': label,
      'strokeId': strokeId,
      'x': x,
      'y': y
    });
    _notify();
  }

  void _checkpoint() {
    final record = _record;
    if (record == null || !recording) return;
    final checkpoint = record.copyWith(data: {
      ...record.data,
      'durationMs': elapsed.inMilliseconds,
      'markers': List.of(_markers)
    });
    _checkpoints = _checkpoints
        .then((_) => storage.saveResource(checkpoint))
        .catchError((Object _) {
      // A failed checkpoint must not interrupt the microphone. Final save retries.
    });
  }

  Future<bool> stop() =>
      _stopping ??= _stop().whenComplete(() => _stopping = null);
  Future<bool> _stop() async {
    if (!pending) return !busy;
    if (busy) return false;
    busy = true;
    error = null;
    _notify();
    try {
      if (!_finalized) {
        await _recorder?.stop();
        recording = false;
        _clock.stop();
        _timer?.cancel();
        _finalized = true;
      }
      await _checkpoints;
      final file =
          await storage.findAudioAsset(_record!.data['assetId'] as String);
      if (file == null || await file.length() == 0) {
        throw const FileSystemException('Áudio vazio.');
      }
      await storage.saveResource(_record!.copyWith(data: {
        ..._record!.data,
        'ready': true,
        'durationMs': elapsed.inMilliseconds,
        'markers': List.of(_markers)
      }));
      _record = null;
      onSaved();
      return true;
    } catch (_) {
      error =
          'Não foi possível concluir o áudio. O arquivo foi mantido; tente salvar novamente.';
      return false;
    } finally {
      busy = false;
      _notify();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _backgrounded = state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached;
    if (_backgrounded && pending && !busy) unawaited(stop());
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _clock.stop();
    final recorder = _recorder;
    if (recorder != null) {
      unawaited(() async {
        try {
          if (recording) await recorder.stop();
        } catch (_) {}
        await recorder.dispose();
      }());
    }
    super.dispose();
  }
}

class NoteAudioPlayer {
  AudioPlayer? _player;
  Future<void> play(File file, {Duration position = Duration.zero}) async {
    _player ??= AudioPlayer();
    await _player!.stop();
    await _player!.play(DeviceFileSource(file.path), position: position);
  }

  Future<void> stop() async => _player?.stop();
  Future<Duration?> inspect(File file) async {
    _player ??= AudioPlayer();
    await _player!.stop();
    await _player!.setSource(DeviceFileSource(file.path));
    return _player!.getDuration();
  }

  Future<void> dispose() async => _player?.dispose();
}

String audioTime(int milliseconds) {
  final seconds = milliseconds ~/ 1000;
  return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}
