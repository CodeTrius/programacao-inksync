import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inksync/src/editor/android_writing_mode.dart';
import 'package:inksync/src/editor/continuous_notebook_editor_screen.dart';
import 'package:inksync/src/editor/editor_toolbar.dart';
import 'package:inksync/src/editor/ink_controller.dart';
import 'package:inksync/src/editor/notebook_ink_editor_screen.dart';
import 'package:inksync/src/editor/toolbar_customization.dart';
import 'package:inksync/src/storage/notebook_storage.dart';

Future<void> settleIO(WidgetTester tester) async {
  for (var i = 0; i < 40; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
    await tester.pump(const Duration(milliseconds: 20));
  }
}

void main() {
  for (final continuous in [false, true]) {
    testWidgets(
        'modo de escrita preserva editor e desfazer: contínuo=$continuous',
        (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final data = (await tester.runAsync(() async {
        final directory =
            await Directory.systemTemp.createTemp('inksync-writing-mode-');
        final storage =
            NotebookStorage(documentsDirectoryProvider: () async => directory);
        final notebook = (await storage.loadLibrary()).notebooks.single;
        return (directory, storage, notebook);
      }))!;
      await tester.binding.setSurfaceSize(const Size(1000, 800));
      try {
        final editor = continuous
            ? ContinuousNotebookEditorScreen(
                storage: data.$2,
                notebookId: data.$3.id,
                notebookTitle: data.$3.title,
                initialPageId: data.$3.pages.single.id,
                onSaved: () {},
                onAutoSync: () async => null,
                onSwitchToSinglePage: (_) async {})
            : NotebookInkEditorScreen(
                storage: data.$2,
                notebookId: data.$3.id,
                notebookTitle: data.$3.title,
                pageId: data.$3.pages.single.id,
                onSaved: () {},
                onAutoSync: () async => null);
        await tester.pumpWidget(MaterialApp(
            home: Column(children: [
          const WritingModeTabsHeader(child: Text('Abas do caderno')),
          Expanded(child: editor),
        ])));
        await settleIO(tester);
        final controller =
            tester.widget<EditorToolbar>(find.byType(EditorToolbar)).controller;
        controller.begin(const PointerDownEvent(
            pointer: 55,
            kind: PointerDeviceKind.stylus,
            position: Offset(100, 100),
            pressure: .5));
        controller.update(const PointerMoveEvent(
            pointer: 55,
            kind: PointerDeviceKind.stylus,
            position: Offset(140, 120),
            pressure: .5));
        controller.end(
            const PointerUpEvent(pointer: 55, kind: PointerDeviceKind.stylus));
        await tester.pump();
        expect(controller.canUndo, isTrue);
        expect(find.byType(AppBar), findsOneWidget);
        await tester.tap(find.byTooltip('Modo de escrita').first);
        await tester.pumpAndSettle();
        expect(find.byType(AppBar), findsNothing);
        expect(find.text('Abas do caderno'), findsNothing);
        expect(find.byTooltip('Mostrar menus'), findsOneWidget);
        expect(
            tester.widget<EditorToolbar>(find.byType(EditorToolbar)).controller,
            same(controller));
        expect(controller.canUndo, isTrue);
        await tester.tap(find.byTooltip('Mostrar menus'));
        await tester.pumpAndSettle();
        expect(find.byType(AppBar), findsOneWidget);
        expect(find.text('Abas do caderno'), findsOneWidget);
        expect(controller.strokes, hasLength(1));
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await tester.runAsync(() => data.$1.delete(recursive: true));
        debugDefaultTargetPlatformOverride = null;
        await tester.binding.setSurfaceSize(null);
      }
    });
  }

  testWidgets('barra compacta permite favoritos e salva só no Android',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final data = (await tester.runAsync(() async {
      final dir =
          await Directory.systemTemp.createTemp('inksync-toolbar-layout-');
      final storage =
          NotebookStorage(documentsDirectoryProvider: () async => dir);
      await storage.saveDeviceState('toolbar:windows', {
        'hidden': ['draw']
      });
      return (dir, storage);
    }))!;
    ToolbarArrangement? current;
    await tester.binding.setSurfaceSize(const Size(1000, 800));
    try {
      Widget screen(Key key) => MaterialApp(
              home: Scaffold(
                  body: ToolbarCustomization(
            key: key,
            storage: data.$2,
            builder: (_, settings, configure) {
              current = settings;
              return TextButton(
                  onPressed: configure, child: const Text('Configurar'));
            },
          )));
      await tester.pumpWidget(screen(const ValueKey('first')));
      await settleIO(tester);
      await tester.tap(find.text('Configurar'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Usar barra compacta'));
      await tester.pump();
      final favorites = find.widgetWithText(ListTile, 'Canetas favoritas');
      await tester.ensureVisible(favorites);
      await tester
          .tap(find.descendant(of: favorites, matching: find.byType(Checkbox)));
      await tester.tap(find.text('Salvar'));
      await settleIO(tester);
      expect(current!.compact, isTrue);
      expect(current!.hidden, isNot(contains('favorites')));
      expect(current!.hidden, contains('images'));
      await tester.pumpWidget(screen(const ValueKey('reopen')));
      await settleIO(tester);
      expect(current!.compact, isTrue);
      expect(current!.hidden, isNot(contains('favorites')));
      expect(
          (await tester.runAsync(
              () => data.$2.loadDeviceState('toolbar:windows')))!['hidden'],
          ['draw']);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() => data.$1.delete(recursive: true));
      debugDefaultTargetPlatformOverride = null;
      await tester.binding.setSurfaceSize(null);
    }
  });

  testWidgets('ferramentas ocultas continuam disponíveis no menu compacto',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final controller = InkController();
    await tester.binding.setSurfaceSize(const Size(1000, 800));
    try {
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: Align(
        alignment: Alignment.bottomCenter,
        child: EditorToolbar(
            controller: controller, onClear: () {}, onInsertImage: () {}),
      ))));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Mais ferramentas'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Personalizar barra'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Usar barra compacta'));
      await tester.tap(find.text('Salvar'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Marca-texto'), findsNothing);
      expect(
          tester
              .getSize(find.byKey(const ValueKey('touch-editor-toolbar')))
              .width,
          lessThanOrEqualTo(620));
      await tester.tap(find.byTooltip('Mais ferramentas'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Marca-texto'));
      await tester.pumpAndSettle();
      expect(controller.tool, EditorTool.highlighter);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
      debugDefaultTargetPlatformOverride = null;
      await tester.binding.setSurfaceSize(null);
    }
  });
}
