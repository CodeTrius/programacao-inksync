import 'dart:async';
import '../storage/notebook_storage.dart';

/// Debounced, device-only reading positions. Never saves ink or cloud data.
class ReadingPosition {
  ReadingPosition(this.storage, this.key);
  final NotebookStorage storage;
  final String key;
  Timer? _timer;
  Map<String, Object?>? _pending;
  Future<Map<String, Object?>> load() async {
    try {
      return await storage.loadDeviceState('view:$key');
    } catch (_) {
      return {};
    }
  }

  void update(Map<String, Object?> value) {
    _pending = value;
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 500), flush);
  }

  Future<void> flush() async {
    _timer?.cancel();
    final value = _pending;
    _pending = null;
    if (value == null) return;
    try {
      await storage.saveDeviceState('view:$key', value);
    } catch (_) {/* Preferences never interrupt editing. */}
  }

  void dispose() {
    unawaited(flush());
  }

  static double number(Map<String, Object?> data, String key, double fallback,
      double minimum, double maximum) {
    final value = data[key];
    return value is num && value.isFinite
        ? value.toDouble().clamp(minimum, maximum)
        : fallback;
  }
}
