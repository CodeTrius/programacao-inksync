import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

enum EditorDock { bottom, top, left, right }

/// Device preferences, intentionally excluded from notebook synchronization.
class AndroidEditorPreferences extends ChangeNotifier {
  AndroidEditorPreferences({Future<Directory> Function()? directoryProvider})
      : _directoryProvider =
            directoryProvider ?? getApplicationSupportDirectory;

  static final AndroidEditorPreferences shared = AndroidEditorPreferences();
  final Future<Directory> Function() _directoryProvider;
  EditorDock dock = EditorDock.bottom;
  bool historyGestures = true;
  Future<void>? _loading;
  Future<void> _tail = Future<void>.value();
  bool _loaded = false;
  bool _disposed = false;

  Future<File> _file() async =>
      File('${(await _directoryProvider()).path}/inksync-android-editor.json');

  Future<void> load() => _loaded
      ? Future<void>.value()
      : _loading ??= _read().whenComplete(() => _loading = null);

  Future<void> _read() async {
    final File file = await _file();
    if (await file.exists()) {
      try {
        final dynamic data = jsonDecode(await file.readAsString());
        if (data is Map<String, dynamic> && data['version'] == 1) {
          dock = EditorDock.values.firstWhere(
              (value) => value.name == data['dock'],
              orElse: () => EditorDock.bottom);
          historyGestures = data['historyGestures'] is bool
              ? data['historyGestures'] as bool
              : true;
        }
      } on FormatException {
        // Invalid preferences do not prevent editing a notebook.
      }
    }
    _loaded = true;
    if (!_disposed) notifyListeners();
  }

  Future<void> update({EditorDock? dock, bool? historyGestures}) {
    final Future<void> operation = _tail.then((_) async {
      await load();
      final EditorDock nextDock = dock ?? this.dock;
      final bool nextGestures = historyGestures ?? this.historyGestures;
      final File file = await _file();
      await file.parent.create(recursive: true);
      final File temporary = File('${file.path}.tmp');
      await temporary.writeAsString(
          jsonEncode(<String, Object>{
            'version': 1,
            'dock': nextDock.name,
            'historyGestures': nextGestures,
          }),
          flush: true);
      await temporary.rename(file.path);
      this.dock = nextDock;
      this.historyGestures = nextGestures;
      if (!_disposed) notifyListeners();
    });
    _tail = operation.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return operation;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
