import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inksync/src/library/notebook_library_screen.dart';
import 'package:inksync/src/model/ink_document.dart';
import 'package:inksync/src/model/notebook_library.dart';
import 'package:inksync/src/storage/notebook_storage.dart';
import 'package:inksync/src/sync/back4app_sync_service.dart';
import 'package:inksync/src/sync/notebook_snapshot_merge.dart';

void main() {
  testWidgets(
      'grade aberta mostra conteúdo e páginas importadas mesmo com a mesma data',
      (tester) async {
    final data = (await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('inksync-preview-');
      final storage =
          NotebookStorage(documentsDirectoryProvider: () async => dir);
      final library = await storage.loadLibrary();
      return (dir, storage, library.notebooks.single);
    }))!;
    final (dir, storage, notebook) = data;
    final page = notebook.pages.single;
    InkDocument withImage(double x) => InkDocument(
            id: page.id,
            title: page.title,
            updatedAt: page.updatedAt,
            strokes: const [],
            imageBlocks: [
              InkImageBlock(
                  id: 'photo',
                  assetId: 'test-preview-asset',
                  sourceName: 'Foto',
                  dx: x,
                  dy: 30,
                  width: 180,
                  height: 120)
            ]);
    Finder atPosition(double x) => find.byWidgetPredicate((w) =>
        w is Positioned &&
        w.width == 180 &&
        w.height == 120 &&
        w.left == x &&
        w.top == 30);
    Future<void> until(bool Function() ready) async {
      for (var i = 0; i < 200 && !ready(); i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 15)));
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(ready(), isTrue);
    }

    await tester.binding.setSurfaceSize(const Size(1050, 750));
    try {
      await tester.runAsync(() => storage.savePage(notebook.id, withImage(50)));
      await tester.pumpWidget(MaterialApp(
          home: NotebookScreen(
              storage: storage,
              notebookId: notebook.id,
              onLocalChanged: () {},
              onAutoSync: () async => SyncOutcome.upToDate)));
      await until(() => atPosition(50).evaluate().isNotEmpty);
      final extra = InkDocument(
          id: 'remote-page',
          title: 'Página recebida',
          updatedAt: page.updatedAt,
          strokes: const []);
      final source = NotebookSnapshot(
          library: InkLibrary(updatedAt: notebook.updatedAt, notebooks: [
            notebook.copyWith(pages: [
              page,
              InkPageSummary(
                  id: extra.id,
                  title: extra.title,
                  createdAt: extra.updatedAt,
                  updatedAt: extra.updatedAt)
            ])
          ]),
          pages: {page.id: withImage(240), extra.id: extra}).encode();
      // Import from another sync caller, without refreshing or remounting the screen.
      await tester.runAsync(() => storage.importSnapshot(source));
      await until(() =>
          atPosition(240).evaluate().isNotEmpty &&
          find.text(extra.title).evaluate().isNotEmpty);
      expect(atPosition(50), findsNothing);
      // A subsequent local write also updates only its own mounted thumbnail.
      await tester
          .runAsync(() => storage.savePage(notebook.id, withImage(310)));
      await until(() => atPosition(310).evaluate().isNotEmpty);
      expect(atPosition(240), findsNothing);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox());
      await tester.binding.setSurfaceSize(null);
      // On Windows the last thumbnail's file lookup can outlive the widget.
      for (var i = 0; i < 10; i++) {
        await tester.pump();
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 40)));
        final cleaned = await tester.runAsync(() async {
          try {
            if (await dir.exists()) await dir.delete(recursive: true);
            return true;
          } on FileSystemException {
            if (i == 9) rethrow;
            return false;
          }
        });
        if (cleaned == true) break;
      }
    }
  });
}
