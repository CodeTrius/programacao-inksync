import 'dart:io';
import 'dart:typed_data';

import 'package:pasteboard/pasteboard.dart';

typedef ClipboardBytesLoader = Future<Uint8List?> Function();
typedef ClipboardFilesLoader = Future<List<String>> Function();

class ClipboardImageData {
  const ClipboardImageData({required this.bytes, required this.sourceName});

  final Uint8List bytes;
  final String sourceName;
}

class ClipboardImageReadException implements Exception {
  const ClipboardImageReadException();
}

class ClipboardImageReader {
  const ClipboardImageReader({
    ClipboardBytesLoader? imageLoader,
    ClipboardFilesLoader? filesLoader,
  })  : _imageLoader = imageLoader,
        _filesLoader = filesLoader;

  static const Set<String> _imageExtensions = <String>{
    'bmp',
    'gif',
    'jpeg',
    'jpg',
    'png',
    'tif',
    'tiff',
    'webp',
  };

  final ClipboardBytesLoader? _imageLoader;
  final ClipboardFilesLoader? _filesLoader;

  Future<ClipboardImageData?> read() async {
    Object? imageError;
    try {
      final Uint8List? bytes = await (_imageLoader?.call() ?? Pasteboard.image);
      if (bytes != null && bytes.isNotEmpty) {
        return ClipboardImageData(
          bytes: bytes,
          sourceName:
              'Imagem colada ${DateTime.now().millisecondsSinceEpoch}.png',
        );
      }
    } catch (error) {
      imageError = error;
    }

    Object? filesError;
    try {
      final List<String> paths =
          await (_filesLoader?.call() ?? Pasteboard.files());
      for (final String path in paths) {
        final File file = _fileFromClipboardPath(path);
        final String extension = _extensionOf(file.path);
        if (!_imageExtensions.contains(extension) || !await file.exists()) {
          continue;
        }
        final Uint8List bytes = await file.readAsBytes();
        if (bytes.isEmpty) continue;
        return ClipboardImageData(
          bytes: bytes,
          sourceName: file.uri.pathSegments.isEmpty
              ? 'Imagem colada.$extension'
              : file.uri.pathSegments.last,
        );
      }
    } catch (error) {
      filesError = error;
    }

    if (imageError != null && filesError != null) {
      throw const ClipboardImageReadException();
    }
    return null;
  }

  static File _fileFromClipboardPath(String value) {
    final Uri? uri = Uri.tryParse(value);
    if (uri != null && uri.scheme == 'file') return File.fromUri(uri);
    return File(value);
  }

  static String _extensionOf(String path) {
    final int separator = path.lastIndexOf('.');
    if (separator < 0 || separator == path.length - 1) return '';
    return path.substring(separator + 1).toLowerCase();
  }
}
