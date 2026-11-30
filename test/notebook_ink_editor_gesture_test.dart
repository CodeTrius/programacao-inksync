import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inksync/src/editor/ink_canvas.dart';
import 'package:inksync/src/editor/editor_toolbar.dart';
import 'package:inksync/src/editor/ink_controller.dart';
import 'package:inksync/src/editor/ink_image_layer.dart';
import 'package:inksync/src/editor/notebook_ink_editor_screen.dart';
import 'package:inksync/src/model/ink_document.dart';
import 'package:inksync/src/model/notebook_library.dart';
import 'package:inksync/src/storage/notebook_storage.dart';

void main() {
  const Key navigationKey = ValueKey<String>('editor-navigation-surface');
  const Key transformKey = ValueKey<String>('editor-page-transform');

  late Directory temporaryDirectory;
  late NotebookStorage storage;
  late InkNotebook notebook;

  setUp(() async {
    temporaryDirectory =
        await Directory.systemTemp.createTemp('inksync-editor-gesture-test-');
    storage = NotebookStorage(
      documentsDirectoryProvider: () async => temporaryDirectory,
    );
    final library = await storage.loadLibrary();
    notebook = library.notebooks.single;
  });

  tearDown(() async {
    debugDefaultTargetPlatformOverride = null;
    if (await temporaryDirectory.exists()) {
      await temporaryDirectory.delete(recursive: true);
    }
  });

  Future<void> openEditor(
    WidgetTester tester,
    TargetPlatform platform,
  ) async {
    debugDefaultTargetPlatformOverride = platform;
    await tester.binding.setSurfaceSize(const Size(800, 600));
    await tester.pumpWidget(
      MaterialApp(
        home: NotebookInkEditorScreen(
          storage: storage,
          notebookId: notebook.id,
          notebookTitle: notebook.title,
          pageId: notebook.pages.single.id,
          onSaved: () {},
          onAutoSync: () async => null,
        ),
      ),
    );
    for (int attempt = 0;
        attempt < 30 && find.byKey(navigationKey).evaluate().isEmpty;
        attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(find.byKey(navigationKey), findsOneWidget);
  }

  Matrix4 pageMatrix(WidgetTester tester) =>
      tester.widget<Transform>(find.byKey(transformKey)).transform.clone();

  double pageScale(WidgetTester tester) => pageMatrix(tester).storage[0].abs();

  testWidgets('pinta o papel atrás das imagens e a tinta à frente',
      (WidgetTester tester) async {
    await openEditor(tester, TargetPlatform.windows);

    final Element imageLayer = tester.element(find.byType(InkImageLayer));
    final Stack pageStack = imageLayer.findAncestorWidgetOfExactType<Stack>()!;
    final int paperIndex = pageStack.children.indexWhere(
      (Widget child) => child.key == const ValueKey<String>('ink-paper-layer'),
    );
    final int imageIndex = pageStack.children.indexWhere(
      (Widget child) => child is InkImageLayer,
    );
    final int inkIndex = pageStack.children.indexWhere(
      (Widget child) {
        if (child is! IgnorePointer || child.child is! InkCanvasLayer) {
          return false;
        }
        final InkCanvasLayer paint = child.child! as InkCanvasLayer;
        return paint.painter.paintInk;
      },
    );

    expect(paperIndex, greaterThanOrEqualTo(0));
    expect(imageIndex, greaterThan(paperIndex));
    expect(inkIndex, greaterThan(imageIndex));
    expect((pageStack.children[inkIndex] as IgnorePointer).ignoring, isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('arrasta a imagem quando a ferramenta de imagem está ativa',
      (WidgetTester tester) async {
    final InkController controller = InkController()
      ..load(
        const <InkStroke>[],
        imageBlocks: const <InkImageBlock>[
          InkImageBlock(
            id: 'image-block-move',
            assetId: 'image-asset-move',
            sourceName: 'foto.png',
            dx: 50,
            dy: 60,
            width: 300,
            height: 200,
          ),
        ],
        canvasSize: const Size(800, 600),
      )
      ..selectTool(EditorTool.image);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 800,
          height: 600,
          child: InkImageLayer(storage: storage, controller: controller),
        ),
      ),
    );
    await tester.pump();

    final Finder imageGesture = find
        .descendant(
          of: find.byType(InkImageLayer),
          matching: find.byType(GestureDetector),
        )
        .first;
    await tester.drag(imageGesture, const Offset(45, 35));
    await tester.pump();

    expect(controller.imageBlocks.single.dx, greaterThan(50));
    expect(controller.imageBlocks.single.dy, greaterThan(60));
  });

  testWidgets('um dedo move e dois dedos ampliam no tablet',
      (WidgetTester tester) async {
    await openEditor(tester, TargetPlatform.android);

    final Finder navigation = find.byKey(navigationKey);
    final Offset center = tester.getCenter(navigation);
    final Matrix4 beforePan = pageMatrix(tester);
    await tester.drag(navigation, const Offset(-120, -90));
    await tester.pump();
    final Matrix4 afterPan = pageMatrix(tester);
    expect(afterPan.getTranslation().x, lessThan(beforePan.getTranslation().x));
    expect(afterPan.getTranslation().y, lessThan(beforePan.getTranslation().y));

    final double beforeScale = pageScale(tester);
    final TestGesture first = await tester.startGesture(
      center - const Offset(45, 0),
      pointer: 11,
      kind: PointerDeviceKind.touch,
    );
    final TestGesture second = await tester.startGesture(
      center + const Offset(45, 0),
      pointer: 12,
      kind: PointerDeviceKind.touch,
    );
    await tester.pump();
    await first.moveTo(center - const Offset(120, 0));
    await second.moveTo(center + const Offset(120, 0));
    await tester.pump();
    await first.up();
    await second.up();
    expect(pageScale(tester), greaterThan(beforeScale));

    final TestGesture inwardFirst = await tester.startGesture(
      center - const Offset(120, 0),
      pointer: 13,
      kind: PointerDeviceKind.touch,
    );
    final TestGesture inwardSecond = await tester.startGesture(
      center + const Offset(120, 0),
      pointer: 14,
      kind: PointerDeviceKind.touch,
    );
    await tester.pump();
    await inwardFirst.moveTo(center - const Offset(25, 0));
    await inwardSecond.moveTo(center + const Offset(25, 0));
    await tester.pump();
    await inwardFirst.up();
    await inwardSecond.up();
    final double zoomedOutScale = pageScale(tester);
    expect(zoomedOutScale, lessThan(1));

    await tester.drag(navigation, const Offset(35, 25));
    await tester.pump();
    expect(pageScale(tester), closeTo(zoomedOutScale, 0.000001));

    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets(
      'rodinha rola durante a digitação e com imagem sem desbloquear a tela',
      (tester) async {
    try {
      await openEditor(tester, TargetPlatform.windows);
      await tester.tap(find.byTooltip('Prender tela para escrever'));
      await tester.pump();
      final navigation = find.byKey(navigationKey);
      await tester.tapAt(tester.getCenter(navigation));
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'Texto preservado');
      final before = pageMatrix(tester);
      // Even over the focused text field, the wheel should scroll the page.
      await tester.sendEventToBinding(PointerScrollEvent(
          position:
              tester.getTopLeft(find.byType(TextField)) + const Offset(20, 10),
          scrollDelta: const Offset(0, 100)));
      await tester.pump();
      expect(pageMatrix(tester).getTranslation().y,
          closeTo(before.getTranslation().y - 100, .001));
      expect(pageScale(tester), before.storage[0]);
      expect(find.byTooltip('Desbloquear tela para mover'), findsOneWidget);
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
          'Texto preservado');
      await tester.sendEventToBinding(PointerScrollEvent(
          position: tester.getCenter(navigation),
          scrollDelta: const Offset(0, -100)));
      await tester.pump();
      expect(pageMatrix(tester), before);
      final controller =
          tester.widget<EditorToolbar>(find.byType(EditorToolbar)).controller;
      controller.selectTool(EditorTool.image);
      await tester.pump();
      await tester.sendEventToBinding(PointerScrollEvent(
          position: tester.getCenter(navigation),
          scrollDelta: const Offset(0, 100)));
      await tester.pump();
      expect(pageMatrix(tester).getTranslation().y,
          lessThan(before.getTranslation().y));
      expect(pageScale(tester), before.storage[0]);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      for (int i = 0; i < 20; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 20));
      }
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('roda move e Ctrl+roda amplia e reduz no Windows',
      (WidgetTester tester) async {
    await openEditor(tester, TargetPlatform.windows);
    await tester.tap(find.byTooltip('Prender tela para escrever'));
    await tester.pump();

    final Finder navigation = find.byKey(navigationKey);
    final Offset center = tester.getCenter(navigation);
    expect(find.byTooltip('Desbloquear tela para mover'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('editor-text-placement-surface')),
      findsOneWidget,
    );
    await tester.tapAt(center);
    await tester.pump();
    expect(find.byType(TextField), findsOneWidget);

    await tester.tap(find.byTooltip('Desbloquear tela para mover'));
    await tester.pump();
    expect(find.byTooltip('Prender tela para escrever'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('editor-text-placement-surface')),
      findsNothing,
    );
    final Matrix4 beforePan = pageMatrix(tester);
    final TestGesture mouse = await tester.startGesture(
      center,
      pointer: 21,
      kind: PointerDeviceKind.mouse,
    );
    await mouse.moveBy(const Offset(-140, -100));
    await tester.pump();
    await mouse.up();
    final Matrix4 afterPan = pageMatrix(tester);
    expect(afterPan.getTranslation().x, lessThan(beforePan.getTranslation().x));
    expect(afterPan.getTranslation().y, lessThan(beforePan.getTranslation().y));

    final double scaleBeforeWheel = pageScale(tester);
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: center,
        scrollDelta: const Offset(0, 100),
      ),
    );
    await tester.pump();
    expect(pageScale(tester), closeTo(scaleBeforeWheel, 0.000001));
    expect(
      pageMatrix(tester).getTranslation().y,
      lessThan(afterPan.getTranslation().y),
    );

    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: center,
        scrollDelta: const Offset(0, 5000),
      ),
    );
    await tester.pump();
    final Matrix4 atBottom = pageMatrix(tester);
    final double visiblePageBottom =
        atBottom.getTranslation().y + 48 + 1900 * scaleBeforeWheel;
    expect(visiblePageBottom, lessThan(500));

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);

    for (int index = 0; index < 40; index++) {
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: center,
          scrollDelta: const Offset(0, 100),
        ),
      );
    }
    await tester.pump();
    final double minimumScale = pageScale(tester);
    expect(minimumScale, lessThan(0.9));
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: center,
        scrollDelta: const Offset(0, 100),
      ),
    );
    await tester.pump();
    expect(pageScale(tester), minimumScale);

    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: center,
        scrollDelta: const Offset(0, -100),
      ),
    );
    await tester.pump();
    expect(pageScale(tester), greaterThan(minimumScale));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);

    final TestGesture mouseAfterZoomOut = await tester.startGesture(
      center,
      pointer: 22,
      kind: PointerDeviceKind.mouse,
    );
    await mouseAfterZoomOut.moveBy(const Offset(30, 20));
    await tester.pump();
    await mouseAfterZoomOut.up();
    expect(pageScale(tester), greaterThan(minimumScale));
    await tester.pump(const Duration(milliseconds: 350));

    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
  });
}
