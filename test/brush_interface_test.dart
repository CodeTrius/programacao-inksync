import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/gestures.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inksync/src/editor/ink_canvas.dart';
import 'package:inksync/src/editor/ink_controller.dart';
import 'package:inksync/src/editor/pen_settings_sheet.dart';
import 'package:inksync/src/editor/desktop_editor_workspace.dart';
import 'package:inksync/src/interface/interface_settings.dart';
import 'package:inksync/src/interface/library_collection.dart';
import 'package:inksync/src/interface/library_cover.dart';
import 'package:inksync/src/model/ink_document.dart';
import 'package:inksync/src/model/pen_response.dart';
import 'package:inksync/src/storage/notebook_storage.dart';
import 'package:inksync/src/workspace/notebook_tabs.dart';

Future<Uint8List> render(InkStrokeStyle style, BrushAppearance brush,
    {double pressure = .8}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  InkCanvasPainter(
          strokes: [
        InkStroke(
            id: 'stroke',
            colorValue: 0xFF202124,
            width: 16,
            style: style,
            brush: brush,
            points: List.generate(
                40,
                (i) => InkPoint(
                    dx: 30 + i * 4,
                    dy: 35 + i * .8,
                    pressure: pressure,
                    tilt: 0,
                    timeMicros: i)))
      ],
          draftPoints: const [],
          draftColor: Colors.black,
          draftWidth: 1,
          paintPaper: false)
      .paint(canvas, const Size(240, 120));
  final picture = recorder.endRecording();
  final rendered = await picture.toImage(240, 120);
  try {
    return (await rendered.toByteData(format: ui.ImageByteFormat.rawRgba))!
        .buffer
        .asUint8List();
  } finally {
    rendered.dispose();
    picture.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Future<void> settleIO(WidgetTester tester) async {
    for (var i = 0; i < 40; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)));
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  test('caligrafia, grafite e pontas mudam os pixels do traço', () async {
    for (final pair in [
      (
        InkStrokeStyle.fountain,
        const BrushAppearance(angle: -60),
        const BrushAppearance(angle: 30)
      ),
      (
        InkStrokeStyle.fountain,
        const BrushAppearance(nibWidth: .4),
        const BrushAppearance(nibWidth: 2)
      ),
      (
        InkStrokeStyle.pencil,
        const BrushAppearance(grain: 0),
        const BrushAppearance(grain: 2)
      ),
      (
        InkStrokeStyle.pencil,
        const BrushAppearance(graphite: .3),
        const BrushAppearance(graphite: 2)
      ),
      (
        InkStrokeStyle.ballpoint,
        const BrushAppearance(nib: InkNib.round),
        const BrushAppearance(nib: InkNib.square)
      ),
    ]) {
      expect(await render(pair.$1, pair.$2),
          isNot(orderedEquals(await render(pair.$1, pair.$3))));
    }
    final light = await render(InkStrokeStyle.brush, const BrushAppearance(),
        pressure: .1);
    final heavy = await render(InkStrokeStyle.brush, const BrushAppearance(),
        pressure: 1);
    int count(Uint8List pixels) =>
        List.generate(pixels.length ~/ 4, (i) => pixels[i * 4 + 3])
            .where((a) => a > 20)
            .length;
    expect(count(heavy), greaterThan(count(light) * 3));
  });

  test('traços preservam a ponta ao duplicar, desfazer e reabrir', () {
    final ink = InkController()
      ..setPenStyle(InkStrokeStyle.brush)
      ..setPenResponse(const PenResponse(
          brush: BrushAppearance(nib: InkNib.square, grain: 1.7),
          smoothing: 0));
    ink.begin(const PointerDownEvent(
        kind: PointerDeviceKind.stylus, position: Offset(40, 40)));
    ink.update(const PointerMoveEvent(
        kind: PointerDeviceKind.stylus, position: Offset(80, 80)));
    ink.end(const PointerUpEvent(
        kind: PointerDeviceKind.stylus, position: Offset(80, 80)));
    final saved = ink.strokes.single;
    ink.selectTool(EditorTool.lasso);
    ink.begin(const PointerDownEvent(
        kind: PointerDeviceKind.mouse, position: Offset(10, 10)));
    for (final point in [
      const Offset(150, 10),
      const Offset(150, 150),
      const Offset(10, 150),
      const Offset(10, 10)
    ]) {
      ink.update(
          PointerMoveEvent(kind: PointerDeviceKind.mouse, position: point));
    }
    ink.end(const PointerUpEvent(
        kind: PointerDeviceKind.mouse, position: Offset(10, 10)));
    expect(ink.hasSelection, true);
    ink.duplicateSelection();
    expect(ink.strokes, hasLength(2));
    expect(ink.strokes.last.brush, saved.brush);
    ink.undo();
    ink.redo();
    final page = InkDocument(
        id: 'p',
        title: 'P',
        strokes: ink.strokes,
        updatedAt: DateTime.now().toUtc());
    expect(InkDocument.decode(page.encode()).strokes.last.brush, saved.brush);
    expect(InkStroke.fromJson(saved.toJson()..remove('brush')).brush,
        const BrushAppearance());
    ink.dispose();
  });

  testWidgets('amostras e controles de ponta funcionam em tela estreita',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(380, 800));
    final ink = InkController();
    await tester.pumpWidget(MaterialApp(
        theme: inkSyncTheme(Brightness.light),
        home: Scaffold(
            body: Builder(
                builder: (context) => TextButton(
                    onPressed: () => showPenSettingsSheet(context, ink),
                    child: const Text('Abrir'))))));
    await tester.tap(find.text('Abrir'));
    await tester.pumpAndSettle();
    final brush = find.byKey(const ValueKey('pen-style-brush'));
    await tester.ensureVisible(brush);
    await tester.tap(brush);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('apply-pen')));
    await tester.pumpAndSettle();
    expect(ink.penStyle, InkStrokeStyle.brush);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    ink.dispose();
    await tester.binding.setSurfaceSize(null);
  });

  testWidgets('grade e lista persistem sem perder os cartões e menus',
      (tester) async {
    final data = (await tester.runAsync(() async {
      final directory =
          await Directory.systemTemp.createTemp('inksync-interface-');
      final storage =
          NotebookStorage(documentsDirectoryProvider: () async => directory);
      final settings = InterfaceSettings(storage);
      await settings.load();
      await settings.update(theme: ThemeMode.dark);
      return (directory, storage, settings);
    }))!;
    final (directory, storage, settings) = data;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: LibraryCollection(
                settings: settings,
                itemCount: 2,
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 260),
                itemBuilder: (_, i) => Card(
                        child: LibraryCardLayout(children: [
                      const Expanded(child: ColoredBox(color: Colors.blue)),
                      ListTile(
                          title: Text('Página $i'),
                          trailing: IconButton(
                              onPressed: () {},
                              icon: const Icon(Icons.more_horiz))),
                    ]))))));
    await tester.tap(find.byTooltip('Visualizar em lista'));
    await settleIO(tester);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('library-list')), findsOneWidget);
    expect(find.text('Página 0'), findsOneWidget);
    final restored = InterfaceSettings(storage);
    await tester.runAsync(restored.load);
    expect(restored.list, true);
    expect(restored.theme, ThemeMode.dark);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    settings.dispose();
    restored.dispose();
    await tester.runAsync(() => directory.delete(recursive: true));
  });

  testWidgets('capas e navegação desktop usam páginas existentes',
      (tester) async {
    final data = (await tester.runAsync(() async {
      final directory =
          await Directory.systemTemp.createTemp('inksync-sidebar-');
      final storage =
          NotebookStorage(documentsDirectoryProvider: () async => directory);
      final notebook = (await storage.loadLibrary()).notebooks.first;
      final next = await storage.createPage(notebook.id);
      return (directory, storage, notebook, next);
    }))!;
    final (directory, storage, notebook, next) = data;
    final ink = InkController();
    NotebookTarget? target;
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
    });
    await tester.pumpWidget(MaterialApp(
        home: WorkspaceTabScope(
            session: WorkspaceTabSession(),
            active: true,
            open: (value) async {
              target = value;
            },
            child: Scaffold(
                body: DesktopEditorWorkspace(
                    storage: storage,
                    ink: ink,
                    pageId: notebook.pages.first.id,
                    child: const Center(child: Text('Folha')))))));
    await settleIO(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text(next.title));
    await tester.pumpAndSettle();
    expect(target?.pageId, next.id);
    await tester.tap(find.byTooltip('Recolher navegação'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Mostrar navegação'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SizedBox(
                width: 200,
                height: 220,
                child: LibraryCover(
                    storage: storage,
                    entityId: notebook.id,
                    notebookId: notebook.id,
                    fallback: Colors.blue,
                    child: const Icon(Icons.book))))));
    await settleIO(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Personalizar capa'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pontos'));
    await tester.tap(find.text('Salvar'));
    await settleIO(tester);
    await tester.pumpAndSettle();
    expect(
        (await tester.runAsync(storage.loadResources))!
            .singleWhere((r) => r.kind == 'cover')
            .data['pattern'],
        2);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    ink.dispose();
    debugDefaultTargetPlatformOverride = null;
    await tester.binding.setSurfaceSize(null);
    await tester.runAsync(() => directory.delete(recursive: true));
  });
}
