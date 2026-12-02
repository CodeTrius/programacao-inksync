import 'support/temporary_directory.dart';
import 'dart:io';
import 'dart:convert';
import 'package:flutter/gestures.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inksync/src/editor/ink_canvas.dart';
import 'package:inksync/src/editor/ink_controller.dart';
import 'package:inksync/src/editor/editor_toolbar.dart';
import 'package:inksync/src/editor/notebook_ink_editor_screen.dart';
import 'package:inksync/src/editor/continuous_notebook_editor_screen.dart';
import 'package:inksync/src/model/ink_document.dart';
import 'package:inksync/src/model/notebook_library.dart';
import 'package:inksync/src/sync/notebook_snapshot_merge.dart';
import 'package:inksync/src/storage/notebook_storage.dart';
import 'package:inksync/src/sync/back4app_sync_service.dart';

class CountPainter extends InkCanvasPainter {
  CountPainter(this.count)
      : super(
            strokes: const [],
            draftPoints: const [],
            draftColor: Colors.black,
            draftWidth: 3);
  final VoidCallback count;
  @override
  InkCanvasPainter withoutDraft() => this;
  @override
  void paint(Canvas canvas, Size size) {
    count();
    super.paint(canvas, size);
  }
}

Future<void> tick(WidgetTester tester) async {
  await tester
      .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
  await tester.pump(const Duration(milliseconds: 20));
}

Future<void> until(WidgetTester tester, bool Function() ready) async {
  for (var i = 0; i < 250 && !ready(); i++) {
    await tick(tester);
  }
  expect(ready(), isTrue);
}

