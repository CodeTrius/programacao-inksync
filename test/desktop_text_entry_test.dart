import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as im;
import 'package:inksync/src/editor/continuous_notebook_editor_screen.dart';
import 'package:inksync/src/editor/editor_toolbar.dart';
import 'package:inksync/src/editor/ink_controller.dart';
import 'package:inksync/src/editor/notebook_ink_editor_screen.dart';
import 'package:inksync/src/model/ink_document.dart';
import 'package:inksync/src/storage/notebook_storage.dart';

void main() {
  Future<void> click(WidgetTester tester, Offset point,
      {PointerDeviceKind kind = PointerDeviceKind.mouse}) async {
    final gesture = await tester.startGesture(point, kind: kind);
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 80));
  }

  Future<void> doubleClick(WidgetTester tester, Offset point,
      {PointerDeviceKind kind = PointerDeviceKind.mouse}) async {
    await tester.pump(const Duration(milliseconds: 350));
    await click(tester, point, kind: kind);
    await click(tester, point, kind: kind);
    await tester.pump();
  }

  for (final bool continuous in <bool>[false, true]) {
    for (final TargetPlatform platform in <TargetPlatform>[
      TargetPlatform.windows,
      TargetPlatform.android
    ]) {
      testWidgets(
          'entrada rápida ${continuous ? 'contínua' : 'única'} $platform',
          (tester) async {
        final (directory, storage, notebook) = (await tester.runAsync(() async {
          final directory =
              await Directory.systemTemp.createTemp('inksync-double-click-');
          final storage = NotebookStorage(
              documentsDirectoryProvider: () async => directory);
          final notebook = (await storage.loadLibrary()).notebooks.single;
          return (directory, storage, notebook);
        }))!;
        debugDefaultTargetPlatformOverride = platform;
        await tester.binding.setSurfaceSize(const Size(1000, 800));
        try {
          await tester.pumpWidget(MaterialApp(
              home: continuous
                  ? ContinuousNotebookEditorScreen(
                      storage: storage,
                      notebookId: notebook.id,
                      notebookTitle: notebook.title,
                      initialPageId: notebook.pages.single.id,
                      onSaved: () {},
                      onAutoSync: () async => null,
                      onSwitchToSinglePage: (_) async {})
                  : NotebookInkEditorScreen(
                      storage: storage,
                      notebookId: notebook.id,
                      notebookTitle: notebook.title,
                      pageId: notebook.pages.single.id,
                      onSaved: () {},
                      onAutoSync: () async => null)));
          final surface = find.byKey(ValueKey<String>(continuous
              ? 'continuous-desktop-text-${notebook.pages.single.id}'
              : 'editor-desktop-text-surface'));
          for (int i = 0; i < 100 && surface.evaluate().isEmpty; i++) {
            await tester.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 20)));
            await tester.pump(const Duration(milliseconds: 20));
          }
          expect(surface, findsOneWidget);
          Offset onPage(Offset point) =>
              tester.renderObject<RenderBox>(surface).localToGlobal(point);
          final controller = tester
              .widget<EditorToolbar>(find.byType(EditorToolbar))
              .controller;

          if (platform == TargetPlatform.android) {
            await doubleClick(tester, onPage(const Offset(180, 180)),
                kind: PointerDeviceKind.touch);
            expect(controller.textBlocks, isEmpty);
            expect(find.byType(TextField), findsNothing);
            final stylus = await tester.startGesture(
                onPage(const Offset(180, 260)),
                kind: PointerDeviceKind.stylus);
            await stylus.moveBy(const Offset(40, 30));
            await stylus.up();
            await tester.pump();
            expect(controller.strokes, hasLength(1));
            return;
          }

          // A single click and a mouse drag do not create empty text boxes.
          await click(tester, onPage(const Offset(180, 180)));
          await tester.pump(const Duration(milliseconds: 350));
          expect(controller.textBlocks, isEmpty);
          expect(find.byType(TextField), findsNothing);
          final transform =
              find.byKey(const ValueKey<String>('editor-page-transform'));
          final list =
              find.byKey(const ValueKey<String>('continuous-page-list'));
          final double beforeDrag = continuous
              ? tester.widget<ListView>(list).controller!.offset
              : tester
                  .widget<Transform>(transform)
                  .transform
                  .getTranslation()
                  .y;
          final mouse = await tester.startGesture(
              onPage(const Offset(300, 300)),
              kind: PointerDeviceKind.mouse);
          await mouse.moveBy(const Offset(0, -55));
          await tester.pump();
          await mouse.moveBy(const Offset(0, -40));
          await tester.pump();
          await mouse.up();
          await tester.pump();
          final double afterDrag = continuous
              ? tester.widget<ListView>(list).controller!.offset
              : tester
                  .widget<Transform>(transform)
                  .transform
                  .getTranslation()
                  .y;
          expect(afterDrag, isNot(beforeDrag));
          expect(controller.textBlocks, isEmpty);

          // Zoom before double clicking; the position must stay in page coordinates.
          await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
          await tester.sendEventToBinding(PointerScrollEvent(
              position: onPage(const Offset(180, 200)),
              scrollDelta: const Offset(0, -100)));
          await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
          await tester.pump();
          await doubleClick(tester, onPage(const Offset(180, 196)));
          expect(find.byType(TextField), findsOneWidget);
          expect(controller.textBlocks, hasLength(1));
          expect(controller.textBlocks.single.dx, closeTo(180, .1));
          await tester.enterText(find.byType(TextField), 'Olá Windows');
          await tester.pump();
          // Native double-click word selection must not create another block.
          await doubleClick(tester,
              tester.getTopLeft(find.byType(TextField)) + const Offset(15, 20));
          expect(controller.textBlocks, hasLength(1));
          expect(
              tester
                  .widget<TextField>(find.byType(TextField))
                  .controller!
                  .selection
                  .isCollapsed,
              isFalse);
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pump();
          expect(find.byType(TextField), findsNothing);
          final block = controller.textBlocks.single;
          await doubleClick(
              tester, onPage(Offset(block.dx + 1, block.dy + 20)));
          expect(controller.textBlocks, hasLength(1));
          expect(
              tester.widget<TextField>(find.byType(TextField)).controller!.text,
              'Olá Windows');
          expect(
              tester
                  .widget<TextField>(find.byType(TextField))
                  .controller!
                  .selection
                  .extentOffset,
              0);
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pump();
          if (!continuous) {
            expect(
                find.byTooltip('Prender tela para escrever'), findsOneWidget);
          }

          // Switching to another empty spot discards the previous placeholder.
          await doubleClick(tester, onPage(const Offset(180, 340)));
          expect(controller.textBlocks, hasLength(2));
          await doubleClick(tester, onPage(const Offset(180, 430)));
          expect(controller.textBlocks, hasLength(2));
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pump();
          expect(controller.textBlocks, hasLength(1));

          // Undoing a new box also exits editing and restores page navigation.
          await doubleClick(tester, onPage(const Offset(180, 340)));
          controller.undo();
          await tester.pump();
          expect(controller.textBlocks, hasLength(1));
          expect(find.byType(TextField), findsNothing);
          if (!continuous) {
            expect(
                find.byTooltip('Prender tela para escrever'), findsOneWidget);
          }

          // An image is not an empty place, even when the image tool is inactive.
          final asset = (await tester.runAsync(() => storage.importImageBytes(
              bytes: im.encodePng(im.Image(width: 16, height: 10)),
              sourceName: 'test.png')))!;
          controller.addImageBlock(
              assetId: asset.id,
              sourceName: 'test.png',
              width: 160,
              height: 100,
              position: const Offset(600, 340));
          controller.selectTool(EditorTool.text);
          await tester.pump();
          await doubleClick(tester, onPage(const Offset(680, 390)));
          expect(controller.textBlocks, hasLength(1));
          expect(find.byType(TextField), findsNothing);

          // Let actual disk I/O finish before disposing the editor.
          InkDocument? saved;
          for (int i = 0; i < 150; i++) {
            await tester.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 20)));
            await tester.pump(const Duration(milliseconds: 20));
            saved = await tester
                .runAsync(() => storage.loadPage(notebook.pages.single.id));
            if (saved?.imageBlocks.length == 1 &&
                saved?.textBlocks.length == 1) {
              break;
            }
          }
          expect(saved!.textBlocks.single.text, 'Olá Windows');
          expect(saved.imageBlocks.single.assetId, asset.id);
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox());
          for (int i = 0; i < 30; i++) {
            await tester.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 20)));
            await tester.pump(const Duration(milliseconds: 20));
          }
          debugDefaultTargetPlatformOverride = null;
          await tester.binding.setSurfaceSize(null);
          await tester.runAsync(() => directory.delete(recursive: true));
        }
      });
    }
  }

  testWidgets('leitor somente leitura não inicia texto por duplo clique',
      (tester) async {
    final (directory, storage, notebook) = (await tester.runAsync(() async {
      final directory =
          await Directory.systemTemp.createTemp('inksync-readonly-click-');
      final storage =
          NotebookStorage(documentsDirectoryProvider: () async => directory);
      return (
        directory,
        storage,
        (await storage.loadLibrary()).notebooks.single
      );
    }))!;
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      await tester.pumpWidget(MaterialApp(
          home: NotebookInkEditorScreen(
              storage: storage,
              notebookId: notebook.id,
              notebookTitle: notebook.title,
              pageId: notebook.pages.single.id,
              onSaved: () {},
              onAutoSync: () async => null,
              readOnly: true)));
      final surface =
          find.byKey(const ValueKey<String>('editor-desktop-text-surface'));
      for (int i = 0; i < 100 && surface.evaluate().isEmpty; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
      final box = tester.renderObject<RenderBox>(surface);
      await doubleClick(tester, box.localToGlobal(const Offset(200, 200)));
      expect(find.byType(TextField), findsNothing);
      expect(find.byType(EditorToolbar), findsNothing);
    } finally {
      await tester.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
      await tester.runAsync(() => directory.delete(recursive: true));
    }
  });
}
