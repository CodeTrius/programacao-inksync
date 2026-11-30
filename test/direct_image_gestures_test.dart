import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inksync/src/editor/continuous_notebook_editor_screen.dart';
import 'package:inksync/src/editor/editor_toolbar.dart';
import 'package:inksync/src/editor/ink_controller.dart';
import 'package:inksync/src/editor/ink_image_layer.dart';
import 'package:inksync/src/editor/notebook_ink_editor_screen.dart';
import 'package:inksync/src/storage/notebook_storage.dart';

void main() {
  for (final platform in [TargetPlatform.android, TargetPlatform.windows]) {
    for (final continuous in [false, true]) {
      testWidgets('imagem direta $platform contínua=$continuous',
          (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        final data = (await tester.runAsync(() async {
          final dir =
              await Directory.systemTemp.createTemp('inksync-image-gesture-');
          final storage =
              NotebookStorage(documentsDirectoryProvider: () async => dir);
          return (dir, storage, (await storage.loadLibrary()).notebooks.single);
        }))!;
        await tester.binding.setSurfaceSize(const Size(1000, 800));
        Future<void> settleIO() async {
          for (var i = 0; i < 80; i++) {
            await tester.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 15)));
            await tester.pump(const Duration(milliseconds: 20));
          }
        }

        try {
          await tester.pumpWidget(MaterialApp(
              home: continuous
                  ? ContinuousNotebookEditorScreen(
                      storage: data.$2,
                      notebookId: data.$3.id,
                      notebookTitle: data.$3.title,
                      initialPageId: data.$3.pages.first.id,
                      onSaved: () {},
                      onAutoSync: () async => null,
                      onSwitchToSinglePage: (_) async {})
                  : NotebookInkEditorScreen(
                      storage: data.$2,
                      notebookId: data.$3.id,
                      notebookTitle: data.$3.title,
                      pageId: data.$3.pages.first.id,
                      onSaved: () {},
                      onAutoSync: () async => null)));
          await settleIO();
          final ink = tester
              .widget<EditorToolbar>(find.byType(EditorToolbar))
              .controller;
          ink.selectTool(EditorTool.pen);
          RenderBox box() =>
              tester.renderObject<RenderBox>(find.byType(InkImageLayer).first);
          final center = box().globalToLocal(const Offset(480, 320));
          final image = ink.addImageBlock(
              assetId: 'test-image-asset',
              sourceName: 'foto.png',
              position: center - const Offset(90, 65),
              width: 180,
              height: 130);
          ink.selectImage(null, switchTool: false);
          await tester.pump();
          final android = platform == TargetPlatform.android;
          final kind =
              android ? PointerDeviceKind.touch : PointerDeviceKind.mouse;
          Offset screen(Offset point) => box().localToGlobal(point);
          final start = screen(image.bounds.center);
          if (android) {
            final tap = await tester.startGesture(start, kind: kind);
            await tap.up();
            await tester.pump();
            expect(ink.selectedImageId, image.id);
          }
          final drag = await tester.startGesture(start, kind: kind);
          await tester.pump();
          final dest = screen(image.bounds.center + const Offset(65, 45));
          await drag.moveTo(dest);
          await tester.pump();
          await drag.up();
          await tester.pump();
          expect(ink.selectedImage!.dx, closeTo(image.dx + 65, .01));
          expect(ink.selectedImage!.dy, closeTo(image.dy + 45, .01));
          expect((screen(image.bounds.center) - start).distance, lessThan(.1),
              reason: 'a folha não acompanha a imagem');
          expect(ink.tool, EditorTool.pen);
          final oldBounds = ink.selectedImage!.bounds;
          final pageOrigin = screen(Offset.zero);
          await tester.tap(find.byTooltip('Duplicar objeto selecionado'));
          await tester.pump();
          expect(ink.imageBlocks, hasLength(2));
          await tester.tap(find.byTooltip('Excluir objeto selecionado'));
          await tester.pump();
          expect(ink.imageBlocks, hasLength(1));
          ink.selectImage(image.id, switchTool: false);
          await tester.pump();
          final grip = await tester.startGesture(
              tester.getCenter(
                  find.byKey(const ValueKey('selection-move-handle'))),
              kind: kind);
          await grip.moveBy(const Offset(30, 20));
          await tester.pump();
          await grip.moveBy(const Offset(30, 20));
          await tester.pump();
          await grip.up();
          await tester.pump();
          expect(ink.selectedImage!.dx, greaterThan(oldBounds.left));
          expect((screen(Offset.zero) - pageOrigin).distance, lessThan(.1));
          ink.undo(); // Move from the nearby handle.
          ink.undo(); // Delete the copy.
          ink.undo(); // Duplicate the image.
          ink.undo();
          await tester.pump();
          expect(ink.imageBlocks.single.bounds, image.bounds);
          // Select again, then resize from the top-left without moving the opposite corner.
          final tap = await tester.startGesture(screen(image.bounds.center),
              kind: kind);
          await tap.up();
          await tester.pump();
          final corner = image.bounds.topLeft + const Offset(4, 4);
          final resize = await tester.startGesture(screen(corner), kind: kind);
          await tester.pump();
          await resize.moveTo(screen(corner - const Offset(50, 38)));
          await tester.pump();
          await resize.up();
          await tester.pump();
          final resized = ink.selectedImage!;
          expect(resized.width, greaterThan(image.width));
          expect(
              (resized.bounds.bottomRight - image.bounds.bottomRight).distance,
              lessThan(.01));
          if (android) {
            final priorRevision = ink.contentRevision;
            final pos = screen(resized.bounds.center);
            final first = await tester.startGesture(pos, pointer: 72);
            await tester.pump();
            await first.moveBy(const Offset(-40, 0));
            await tester.pump();
            expect(ink.selectedImage!.dx, isNot(resized.dx));
            final beforeScale =
                (screen(center + const Offset(100, 0)) - screen(center))
                    .distance;
            final second = await tester.startGesture(pos + const Offset(40, 0),
                pointer: 73);
            await tester.pump();
            await first.moveBy(const Offset(-40, 0));
            await second.moveBy(const Offset(50, 0));
            await tester.pump();
            final afterScale =
                (screen(center + const Offset(100, 0)) - screen(center))
                    .distance;
            expect(afterScale, greaterThan(beforeScale * 1.1));
            await first.up();
            await second.up();
            await tester.pump();
            expect(ink.imageBlocks.single.bounds, resized.bounds);
            expect(ink.contentRevision, priorRevision);
            final pen = await tester.startGesture(screen(resized.bounds.center),
                kind: PointerDeviceKind.stylus);
            await pen.moveBy(const Offset(20, 10));
            await pen.up();
            await tester.pump();
            expect(ink.strokes, hasLength(1));
            expect(ink.imageBlocks.single.bounds, resized.bounds);
          } else {
            await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
            await tester.pump();
            expect(ink.selectedImage!.dx, closeTo(resized.dx + 1, .01));
            expect(ink.selectedImage!.dy, resized.dy);
          }
          final outside = await tester.startGesture(
              screen(ink.imageBlocks.single.bounds.bottomRight +
                  const Offset(20, 20)),
              kind: kind);
          await outside.up();
          await tester.pump();
          expect(ink.selectedImageId, isNull);
          await settleIO();
          final saved = (await tester
              .runAsync(() => data.$2.loadPage(data.$3.pages.first.id)))!;
          expect(
              saved.imageBlocks.single.bounds, ink.imageBlocks.single.bounds);
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox());
          await settleIO();
          debugDefaultTargetPlatformOverride = null;
          await tester.binding.setSurfaceSize(null);
          await tester.runAsync(() async {
            for (var attempt = 0;; attempt++) {
              try {
                await data.$1.delete(recursive: true);
                break;
              } on FileSystemException catch (error) {
                if (attempt >= 9 || error.osError?.errorCode != 32) rethrow;
                await Future<void>.delayed(const Duration(milliseconds: 50));
              }
            }
          });
        }
      });
    }
  }
}
