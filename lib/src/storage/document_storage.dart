import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../model/ink_document.dart';

class DocumentStorage {
  static const String _folderName = 'InkSync';
  static const String _fileName = 'first-page.ink.json';

  Future<File> _documentFile() async {
    final Directory documents = await getApplicationDocumentsDirectory();
    final Directory folder = Directory('${documents.path}/$_folderName');
    if (!await folder.exists()) {
      await folder.create(recursive: true);
    }
    return File('${folder.path}/$_fileName');
  }

  Future<InkDocument> load() async {
    final File file = await _documentFile();
    if (!await file.exists()) {
      return InkDocument.empty();
    }
    return InkDocument.decode(await file.readAsString());
  }

  Future<void> save(InkDocument document) async {
    final File destination = await _documentFile();
    final File temporary = File('${destination.path}.tmp');
    await temporary.writeAsString(document.encode(), flush: true);
    if (await destination.exists()) {
      await destination.delete();
    }
    await temporary.rename(destination.path);
  }
}
