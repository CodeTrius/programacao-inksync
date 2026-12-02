import 'dart:io';

Future<void> deleteTemporaryDirectory(Directory directory) async {
  final elapsed = Stopwatch()..start();
  while (await directory.exists()) {
    try {
      await directory.delete(recursive: true);
    } on FileSystemException catch (error) {
      // Windows keeps the directory locked until the last handle closes.
      if (!Platform.isWindows ||
          error.osError?.errorCode != 32 ||
          elapsed.elapsed >= const Duration(seconds: 5)) {
        rethrow;
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }
}
