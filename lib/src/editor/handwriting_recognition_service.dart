import 'package:flutter/services.dart';
import '../model/ink_document.dart';

class HandwritingRecognitionService {
  const HandwritingRecognitionService(
      {MethodChannel channel = const MethodChannel('inksync/handwriting')})
      : _channel = channel;
  final MethodChannel _channel;
  Future<bool> isModelReady() async =>
      await _channel
          .invokeMethod<bool>('modelStatus')
          .timeout(const Duration(seconds: 15)) ??
      false;
  Future<void> downloadModel() => _channel
      .invokeMethod<void>('downloadModel')
      .timeout(const Duration(minutes: 3));
  Future<List<String>> recognize(List<InkStroke> strokes) async {
    if (strokes.isEmpty ||
        strokes.length > 1000 ||
        strokes.fold<int>(0,
                (int count, InkStroke stroke) => count + stroke.points.length) >
            100000) {
      throw const FormatException('Selecione um trecho menor de escrita.');
    }
    final List<dynamic>? candidates =
        await _channel.invokeListMethod<dynamic>('recognize', <String, Object>{
      'strokes': strokes
          .map((InkStroke stroke) => stroke.points
              .map((InkPoint point) =>
                  <String, double>{'x': point.dx, 'y': point.dy})
              .toList())
          .toList(),
    }).timeout(const Duration(seconds: 30));
    return (candidates ?? <dynamic>[])
        .whereType<String>()
        .where((String value) => value.trim().isNotEmpty)
        .toSet()
        .toList();
  }
}