void main() {
  test('mescla e gzip executam em isolate sem alterar o formato da nuvem',
      () async {
    final document = InkDocument.empty();
    final library =
        InkLibrary(notebooks: const [], updatedAt: DateTime.utc(2026));
    final snapshot =
        NotebookSnapshot(library: library, pages: {document.id: document});
    final output = await compute(mergeSnapshotOffUi, (
      base: snapshot,
      local: snapshot,
      original: snapshot,
      remotes: <NotebookSnapshot>[],
      own: snapshot
    ));
    final expected = mergeNotebookSnapshotCollection(
        base: snapshot, local: snapshot, remotes: []);
    expect(output.snapshot.hasSameContent(expected), isTrue);
    final compressed = await compute(compressSnapshotOffUi, output.source);
    expect(utf8.decode(gzip.decode(base64Decode(compressed.payload))),
        output.source);
    expect(compressed.bytes, base64Decode(compressed.payload).length);
  });
  test('identidade visual ignora relógio mas detecta papel, texto e tamanho',
      () {
    final doc = InkDocument(
        id: 'test',
        title: 'Página',
        strokes: const [],
        updatedAt: DateTime.utc(2026));
    final json = doc.toJson();
    final later = InkDocument.decode(doc.encode());
    expect(doc.hasSameContent(later), isTrue);
    json['updatedAt'] = DateTime.utc(2040).toIso8601String();
    expect(doc.hasSameContent(InkDocument.decode(jsonEncode(json))), isTrue);
    json['pageHeight'] = 4000.0;
    expect(doc.hasSameContent(InkDocument.decode(jsonEncode(json))), isFalse);
  });

  testWidgets('amostras da caneta repintam só o rascunho, não o papel',
      (tester) async {
    final ink = InkController();
    var staticPaints = 0, draftPaints = 0;
    await tester.pumpWidget(MaterialApp(
        home: SizedBox.expand(
            child: InkCanvasLayer(
                painter: CountPainter(() => staticPaints++),
                draftRepaint: ink,
                draftPainter: () {
                  draftPaints++;
                  return ink.livePainterForLayer(0);
                }))));
    final before = staticPaints;
    ink.begin(const PointerDownEvent(
        kind: PointerDeviceKind.stylus, position: Offset(50, 50)));
    for (var i = 0; i < 15; i++) {
      ink.update(PointerMoveEvent(
          kind: PointerDeviceKind.stylus, position: Offset(70 + i * 4, 70)));
      await tester.pump();
    }
    expect(draftPaints, greaterThan(10));
    expect(staticPaints, before);
    expect(ink.livePainterForLayer(0).draftPoints, isNotEmpty);
    expect(ink.livePainterForLayer(1).draftPoints, isEmpty);
    ink.end(const PointerUpEvent(kind: PointerDeviceKind.stylus));
    await tester.pump();
    expect(ink.livePainterForLayer(0).draftPoints, isEmpty);
    expect(ink.strokes, hasLength(1));
    await tester.pumpWidget(const SizedBox());
    ink.dispose();
  });

  for (final continuous in [false, true]) {
    testWidgets(
        'editor não reconstrói ao escrever nem perde histórico no sync vazio: $continuous',
        (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final dir = (await tester.runAsync(
          () => Directory.systemTemp.createTemp('inksync-pen-performance-')))!;
      final setup = (await tester.runAsync(() async {
        final storage =
            NotebookStorage(documentsDirectoryProvider: () async => dir);
        final library = await storage.loadLibrary();
        return (storage, library.notebooks.single);
      }))!;
      final storage = setup.$1;
      final notebook = setup.$2;
      var saved = 0, synced = 0;
      var changeRemote = false;
      Future<SyncOutcome?> sync() async {
        synced++;
        if (changeRemote) {
          changeRemote = false;
          final doc = await storage.loadPage(notebook.pages.first.id);
          final json = doc.toJson()..['paperColor'] = 0xffeeddcc;
          await storage.savePage(
              notebook.id, InkDocument.decode(jsonEncode(json)));
        }
        return SyncOutcome.merged;
      }

      await tester.pumpWidget(MaterialApp(
          home: continuous
              ? ContinuousNotebookEditorScreen(
                  storage: storage,
                  notebookId: notebook.id,
                  notebookTitle: notebook.title,
                  initialPageId: notebook.pages.first.id,
                  onSaved: () => saved++,
                  onAutoSync: sync,
                  onSwitchToSinglePage: (_) async {})
              : NotebookInkEditorScreen(
                  storage: storage,
                  notebookId: notebook.id,
                  notebookTitle: notebook.title,
                  pageId: notebook.pages.first.id,
                  onSaved: () => saved++,
                  onAutoSync: sync)));
      await until(
          tester, () => find.byType(EditorToolbar).evaluate().isNotEmpty);
      for (var i = 0; i < 20; i++) {
        await tick(tester);
      }
      final ink = tester
          .widget<EditorToolbar>(find.byType(EditorToolbar).first)
          .controller;
      final layerFinder = find
          .byWidgetPredicate(
              (w) => w is InkCanvasLayer && w.draftRepaint == ink)
          .first;
      final layer = tester.widget(layerFinder);
      ink.begin(const PointerDownEvent(
          kind: PointerDeviceKind.stylus, position: Offset(70, 70)));
      for (var i = 0; i < 12; i++) {
        ink.update(PointerMoveEvent(
            kind: PointerDeviceKind.stylus, position: Offset(90 + i * 4, 90)));
        await tester.pump();
        expect(identical(tester.widget(layerFinder), layer), isTrue);
      }
      ink.end(const PointerUpEvent(kind: PointerDeviceKind.stylus));
      await until(tester, () => saved > 0);
      expect(ink.canUndo, isTrue);
      await tester.pump(const Duration(seconds: 10));
      await until(tester, () => synced > 0);
      for (var i = 0; i < 50; i++) {
        await tick(tester);
      }
      final after = tester
          .widget<EditorToolbar>(find.byType(EditorToolbar).first)
          .controller;
      expect(identical(after, ink), isTrue);
      expect(ink.canUndo, isTrue);
      expect(ink.strokes, hasLength(1));
      changeRemote = true;
      await tester.pump(const Duration(seconds: 10));
      await until(
          tester,
          () =>
              tester
                  .widget<EditorToolbar>(find.byType(EditorToolbar).first)
                  .controller
                  .paperColorValue ==
              0xffeeddcc);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      for (var i = 0; i < 15; i++) {
        await tick(tester);
      }
      await tester.runAsync(() => deleteTemporaryDirectory(dir));
      debugDefaultTargetPlatformOverride = null;
    }, timeout: const Timeout(Duration(seconds: 60)));
  }
}
