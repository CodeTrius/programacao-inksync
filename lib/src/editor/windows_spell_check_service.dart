import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

class WindowsSpellCheckService implements SpellCheckService {
  WindowsSpellCheckService({
    this.idleDelay = const Duration(milliseconds: 550),
  });

  final Duration idleDelay;
  Timer? _timer;
  Completer<List<SuggestionSpan>?>? _pending;
  String? _requestedText;
  bool _disposed = false;

  static const MethodChannel _channel = MethodChannel('inksync/spell_check');

  @override
  Future<List<SuggestionSpan>?> fetchSpellCheckSuggestions(
    Locale locale,
    String text,
  ) {
    cancel();
    if (_disposed || text.trim().isEmpty) {
      return Future<List<SuggestionSpan>?>.value(null);
    }
    final request = Completer<List<SuggestionSpan>?>();
    _pending = request;
    _requestedText = text;
    _timer = Timer(idleDelay, () async {
      _timer = null;
      final suggestions = await _check(locale, text);
      // A later keystroke, block switch or disposal makes this result obsolete.
      if (!request.isCompleted) {
        request.complete(suggestions);
      }
      if (identical(_pending, request)) _pending = null;
    });
    return request.future;
  }

  void cancel() {
    _timer?.cancel();
    _timer = null;
    final request = _pending;
    _pending = null;
    _requestedText = null;
    if (request != null && !request.isCompleted) request.complete(null);
  }

  // Undo, sync or a rejected overlap can replace text without a keyboard event.
  void updateText(String text) {
    if (_requestedText != null && _requestedText != text) cancel();
  }

  void dispose() {
    _disposed = true;
    cancel();
  }

  Future<List<SuggestionSpan>?> _check(Locale locale, String text) async {
    try {
      final List<Object?>? response = await _channel.invokeListMethod<Object?>(
        'check',
        <String, Object>{
          'locale': locale.toLanguageTag(),
          'text': text,
        },
      );
      if (response == null) return null;
      return response.whereType<Map<Object?, Object?>>().map(
        (Map<Object?, Object?> item) {
          final int start = item['start'] as int? ?? 0;
          final int end = item['end'] as int? ?? start;
          final List<String> suggestions =
              (item['suggestions'] as List<Object?>? ?? const <Object?>[])
                  .whereType<String>()
                  .toList(growable: false);
          return SuggestionSpan(
            TextRange(
              start: start.clamp(0, text.length),
              end: end.clamp(0, text.length),
            ),
            suggestions,
          );
        },
      ).toList(growable: false);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}
