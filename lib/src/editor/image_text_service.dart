import 'package:flutter/services.dart';

class ImageTextService {
  const ImageTextService(
      {MethodChannel channel = const MethodChannel('inksync/image_text')})
      : _channel = channel;
  final MethodChannel _channel;
  Future<String> recognize(String path) async {
    final result = await _channel.invokeMethod<String>(
        'recognize', {'path': path}).timeout(const Duration(seconds: 60));
    return result?.trim() ?? '';
  }
}
