import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:inksync/src/model/notebook_library.dart';
import 'package:inksync/src/storage/notebook_storage.dart';
import 'package:inksync/src/sync/notebook_snapshot_merge.dart';

void main() {
  test('excluir pasta preserva páginas, reinício e páginas criadas offline',
      () async {
    final dir = await Directory.systemTemp.createTemp('inksync-folder-delete-');
    try {
      final local = NotebookStorage(
          documentsDirectoryProvider: () async =>
              Directory('${dir.path}/local'));
      final remote = NotebookStorage(
          documentsDirectoryProvider: () async =>
              Directory('${dir.path}/remote'));
      final notebook = (await local.loadLibrary()).notebooks.single;
      final folder = await local.createFolder(notebook.id, 'Estudos');
      final page = await local.createPage(notebook.id, folderId: folder.id);
      final original = (await local.loadPage(page.id)).encode();
      final before = await local.exportSnapshot();
      await remote.importSnapshot(before);
      final offline = await remote.createPage(notebook.id, folderId: folder.id);
      await remote.renameFolder(
          notebook.id, folder.id, 'Nome antigo alterado offline');
      await local.deleteFolder(notebook.id, folder.id);
      final reopened = NotebookStorage(
          documentsDirectoryProvider: () async =>
              Directory('${dir.path}/local'));
      final library = await reopened.loadLibrary();
      expect(library.notebooks.single.folders, isEmpty);
      expect(
          library.notebooks.single.pages
              .firstWhere((p) => p.id == page.id)
              .folderId,
          isNull);
      expect((await reopened.loadPage(page.id)).encode(), original);
      final deleted = NotebookSnapshot.decode(await reopened.exportSnapshot());
      final stale = NotebookSnapshot.decode(await remote.exportSnapshot());
      for (final reversed in [false, true]) {
        final merged = mergeNotebookSnapshots(
          base: NotebookSnapshot.decode(before),
          local: reversed ? stale : deleted,
          cloud: reversed ? deleted : stale,
        );
        final after = NotebookSnapshot.decode(merged.encode());
        final n = after.library.notebooks.single;
        expect(n.folders, isEmpty);
        expect(n.deletedFolderIds, contains(folder.id));
        expect(n.pages.map((p) => p.id), containsAll([page.id, offline.id]));
        expect(n.pages.every((p) => p.folderId == null), isTrue);
        expect(after.pages[page.id]!.strokes, deleted.pages[page.id]!.strokes);
        final again = mergeNotebookSnapshots(local: after, cloud: stale);
        expect(again.library.notebooks.single.folders, isEmpty);
        expect(again.library.notebooks.single.pages.map((p) => p.id),
            contains(offline.id));
      }
      // A stale incoming library cannot discard the local deletion marker.
      await reopened.importSnapshot(before);
      expect((await reopened.loadLibrary()).notebooks.single.folders, isEmpty);
      final newFolder = await reopened.createFolder(notebook.id, 'Estudos');
      expect(newFolder.id, isNot(folder.id));
      expect((await reopened.loadLibrary()).notebooks.single.folders,
          hasLength(1));
      final legacy = notebook.toJson()..remove('deletedFolderIds');
      expect(InkNotebook.fromJson(legacy).deletedFolderIds, isEmpty);
    } finally {
      await dir.delete(recursive: true);
    }
  });
}
