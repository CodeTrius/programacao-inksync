import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inksync/src/editor/continuous_notebook_editor_screen.dart';
import 'package:inksync/src/editor/editor_toolbar.dart';
import 'package:inksync/src/editor/ink_canvas.dart';
import 'package:inksync/src/editor/ink_controller.dart';
import 'package:inksync/src/editor/ink_text_block_view.dart';
import 'package:inksync/src/editor/notebook_ink_editor_screen.dart';
import 'package:inksync/src/model/ink_document.dart';
import 'package:inksync/src/storage/notebook_storage.dart';

void main() {
  testWidgets('retângulo cresce com texto sem impor quebra antecipada',
      (tester) async {
    const InkTextBlock short =
        InkTextBlock(id: 'text', text: 'AB', dx: 100, dy: 77, width: 1200);
    final InkTextBlock long = short.copyWith(text: 'ABCDEFGHIJKLMNOPQRST');
    final double shortWidth =
        inkTextBlockVisibleWidth(short, alignedToPaper: true, editing: true);
    final double longWidth =
        inkTextBlockVisibleWidth(long, alignedToPaper: true, editing: true);
    expect(shortWidth, inkMinimumTextBlockWidth);
    expect(longWidth, greaterThan(shortWidth));
    expect(longWidth, lessThan(long.width));
    final textController = TextEditingController(text: long.text);
    final focus = FocusNode();
    await tester.binding.setSurfaceSize(const Size(1400, 500));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
        builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(1.5)),
              child: child!,
            ),
        home: Scaffold(
            body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
              width: longWidth,
              child: InkTextBlockView(
                block: long,
                editing: true,
                interactive: true,
                alignedToPaper: true,
                controller: textController,
                focusNode: focus,
                onTap: () {},
                onChanged: (_) {},
              )),
        ))));
    expect(tester.getSize(find.byType(TextField)).height,
        lessThanOrEqualTo(inkPaperLineSpacing + 2));
    expect(inkTextBlockBounds(long, alignedToPaper: true).height,
        inkPaperLineSpacing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    textController.dispose();
    focus.dispose();
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('alinhamento e caixas decoradas reservam toda a largura',
      (tester) async {
    const InkTextBlock block =
        InkTextBlock(id: 'box', text: 'AB', dx: 100, dy: 77, width: 500);
    for (final InkTextBlock reserved in <InkTextBlock>[
      block.copyWith(alignment: InkTextAlignment.center),
      block.copyWith(alignment: InkTextAlignment.right),
      block.copyWith(alignment: InkTextAlignment.justify),
      block.copyWith(hasBorder: true),
      block.copyWith(backgroundColorValue: 0xFFFFEEAA),
    ]) {
      expect(
          inkTextBlockVisibleWidth(reserved,
              alignedToPaper: true, editing: false),
          500);
      expect(
          typedTextWouldOverlap(
            candidate: const InkTextBlock(
                id: 'other', text: 'AB', dx: 400, dy: 77, width: 150),
            existingBlocks: <InkTextBlock>[reserved],
            alignedToPaper: true,
          ),
          isTrue);
    }
  });

  testWidgets('bloco curto se move além da antiga largura invisível e desfaz',
      (tester) async {
    final controller = InkController();
    controller.load(const <InkStroke>[], canvasSize: const Size(1400, 1900));
    final block =
        controller.addTextBlock(const Offset(100, 77), pageWidth: 1400);
    controller.updateTextBlock(block.id, 'ABC');
    controller.beginTextBlockTransform(block.id);
    controller.moveTextBlock(block.id, const Offset(600, 77));
    controller.endTextBlockTransform();
    expect(controller.textBlocks.single.dx, 600);
    expect(controller.textBlocks.single.dx + controller.textBlocks.single.width,
        lessThanOrEqualTo(1400));
    controller.undo();
    expect(controller.textBlocks.single.dx, 100);
    expect(controller.textBlocks.single.width, block.width);
    controller.dispose();
  });

  for (final bool continuous in <bool>[false, true]) {
    testWidgets(
        'blocos lado a lado, cursor no clique e salvamento (${continuous ? 'contínua' : 'única'})',
        (tester) async {
      final (temporary, storage, notebook) = (await tester.runAsync(() async {
        final temporary =
            await Directory.systemTemp.createTemp('inksync-smart-text-');
        final storage =
            NotebookStorage(documentsDirectoryProvider: () async => temporary);
        final library = await storage.loadLibrary();
        return (temporary, storage, library.notebooks.single);
      }))!;
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      await tester.binding.setSurfaceSize(const Size(900, 700));
      final editorHost = NotebookEditorController();
      try {
        await tester.pumpWidget(MaterialApp(
            home: continuous
                ? ContinuousNotebookEditorScreen(
                    storage: storage,
                    notebookId: notebook.id,
                    notebookTitle: notebook.title,
                    initialPageId: notebook.pages.single.id,
                    rootPagesOnly: true,
                    onSaved: () {},
                    onAutoSync: () async => null,
                    onSwitchToSinglePage: (_) async {})
                : NotebookInkEditorScreen(
                    editorController: editorHost,
                    storage: storage,
                    notebookId: notebook.id,
                    notebookTitle: notebook.title,
                    pageId: notebook.pages.single.id,
                    onSaved: () {},
                    onAutoSync: () async => null)));
        final placement = find.byKey(ValueKey<String>(continuous
            ? 'continuous-desktop-text-${notebook.pages.single.id}'
            : 'editor-desktop-text-surface'));
        final ready = continuous
            ? find.byKey(const ValueKey<String>('continuous-page-list'))
            : find.byKey(const ValueKey<String>('editor-desktop-text-surface'));
        for (int i = 0; i < 100 && ready.evaluate().isEmpty; i++) {
          await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)));
          await tester.pump(const Duration(milliseconds: 20));
        }
        expect(find.byTooltip('Digitar texto'), findsNothing);
        expect(placement, findsOneWidget);
        Future<void> tapOnPage(Offset position) async {
          final RenderBox surface = tester.renderObject<RenderBox>(placement);
          await tester.pump(const Duration(milliseconds: 350));
          for (int click = 0; click < 2; click++) {
            final mouse = await tester.startGesture(
                surface.localToGlobal(position),
                kind: PointerDeviceKind.mouse);
            await mouse.up();
            await tester.pump(const Duration(milliseconds: 80));
          }
          await tester.pump();
        }

        await tapOnPage(const Offset(120, 112));
        await tester.enterText(find.byType(TextField), 'ABC');
        await tester.pump();
        final controller =
            tester.widget<EditorToolbar>(find.byType(EditorToolbar)).controller;
        final first = controller.textBlocks.single;
        await tapOnPage(const Offset(500, 112));
        await tester.enterText(find.byType(TextField), 'XYZ');
        await tester.pump();
        expect(controller.textBlocks, hasLength(2));
        final second = controller.textBlocks.last;
        expect(second.dy, first.dy);
        expect(second.dx, closeTo(500, 1));
        expect(
            typedTextWouldOverlap(
                candidate: second,
                existingBlocks: controller.textBlocks,
                alignedToPaper: true),
            isFalse);

        await tapOnPage(Offset(first.dx + 1, first.dy + 20));
        final field = tester.widget<TextField>(find.byType(TextField));
        expect(controller.textBlocks, hasLength(2));
        expect(field.controller!.text, 'ABC');
        expect(field.controller!.selection.extentOffset, 0);
        await tester.enterText(find.byType(TextField), 'ABC editado');
        await tester.pump();
        expect(controller.textBlocks.last.text, 'XYZ');

        // Empty placeholders are discarded when returning to an existing text.
        await tapOnPage(const Offset(120, 280));
        expect(controller.textBlocks, hasLength(3));
        await tapOnPage(Offset(second.dx + 1, second.dy + 20));
        expect(controller.textBlocks, hasLength(2));
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(find.byType(TextField), findsNothing);

        InkDocument? saved;
        for (int i = 0; i < 150; i++) {
          await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)));
          await tester.pump(const Duration(milliseconds: 20));
          saved = await tester
              .runAsync(() => storage.loadPage(notebook.pages.single.id));
          if (saved?.textBlocks.length == 2 &&
              saved!.textBlocks.first.text == 'ABC editado') {
            break;
          }
        }
        expect(saved!.textBlocks.map((block) => block.text),
            <String>['ABC editado', 'XYZ']);
        if (!continuous) {
          // Closing must await both the page write and its library update.
          bool? flushed;
          unawaited(
              editorHost.saveBeforeLeaving().then((value) => flushed = value));
          for (int i = 0; i < 200 && flushed == null; i++) {
            await tester.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 20)));
            await tester.pump(const Duration(milliseconds: 20));
          }
          expect(flushed, isTrue);
        }
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox());
        for (int i = 0; i < 25; i++) {
          await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)));
          await tester.pump(const Duration(milliseconds: 20));
        }
        debugDefaultTargetPlatformOverride = null;
        await tester.binding.setSurfaceSize(null);
        await tester.runAsync(() async {
          // Windows can briefly retain an open file after an async save.
          for (int attempt = 0; attempt < 10; attempt++) {
            try {
              if (await temporary.exists()) {
                await temporary.delete(recursive: true);
              }
              return;
            } on FileSystemException {
              if (attempt == 9) rethrow;
              await Future<void>.delayed(const Duration(milliseconds: 80));
            }
          }
        });
      }
    });
  }
}
