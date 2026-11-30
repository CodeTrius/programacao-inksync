import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../model/favorite_pen.dart';

abstract interface class FavoritePenPersistence {
  Future<String?> read();
  Future<void> write(String contents);
}

class FileFavoritePenPersistence implements FavoritePenPersistence {
  FileFavoritePenPersistence({Future<Directory> Function()? directoryProvider})
      : _directoryProvider =
            directoryProvider ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _directoryProvider;

  Future<File> _file() async {
    final Directory directory = await _directoryProvider();
    return File('${directory.path}/inksync-pen-favorites.json');
  }

  @override
  Future<String?> read() async {
    final File file = await _file();
    return await file.exists() ? file.readAsString() : null;
  }

  @override
  Future<void> write(String contents) async {
    final File file = await _file();
    await file.parent.create(recursive: true);
    final File temporary = File('${file.path}.tmp');
    await temporary.writeAsString(contents, flush: true);
    await temporary.rename(file.path);
  }
}

class FavoritePenStore extends ChangeNotifier {
  FavoritePenStore({FavoritePenPersistence? persistence})
      : _persistence = persistence ?? FileFavoritePenPersistence();

  // One store keeps editors, continuous pages and study panes in agreement.
  static final FavoritePenStore shared = FavoritePenStore();

  final FavoritePenPersistence _persistence;
  List<FavoritePen> _pens = FavoritePen.defaults;
  Future<void>? _loading;
  Future<void> _writeTail = Future<void>.value();
  bool _loaded = false;
  bool _disposed = false;

  List<FavoritePen> get pens => _pens;

  Future<void> load() {
    if (_loaded) return Future<void>.value();
    return _loading ??= _read().whenComplete(() => _loading = null);
  }

  Future<void> _read() async {
    final String? contents = await _persistence.read();
    List<dynamic> entries = const <dynamic>[];
    if (contents != null) {
      try {
        final dynamic decoded = jsonDecode(contents);
        if (decoded is Map<String, dynamic> &&
            decoded['version'] == 1 &&
            decoded['pens'] is List) {
          entries = decoded['pens'] as List<dynamic>;
        }
      } on FormatException {
        // A damaged preference file must never prevent opening notebooks.
      }
    }
    _pens = List<FavoritePen>.unmodifiable(List<FavoritePen>.generate(
      FavoritePen.defaults.length,
      (int index) =>
          (index < entries.length
              ? FavoritePen.tryParse(entries[index])
              : null) ??
          FavoritePen.defaults[index],
    ));
    _loaded = true;
    if (!_disposed) notifyListeners();
  }

  Future<void> replace(int index, FavoritePen pen) {
    RangeError.checkValidIndex(index, _pens);
    if (!pen.isValid) throw ArgumentError.value(pen, 'pen');
    final Future<void> operation = _writeTail.then((_) async {
      // Wait for initial loading so it cannot overwrite a newly edited slot.
      await load();
      final List<FavoritePen> next = List<FavoritePen>.of(_pens);
      next[index] = pen;
      await _persistence.write(jsonEncode(<String, Object>{
        'version': 1,
        'pens': next.map((FavoritePen value) => value.toJson()).toList(),
      }));
      _pens = List<FavoritePen>.unmodifiable(next);
      if (!_disposed) notifyListeners();
    });
    // Report a failed save to its caller, without blocking subsequent retries.
    _writeTail =
        operation.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return operation;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
