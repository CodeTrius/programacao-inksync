import 'dart:convert';
import 'dart:io';

Future<void> main(List<String> arguments) async {
  if (arguments.length != 3) {
    stderr.writeln(
      'Uso: dart run tool/recover_orphan_page.dart '
      '<diretorio-InkSync> <page-id> <diretorio-recuperacao>',
    );
    exitCode = 64;
    return;
  }

  final Directory root = Directory(arguments[0]);
  final String pageId = arguments[1];
  final Directory recoveryDirectory = Directory(arguments[2]);
  final File libraryFile = File('${root.path}/library.json');
  final File pageFile = File('${root.path}/pages/$pageId.ink.json');

  if (!await libraryFile.exists() || !await pageFile.exists()) {
    throw StateError('A biblioteca ou a página de recuperação não existe.');
  }

  final Map<String, Object?> library = _object(
    jsonDecode(await libraryFile.readAsString()),
  );
  final Map<String, Object?> page = _object(
    jsonDecode(await pageFile.readAsString()),
  );
  if (page['id'] != pageId) {
    throw StateError('O identificador dentro do arquivo da página é inválido.');
  }

  for (final FileSystemEntity entity in root.listSync()) {
    if (entity is! File ||
        !entity.path.contains('sync-base-') ||
        !entity.path.endsWith('.json')) {
      continue;
    }
    final Map<String, Object?> snapshot = _object(
      jsonDecode(await entity.readAsString()),
    );
    final Object? deletedValue = snapshot['deleted'];
    if (deletedValue is Map) {
      final Map<String, Object?> deleted = _object(deletedValue);
      final Object? deletedPages = deleted['pages'];
      if (deletedPages is List && deletedPages.contains(pageId)) {
        throw StateError(
            'A página está marcada como excluída; recuperação abortada.');
      }
    }
  }

  final List<Object?> notebooks = _list(library['notebooks']);
  final Map<String, Object?>? personal = _findNotebook(
    notebooks,
    'notebook-personal',
  );
  final Map<String, Object?> notebook = personal ??
      (notebooks.length == 1
          ? _object(notebooks.single)
          : throw StateError(
              'Não foi possível determinar o caderno de destino.'));
  final int notebookIndex = notebooks.indexWhere(
    (Object? value) => _object(value)['id'] == notebook['id'],
  );
  final List<Object?> pages = _list(notebook['pages']);
  if (pages.any((Object? value) => _object(value)['id'] == pageId)) {
    stdout.writeln('A página já está ativa; nenhuma alteração foi necessária.');
    return;
  }

  final Match? idMatch = RegExp(r'^page-(\d+)-').firstMatch(pageId);
  if (idMatch == null) {
    throw StateError('Não foi possível recuperar a data de criação da página.');
  }
  final DateTime createdAt = DateTime.fromMicrosecondsSinceEpoch(
    int.parse(idMatch.group(1)!),
    isUtc: true,
  );
  final DateTime updatedAt =
      DateTime.parse(page['updatedAt']! as String).toUtc();

  pages.add(<String, Object?>{
    'id': pageId,
    'title': page['title']! as String,
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
  });
  pages.sort((Object? first, Object? second) {
    final Map<String, Object?> firstPage = _object(first);
    final Map<String, Object?> secondPage = _object(second);
    final int byCreation = DateTime.parse(firstPage['createdAt']! as String)
        .toUtc()
        .compareTo(DateTime.parse(secondPage['createdAt']! as String).toUtc());
    if (byCreation != 0) return byCreation;
    return (firstPage['id']! as String).compareTo(secondPage['id']! as String);
  });

  final int recoveredIndex = pages.indexWhere(
    (Object? value) => _object(value)['id'] == pageId,
  );
  final String recoveredTitle = 'Página ${recoveredIndex + 1}';
  final Map<String, Object?> recoveredSummary = _object(
    pages[recoveredIndex],
  );
  recoveredSummary['title'] = recoveredTitle;
  pages[recoveredIndex] = recoveredSummary;
  page['title'] = recoveredTitle;

  final DateTime now = DateTime.now().toUtc();
  notebook
    ..['pages'] = pages
    ..['updatedAt'] = now.toIso8601String();
  notebooks[notebookIndex] = notebook;
  library
    ..['notebooks'] = notebooks
    ..['updatedAt'] = now.toIso8601String();

  await recoveryDirectory.create(recursive: true);
  await _copyIfAbsent(
    libraryFile,
    '${recoveryDirectory.path}/library-before.json',
  );
  await _copyIfAbsent(
    pageFile,
    '${recoveryDirectory.path}/$pageId-before.ink.json',
  );
  await _writeAtomically(pageFile, jsonEncode(page));
  await _writeAtomically(libraryFile, jsonEncode(library));

  stdout.writeln(
    'Página $pageId recuperada como $recoveredTitle com '
    '${_list(page['strokes']).length} traços.',
  );
}

Map<String, Object?>? _findNotebook(List<Object?> notebooks, String id) {
  for (final Object? value in notebooks) {
    final Map<String, Object?> notebook = _object(value);
    if (notebook['id'] == id) return notebook;
  }
  return null;
}

Map<String, Object?> _object(Object? value) =>
    Map<String, Object?>.from(value! as Map);

List<Object?> _list(Object? value) => List<Object?>.from(value! as List);

Future<void> _writeAtomically(File destination, String contents) async {
  final File temporary = File('${destination.path}.recovery.tmp');
  await temporary.writeAsString(contents, flush: true);
  if (await destination.exists()) await destination.delete();
  await temporary.rename(destination.path);
}

Future<void> _copyIfAbsent(File source, String destinationPath) async {
  final File destination = File(destinationPath);
  if (!await destination.exists()) await source.copy(destinationPath);
}
