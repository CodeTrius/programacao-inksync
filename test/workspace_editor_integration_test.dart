import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inksync/src/editor/continuous_notebook_editor_screen.dart';
import 'package:inksync/src/editor/editor_toolbar.dart';
import 'package:inksync/src/editor/ink_controller.dart';
import 'package:inksync/src/editor/notebook_ink_editor_screen.dart';
import 'package:inksync/src/model/notebook_library.dart';
import 'package:inksync/src/model/ink_document.dart';
import 'package:inksync/src/model/workspace_record.dart';
import 'package:inksync/src/workspace/page_layers.dart';
import 'package:inksync/src/storage/notebook_storage.dart';
import 'package:inksync/src/workspace/notebook_tabs.dart';
import 'package:inksync/src/workspace/page_tools.dart';

Future<void> settleIO(WidgetTester tester) async {
  for (int i = 0; i < 25; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 30));
  }
}

Future<void> waitForIO(WidgetTester tester, bool Function() ready) async {
  for (int i = 0; i < 250 && !ready(); i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 30));
  }
  expect(ready(), isTrue, reason: 'A operação de disco deve terminar.');
}

void main() {
  late Directory directory;
  late NotebookStorage storage;
  late InkNotebook notebook;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('inksync-workspace-ui-');
    storage =
        NotebookStorage(documentsDirectoryProvider: () async => directory);
    notebook = (await storage.loadLibrary()).notebooks.single;
    await storage.createPage(notebook.id);
  });
  tearDown(() async {
    debugDefaultTargetPlatformOverride = null;
    await directory.delete(recursive: true);
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.windows]) {
    for (final continuous in [false, true]) {
      testWidgets(
          'camadas carregam, ocultam e bloqueiam: $platform contínua=$continuous',
          (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        await tester.binding.setSurfaceSize(const Size(1000, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        addTearDown(() => tester.pumpWidget(const SizedBox()));
        final page = notebook.pages.first;
        final doc = InkDocument(
            id: page.id,
            title: page.title,
            updatedAt: DateTime.now().toUtc(),
            strokes: [
              InkStroke(
                  id: 'layered-stroke',
                  layerId: 'notes',
                  colorValue: 0xFF000000,
                  width: 3,
                  points: const [
                    InkPoint(
                        dx: 30, dy: 30, pressure: .5, tilt: 0, timeMicros: 1)
                  ])
            ]);
        await tester.runAsync(() => storage.savePage(notebook.id, doc));
        await tester.runAsync(() => storage.saveResource(WorkspaceRecord(
            id: 'layer-record',
            kind: 'layer',
            title: 'Anotações',
            pageId: page.id,
            notebookId: notebook.id,
            updatedAt: DateTime.now().toUtc(),
            data: {'layerId': 'notes', 'visible': false, 'locked': true})));
        await tester.pumpWidget(MaterialApp(
            home: continuous
                ? ContinuousNotebookEditorScreen(
                    storage: storage,
                    notebookId: notebook.id,
                    notebookTitle: notebook.title,
                    initialPageId: page.id,
                    onSaved: () {},
                    onAutoSync: () async => null,
                    onSwitchToSinglePage: (_) async {})
                : NotebookInkEditorScreen(
                    storage: storage,
                    notebookId: notebook.id,
                    notebookTitle: notebook.title,
                    pageId: page.id,
                    onSaved: () {},
                    onAutoSync: () async => null)));
        await waitForIO(tester, () {
          final hosts = find.byType(PageToolsHost);
          if (hosts.evaluate().isEmpty) return false;
          final tools = tester.state<PageToolsState>(hosts);
          return tools.widget.document?.id == page.id &&
              tools.records.any((r) => r.id == 'layer-record');
        });
        await tester.pump();
        final ink =
            tester.widget<EditorToolbar>(find.byType(EditorToolbar)).controller;
        expect(ink.strokes, hasLength(1));
        expect(ink.normalStrokes, isEmpty);
        expect(ink.layerEditable('notes'), isFalse);
        final tools = tester.state<PageToolsState>(find.byType(PageToolsHost));
        tools.showLayers();
        final row = find.widgetWithText(ListTile, 'Anotações');
        bool layersReady() =>
            row.evaluate().isNotEmpty &&
            find
                .descendant(
                    of: find.byType(PageLayersDialog),
                    matching: find.byType(LinearProgressIndicator))
                .evaluate()
                .isEmpty;
        await waitForIO(tester, layersReady);
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.byType(PageLayersDialog), findsOneWidget);
        await tester.tap(find.descendant(
            of: row, matching: find.byTooltip('Mostrar camada')));
        await waitForIO(
            tester, () => ink.normalStrokes.isNotEmpty && layersReady());
        expect(ink.normalStrokes, hasLength(1));
        expect(ink.layerEditable('notes'), isFalse);
        await tester.tap(find.descendant(
            of: row, matching: find.byTooltip('Desbloquear camada')));
        await waitForIO(
            tester, () => ink.layerEditable('notes') && layersReady());
        expect(ink.layerEditable('notes'), isTrue);
        await tester.tap(find.text('Anotações'));
        await tester.pump();
        expect(ink.activeLayerId, 'notes');
        await tester.tap(find.text('Fechar'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        debugDefaultTargetPlatformOverride = null;
      });
      testWidgets(
          'cartão não move nem escreve na folha: $platform contínua=$continuous',
          (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        await tester.binding.setSurfaceSize(const Size(1000, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        addTearDown(() => tester.pumpWidget(const SizedBox()));
        await tester.pumpWidget(MaterialApp(
            home: continuous
                ? ContinuousNotebookEditorScreen(
                    storage: storage,
                    notebookId: notebook.id,
                    notebookTitle: notebook.title,
                    initialPageId: notebook.pages.first.id,
                    onSaved: () {},
                    onAutoSync: () async => null,
                    onSwitchToSinglePage: (_) async {})
                : NotebookInkEditorScreen(
                    storage: storage,
                    notebookId: notebook.id,
                    notebookTitle: notebook.title,
                    pageId: notebook.pages.first.id,
                    onSaved: () {},
                    onAutoSync: () async => null)));
        await settleIO(tester);
        final tools = tester.state<PageToolsState>(find.byType(PageToolsHost));
        final ink =
            tester.widget<EditorToolbar>(find.byType(EditorToolbar)).controller;
        tools.createReview();
        await tester.pump();
        final Matrix4? matrix = continuous
            ? null
            : tester
                .widget<Transform>(
                    find.byKey(const ValueKey('editor-page-transform')))
                .transform
                .clone();
        final ListView? list = continuous
            ? tester.widget<ListView>(
                find.byKey(const ValueKey('continuous-page-list')))
            : null;
        final offset = list?.controller?.offset;
        final gesture = await tester.startGesture(const Offset(250, 260),
            kind: platform == TargetPlatform.windows
                ? PointerDeviceKind.mouse
                : PointerDeviceKind.touch);
        await gesture.moveTo(const Offset(460, 380));
        await gesture.up();
        // The record can already be on disk while save/reload is still in
        // flight. Wait for the UI operation, not a fixed disk timing budget.
        await waitForIO(tester, () => !tools.busy && tools.reviewing);
        final resources = (await tester.runAsync(storage.loadResources))!;
        expect(resources.where((r) => r.kind == 'review'), hasLength(1));
        expect(ink.strokes, isEmpty);
        if (continuous) {
          expect(list!.controller!.offset, offset);
        } else {
          expect(
              tester
                  .widget<Transform>(
                      find.byKey(const ValueKey('editor-page-transform')))
                  .transform,
              matrix);
        }
        expect(find.text('Toque para revelar'), findsOneWidget);
        await tester.tap(find.text('Toque para revelar'));
        await tester.pump();
        expect(find.text('Toque para revelar'), findsNothing);
        await tester.tap(find.text('Avaliar cartão revelado'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Fácil'));
        await waitForIO(
            tester,
            () =>
                !tools.busy &&
                tools.records.any((r) => r.kind == 'review-progress'));
        final reviewed = (await tester.runAsync(storage.loadResources))!
            .where((r) => r.kind == 'review-progress');
        expect(reviewed.single.data['rating'], 'easy');
        expect(ink.strokes, isEmpty);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        debugDefaultTargetPlatformOverride = null;
      });
    }
  }

  testWidgets(
      'abas reais preservam desfazer; links abrem outra página e podem ser removidos',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await tester.binding.setSurfaceSize(const Size(1000, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addTearDown(() => tester.pumpWidget(const SizedBox()));
    final pages =
        (await tester.runAsync(storage.loadLibrary))!.notebooks.single.pages;
    await tester.pumpWidget(MaterialApp(
        home: NotebookTabsScreen(
            storage: storage,
            initialTarget:
                NotebookTarget(notebook.id, 'Primeira', pageId: pages.first.id),
            onAutoSync: () async => null,
            builder: (target, sync) => NotebookInkEditorScreen(
                storage: storage,
                notebookId: notebook.id,
                notebookTitle: notebook.title,
                pageId: target.pageId!,
                onSaved: () {},
                onAutoSync: sync))));
    await settleIO(tester);
    final ink =
        tester.widget<EditorToolbar>(find.byType(EditorToolbar)).controller;
    ink.selectTool(EditorTool.pen);
    final gesture = await tester.startGesture(const Offset(200, 260),
        kind: PointerDeviceKind.stylus);
    await gesture.moveTo(const Offset(260, 270));
    await gesture.up();
    await settleIO(tester);
    expect(ink.canUndo, isTrue);
    final tools = tester.state<PageToolsState>(find.byType(PageToolsHost));
    final link = tools.createLink();
    await settleIO(tester);
    await tester.tap(find.text('${notebook.title} / ${pages.last.title}'));
    await settleIO(tester);
    await link;
    await tester.dragFrom(const Offset(300, 300), const Offset(220, 90));
    await settleIO(tester);
    expect((await tester.runAsync(storage.loadResources))!.single.kind, 'link');
    await tester.tap(find.text('↗ ${notebook.title} / ${pages.last.title}'));
    await settleIO(tester);
    expect(
        tester
            .widget<NotebookInkEditorScreen>(
                find.byType(NotebookInkEditorScreen).hitTestable())
            .pageId,
        pages.last.id);
    await tester.tap(find.text('Primeira'));
    await settleIO(tester);
    expect(ink.canUndo, isTrue);
    final resource = (await tester.runAsync(storage.loadResources))!.single;
    final deletion = tools.deleteRecord(resource);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remover'));
    await settleIO(tester);
    await deletion;
    expect(
        (await tester.runAsync(storage.loadResources))!.single.deleted, isTrue);
    expect(
        find.text('↗ ${notebook.title} / ${pages.last.title}'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });
}
