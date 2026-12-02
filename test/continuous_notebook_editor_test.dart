import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inksync/src/editor/continuous_notebook_editor_screen.dart';
import 'package:inksync/src/editor/ink_canvas.dart';
import 'package:inksync/src/editor/ink_controller.dart';
import 'package:inksync/src/editor/editor_toolbar.dart';
import 'package:inksync/src/editor/writing_zoom_window.dart';
import 'package:inksync/src/model/ink_document.dart';
import 'package:inksync/src/model/notebook_library.dart';
import 'package:inksync/src/storage/notebook_storage.dart';
import 'package:inksync/src/sync/back4app_sync_service.dart';

void main() {
  late Directory temporaryDirectory;
  late NotebookStorage storage;
  late InkNotebook notebook;

  setUp(() async {
    temporaryDirectory =
        await Directory.systemTemp.createTemp('inksync-continuous-test-');
    storage = NotebookStorage(
      documentsDirectoryProvider: () async => temporaryDirectory,
    );
    final InkLibrary library = await storage.loadLibrary();
    notebook = library.notebooks.single;
    await storage.createPage(notebook.id);
  });

  tearDown(() async {
    debugDefaultTargetPlatformOverride = null;
    for (int attempt = 0; attempt < 10; attempt++) {
      try {
        if (await temporaryDirectory.exists()) {
          await temporaryDirectory.delete(recursive: true);
        }
        break;
      } on FileSystemException {
        await Future<void>.delayed(const Duration(milliseconds: 80));
      }
    }
  });

  testWidgets('janela ampliada posiciona em outra página e salva somente nela',
      (WidgetTester tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await tester.binding.setSurfaceSize(const Size(800, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
    final List<InkPageSummary> pages = (await tester.runAsync(() => storage.loadLibrary()))!.notebooks.single.pages;
    int savedCalls = 0;
    await tester.pumpWidget(MaterialApp(home: ContinuousNotebookEditorScreen(
      storage: storage, notebookId: notebook.id, notebookTitle: notebook.title,
      initialPageId: pages.first.id, onSaved: () => savedCalls++,
      onAutoSync: () async => null, onSwitchToSinglePage: (_) async {},
    )));
    const Key listKey = ValueKey<String>('continuous-page-list');
    for (int attempt = 0; attempt < 40 && find.byKey(listKey).evaluate().isEmpty; attempt++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    await tester.tap(find.byTooltip('Mais ferramentas'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Escrita ampliada'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Posicionar janela na folha'));
    await tester.pump();
    final Finder firstPage = find.byKey(ValueKey<String>('continuous-page-${pages.first.id}'));
    final ListView list = tester.widget<ListView>(find.byKey(listKey));
    list.controller!.jumpTo(tester.getSize(firstPage).height);
    await tester.pumpAndSettle();
    final Finder secondInk = find.byKey(ValueKey<String>('continuous-page-ink-${pages.last.id}'));
    final Offset target = tester.getTopLeft(secondInk) + const Offset(100, 100);
    final Offset expected = tester.renderObject<RenderBox>(secondInk).globalToLocal(target);
    await tester.tapAt(target);
    await tester.pumpAndSettle();
    final WritingZoomWindow window = tester.widget<WritingZoomWindow>(find.byType(WritingZoomWindow));
    expect(window.window.picking, isFalse);
    expect(window.window.origin.dx, closeTo(expected.dx, 0.01));
    expect(window.window.origin.dy, closeTo(expected.dy, 0.01));
    expect(window.controller.strokes, isEmpty);
    final Offset input = tester.getTopLeft(find.byKey(const ValueKey<String>('writing-window-input')));
    final TestGesture pen = await tester.startGesture(input + const Offset(50, 40), kind: PointerDeviceKind.stylus);
    await pen.moveTo(input + const Offset(100, 50)); await pen.up();
    expect(window.controller.strokes, hasLength(1));
    for (int attempt = 0; attempt < 250 && savedCalls == 0; attempt++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(savedCalls, 1);
    expect((await tester.runAsync(() => storage.loadPage(pages.first.id)))!.strokes, isEmpty);
    expect((await tester.runAsync(() => storage.loadPage(pages.last.id)))!.strokes, hasLength(1));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('mostra as páginas, rola com a mão e escreve com a caneta',
      (WidgetTester tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await tester.binding.setSurfaceSize(const Size(800, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));

    await tester.pumpWidget(
      MaterialApp(
        home: ContinuousNotebookEditorScreen(
          storage: storage,
          notebookId: notebook.id,
          notebookTitle: notebook.title,
          initialPageId: notebook.pages.single.id,
          onSaved: () {},
          onAutoSync: () async => null,
          onSwitchToSinglePage: (_) async {},
        ),
      ),
    );

    const Key listKey = ValueKey<String>('continuous-page-list');
    final Key inkKey =
        ValueKey<String>('continuous-page-ink-${notebook.pages.single.id}');
    for (int attempt = 0;
        attempt < 30 && find.byKey(listKey).evaluate().isEmpty;
        attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }

    expect(find.byKey(listKey), findsOneWidget);
    expect(find.byKey(inkKey), findsOneWidget);
    expect(find.text('100%'), findsOneWidget);

    final Offset inkPoint =
        tester.getTopLeft(find.byKey(inkKey)) + const Offset(260, 230);
    final TestGesture stylus = await tester.startGesture(
      inkPoint,
      pointer: 31,
      kind: PointerDeviceKind.stylus,
    );
    await stylus.moveBy(const Offset(70, 45));
    await stylus.up();
    await tester.pump();
    final CustomPaint paintedPage = tester.widget<CustomPaint>(
      find
          .descendant(
            of: find.byKey(inkKey),
            matching: find.byWidgetPredicate(
              (Widget widget) =>
                  widget is CustomPaint &&
                  widget.painter is InkCanvasPainter &&
                  (widget.painter! as InkCanvasPainter).paintInk,
            ),
          )
          .first,
    );
    expect((paintedPage.painter! as InkCanvasPainter).strokes, hasLength(1));

    final ListView list = tester.widget<ListView>(find.byKey(listKey));
    expect(list.controller!.offset, 0);
    await tester.drag(find.byKey(listKey), const Offset(0, -190));
    await tester.pump();
    expect(list.controller!.offset, greaterThan(0));

    final TestGesture first = await tester.startGesture(
      const Offset(310, 250),
      pointer: 41,
      kind: PointerDeviceKind.touch,
    );
    final TestGesture second = await tester.startGesture(
      const Offset(490, 250),
      pointer: 42,
      kind: PointerDeviceKind.touch,
    );
    await tester.pump();
    await first.moveTo(const Offset(230, 250));
    await second.moveTo(const Offset(570, 250));
    await tester.pump();
    await first.up();
    await second.up();
    await tester.pump();

    expect(find.text('100%'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
  });

  for (final laterPage in [false, true]) {
    testWidgets('pinça ancora a folha nos dois eixos sem salto: página posterior=$laterPage',
        (WidgetTester tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await tester.binding.setSurfaceSize(const Size(800, 850));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final pages = (await tester.runAsync(() => storage.loadLibrary()))!
          .notebooks.single.pages;
      final pageId = laterPage ? pages.last.id : pages.first.id;
      await tester.pumpWidget(MaterialApp(home: ContinuousNotebookEditorScreen(
        storage: storage, notebookId: notebook.id, notebookTitle: notebook.title,
        initialPageId: pages.first.id, onSaved: () {},
        onAutoSync: () async => null, onSwitchToSinglePage: (_) async {},
      )));
      final listFinder = find.byKey(const ValueKey('continuous-page-list'));
      for (var i = 0; i < 80 && listFinder.evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
      await tester.pumpAndSettle();
      final scroll = tester.widget<ListView>(listFinder).controller!;
      final firstHeight = tester.getSize(find.byKey(
          ValueKey('continuous-page-${pages.first.id}'))).height;
      scroll.jumpTo((laterPage ? firstHeight : 0) + 180);
      await tester.pumpAndSettle();
      final ink = find.byKey(ValueKey('continuous-page-ink-$pageId'));
      var focal = tester.getTopLeft(listFinder) + const Offset(420, 280);
      final pointOnPaper = tester.renderObject<RenderBox>(ink).globalToLocal(focal);
      final first = await tester.startGesture(focal - const Offset(90, 0),
          pointer: 101, kind: PointerDeviceKind.touch);
      final second = await tester.startGesture(focal + const Offset(90, 0),
          pointer: 102, kind: PointerDeviceKind.touch);
      await tester.pump();
      void checkAnchor() {
        final actual = tester.renderObject<RenderBox>(ink).localToGlobal(pointOnPaper);
        expect(actual.dx, closeTo(focal.dx, 1));
        expect(actual.dy, closeTo(focal.dy, 1));
        expect(scroll.position.outOfRange, isFalse);
      }
      // Several pointer events in one frame must use one stable initial anchor.
      for (final halfDistance in [130.0, 175.0, 140.0, 100.0]) {
        focal += const Offset(-3, 4);
        await first.moveTo(focal - Offset(halfDistance, 0));
        await second.moveTo(focal + Offset(halfDistance, 0));
        await tester.pump(const Duration(milliseconds: 16));
        checkAnchor();
        await tester.pump(const Duration(milliseconds: 160));
        checkAnchor();
      }
      // The remaining finger cannot resume the pre-pinch scroll drag.
      await first.up();
      await tester.pump();
      final releasedPosition = tester.renderObject<RenderBox>(ink).localToGlobal(pointOnPaper);
      await second.moveBy(const Offset(60, -60));
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.renderObject<RenderBox>(ink).localToGlobal(pointOnPaper), releasedPosition);
      await second.up();
      await tester.pumpAndSettle();
      expect(tester.renderObject<RenderBox>(ink).localToGlobal(pointOnPaper), releasedPosition);
      // A fresh one-finger drag is still available after the pinch ends.
      final offset = scroll.offset;
      await tester.drag(listFinder, const Offset(0, -100));
      await tester.pumpAndSettle();
      expect(scroll.offset, greaterThan(offset));
      final center = tester.getTopLeft(listFinder) + const Offset(400, 250);
      final limitFirst = await tester.startGesture(center - const Offset(90, 0),
          pointer: 103, kind: PointerDeviceKind.touch);
      final limitSecond = await tester.startGesture(center + const Offset(90, 0),
          pointer: 104, kind: PointerDeviceKind.touch);
      await tester.pump();
      for (final distance in [1000.0, 5.0, 100.0]) {
        await limitFirst.moveTo(center - Offset(distance, 0));
        await limitSecond.moveTo(center + Offset(distance, 0));
        await tester.pump(const Duration(milliseconds: 16));
        expect(scroll.position.outOfRange, isFalse);
        final atFrameEnd = scroll.offset;
        for (final view in tester.widgetList<SingleChildScrollView>(
            find.descendant(of: listFinder, matching: find.byType(SingleChildScrollView)))) {
          if (view.controller?.hasClients == true) {
            expect(view.controller!.position.outOfRange, isFalse);
          }
        }
        await tester.pump(const Duration(milliseconds: 200));
        expect(scroll.offset, atFrameEnd);
      }
      await limitFirst.up();
      await limitSecond.up();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('preserva posição e zoom quando a sincronização atualiza a tela',
      (WidgetTester tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await tester.binding.setSurfaceSize(const Size(800, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
    int syncCalls = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: ContinuousNotebookEditorScreen(
          storage: storage,
          notebookId: notebook.id,
          notebookTitle: notebook.title,
          initialPageId: notebook.pages.single.id,
          rootPagesOnly: true,
          onSaved: () {},
          onAutoSync: () async {
            syncCalls++;
            return SyncOutcome.downloaded;
          },
          onSwitchToSinglePage: (_) async {},
        ),
      ),
    );
    const Key listKey = ValueKey<String>('continuous-page-list');
    for (int attempt = 0;
        attempt < 30 && find.byKey(listKey).evaluate().isEmpty;
        attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }

    ListView list = tester.widget<ListView>(find.byKey(listKey));
    await tester.drag(find.byKey(listKey), const Offset(0, -240));
    await tester.pump();
    await tester.tap(find.byTooltip('Zoom da página'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('100%').last);
    await tester.pumpAndSettle();
    final TestGesture first = await tester.startGesture(
      const Offset(320, 240),
      pointer: 71,
      kind: PointerDeviceKind.touch,
    );
    final TestGesture second = await tester.startGesture(
      const Offset(480, 240),
      pointer: 72,
      kind: PointerDeviceKind.touch,
    );
    await first.moveTo(const Offset(250, 240));
    await second.moveTo(const Offset(550, 240));
    await tester.pump();
    await first.up();
    await second.up();
    await tester.pump();
    list = tester.widget<ListView>(find.byKey(listKey));
    final double beforeOffset = list.controller!.offset;
    final String zoomLabel = tester
        .widget<Text>(find.byWidgetPredicate(
          (Widget widget) =>
              widget is Text && (widget.data?.endsWith('%') ?? false),
        ))
        .data!;
    expect(zoomLabel, isNot('100%'));

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    for (int attempt = 0; attempt < 40; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump();
      if (syncCalls > 0 && find.byKey(listKey).evaluate().isNotEmpty) break;
    }
    await tester.pump();

    list = tester.widget<ListView>(find.byKey(listKey));
    expect(list.controller!.offset, closeTo(beforeOffset, 2));
    expect(find.text(zoomLabel), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('carrega somente as páginas da pasta ou do PDF aberto',
      (WidgetTester tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await tester.binding.setSurfaceSize(const Size(800, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
    final InkPageFolder folder = (await tester.runAsync(
      () => storage.createFolder(notebook.id, 'Pasta A'),
    ))!;
    final InkPageSummary folderPage = (await tester.runAsync(
      () => storage.createPage(notebook.id, folderId: folder.id),
    ))!;

    await tester.pumpWidget(
      MaterialApp(
        home: ContinuousNotebookEditorScreen(
          storage: storage,
          notebookId: notebook.id,
          notebookTitle: notebook.title,
          initialPageId: folderPage.id,
          folderId: folder.id,
          onSaved: () {},
          onAutoSync: () async => null,
          onSwitchToSinglePage: (_) async {},
        ),
      ),
    );
    const Key listKey = ValueKey<String>('continuous-page-list');
    for (int attempt = 0;
        attempt < 30 && find.byKey(listKey).evaluate().isEmpty;
        attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(
      find.byKey(ValueKey<String>('continuous-page-${folderPage.id}')),
      findsOneWidget,
    );
    expect(
      find.byKey(
          ValueKey<String>('continuous-page-${notebook.pages.single.id}')),
      findsNothing,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    final List<InkPageSummary> pdfPages = (await tester.runAsync(
      () => storage.createPdfPages(
        notebook.id,
        backgrounds: const <PdfPageBackground>[
          PdfPageBackground(
            assetId: 'pdf-scope-123456',
            pageNumber: 1,
            pageWidth: 595,
            pageHeight: 842,
            sourceName: 'Escopo.pdf',
          ),
        ],
      ),
    ))!;
    await tester.pumpWidget(
      MaterialApp(
        home: ContinuousNotebookEditorScreen(
          storage: storage,
          notebookId: notebook.id,
          notebookTitle: notebook.title,
          initialPageId: pdfPages.single.id,
          pdfAssetId: 'pdf-scope-123456',
          onSaved: () {},
          onAutoSync: () async => null,
          onSwitchToSinglePage: (_) async {},
        ),
      ),
    );
    for (int attempt = 0;
        attempt < 100 && find.byKey(listKey).evaluate().isEmpty;
        attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump();
    }
    expect(find.byKey(listKey), findsOneWidget);
    expect(
      find.byKey(ValueKey<String>('continuous-page-${pdfPages.single.id}')),
      findsOneWidget,
    );
    expect(
      find.byKey(ValueKey<String>('continuous-page-${folderPage.id}')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey<String>('continuous-auto-add-footer')),
      findsNothing,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('puxar no fim cria uma página na raiz',
      (WidgetTester tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await tester.binding.setSurfaceSize(const Size(800, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
    int savedCalls = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: ContinuousNotebookEditorScreen(
          storage: storage,
          notebookId: notebook.id,
          notebookTitle: notebook.title,
          initialPageId: notebook.pages.single.id,
          rootPagesOnly: true,
          onSaved: () => savedCalls++,
          onAutoSync: () async => null,
          onSwitchToSinglePage: (_) async {},
        ),
      ),
    );
    const Key listKey = ValueKey<String>('continuous-page-list');
    for (int attempt = 0;
        attempt < 30 && find.byKey(listKey).evaluate().isEmpty;
        attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }

    final ListView list = tester.widget<ListView>(find.byKey(listKey));
    for (int attempt = 0; attempt < 3; attempt++) {
      list.controller!.jumpTo(list.controller!.position.maxScrollExtent);
      await tester.pump();
    }
    expect(
      find.byKey(const ValueKey<String>('continuous-auto-add-footer')),
      findsOneWidget,
    );
    await tester.drag(find.byKey(listKey), const Offset(0, -140));
    await tester.pump();

    final saveWait = Stopwatch()..start();
    while (savedCalls == 0 && saveWait.elapsed < const Duration(seconds: 10)) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }

    final InkLibrary current = (await tester.runAsync(storage.loadLibrary))!;
    final List<InkPageSummary> rootPages = current.notebooks.single.pages
        .where((InkPageSummary page) => page.folderId == null)
        .toList();
    expect(rootPages, hasLength(3));
    expect(rootPages.last.title, 'Página 3');
    expect(savedCalls, 1);
    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('puxar no fim cria a página dentro da pasta atual',
      (WidgetTester tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await tester.binding.setSurfaceSize(const Size(800, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
    final InkPageFolder folder = (await tester.runAsync(
      () => storage.createFolder(notebook.id, 'Pasta do gesto'),
    ))!;
    final InkPageSummary folderPage = (await tester.runAsync(
      () => storage.createPage(notebook.id, folderId: folder.id),
    ))!;
    int savedCalls = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: ContinuousNotebookEditorScreen(
          storage: storage,
          notebookId: notebook.id,
          notebookTitle: notebook.title,
          initialPageId: folderPage.id,
          folderId: folder.id,
          onSaved: () => savedCalls++,
          onAutoSync: () async => null,
          onSwitchToSinglePage: (_) async {},
        ),
      ),
    );
    const Key listKey = ValueKey<String>('continuous-page-list');
    for (int attempt = 0;
        attempt < 30 && find.byKey(listKey).evaluate().isEmpty;
        attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }

    final ListView list = tester.widget<ListView>(find.byKey(listKey));
    for (int attempt = 0; attempt < 3; attempt++) {
      list.controller!.jumpTo(list.controller!.position.maxScrollExtent);
      await tester.pump();
    }
    expect(
      find.byKey(const ValueKey<String>('continuous-auto-add-footer')),
      findsOneWidget,
    );
    await tester.drag(find.byKey(listKey), const Offset(0, -140));
    await tester.pump();

    final saveWait = Stopwatch()..start();
    while (savedCalls == 0 && saveWait.elapsed < const Duration(seconds: 10)) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }

    final InkLibrary current = (await tester.runAsync(storage.loadLibrary))!;
    final List<InkPageSummary> folderPages = current.notebooks.single.pages
        .where((InkPageSummary page) => page.folderId == folder.id)
        .toList();
    expect(savedCalls, 1);
    expect(folderPages, hasLength(2));
    expect(folderPages.last.title, 'Página 2');
    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('alterna de contínua para única e volta para contínua',
      (WidgetTester tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await tester.binding.setSurfaceSize(const Size(900, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
    int singleModeCalls = 0;
    int continuousModeCalls = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: ContinuousNotebookEditorScreen(
          storage: storage,
          notebookId: notebook.id,
          notebookTitle: notebook.title,
          initialPageId: notebook.pages.single.id,
          rootPagesOnly: true,
          onSaved: () => continuousModeCalls++,
          onAutoSync: () async => null,
          onSwitchToSinglePage: (_) async {
            singleModeCalls++;
            await storage.setNotebookViewMode(
              notebook.id,
              NotebookViewMode.singlePage,
            );
          },
        ),
      ),
    );
    for (int attempt = 0;
        attempt < 40 &&
            find
                .byKey(const ValueKey<String>('continuous-page-list'))
                .evaluate()
                .isEmpty;
        attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }

    expect(find.byTooltip('Usar página única'), findsOneWidget);
    tester
        .widget<IconButton>(
          find.widgetWithIcon(IconButton, Icons.crop_portrait_outlined),
        )
        .onPressed!();
    for (int attempt = 0;
        attempt < 50 &&
            find.byTooltip('Usar rolagem contínua').evaluate().isEmpty;
        attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(singleModeCalls, 1);
    expect(find.byTooltip('Usar rolagem contínua'), findsOneWidget);
    for (int attempt = 0; attempt < 50; attempt++) {
      final Finder button =
          find.widgetWithIcon(IconButton, Icons.view_agenda_outlined);
      if (button.evaluate().isNotEmpty &&
          tester.widget<IconButton>(button).onPressed != null) {
        break;
      }
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.pump(const Duration(milliseconds: 350));

    tester
        .widget<IconButton>(
          find.widgetWithIcon(IconButton, Icons.view_agenda_outlined),
        )
        .onPressed!();
    for (int attempt = 0; attempt < 150; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
      if (continuousModeCalls > 0 &&
          find
              .byKey(const ValueKey<String>('continuous-page-list'))
              .evaluate()
              .isNotEmpty) {
        break;
      }
    }
    expect(
      find.byKey(const ValueKey<String>('continuous-page-list')),
      findsOneWidget,
    );
    expect(continuousModeCalls, 1);
    final InkNotebook updated =
        (await tester.runAsync(storage.loadLibrary))!.notebooks.single;
    expect(updated.viewMode, NotebookViewMode.continuousVertical);
    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('redimensiona só as páginas marcadas na rolagem contínua',
      (WidgetTester tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await tester.binding.setSurfaceSize(const Size(900, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
    await tester.runAsync(() => storage.createPage(notebook.id));
    final InkNotebook current =
        (await tester.runAsync(storage.loadLibrary))!.notebooks.single;
    final List<InkPageSummary> pages = current.pages
        .where((InkPageSummary page) => page.folderId == null)
        .toList();
    expect(pages, hasLength(3));
    int savedCalls = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: ContinuousNotebookEditorScreen(
          storage: storage,
          notebookId: current.id,
          notebookTitle: current.title,
          initialPageId: pages.first.id,
          rootPagesOnly: true,
          onSaved: () => savedCalls++,
          onAutoSync: () async => null,
          onSwitchToSinglePage: (_) async {},
        ),
      ),
    );
    for (int attempt = 0;
        attempt < 40 &&
            find.byTooltip('Tamanho das páginas').evaluate().isEmpty;
        attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }

    tester
        .widget<IconButton>(
          find.widgetWithIcon(IconButton, Icons.aspect_ratio_outlined),
        )
        .onPressed!();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('1 página(s) selecionada(s)'), findsOneWidget);
    await tester.tap(
      find.byKey(ValueKey<String>('continuous-size-page-${pages[1].id}')),
    );
    await tester.pump();
    expect(find.text('2 página(s) selecionada(s)'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey<String>('continuous-size-width')),
      '2100',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('continuous-size-height')),
      '2400',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Aplicar'));

    for (int attempt = 0; attempt < 150 && savedCalls == 0; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      // Advance Windows file-sharing retry timers as well as native I/O.
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(savedCalls, 1,
        reason: tester
            .widgetList<Text>(find.byType(Text))
            .map((Text text) => text.data)
            .whereType<String>()
            .join(' | '));
    expect(
      (await tester.runAsync(() => storage.loadPage(pages[0].id)))!
          .canvasSize(),
      const Size(2100, 2400),
    );
    expect(
      (await tester.runAsync(() => storage.loadPage(pages[1].id)))!
          .canvasSize(),
      const Size(2100, 2400),
    );
    expect(
      (await tester.runAsync(() => storage.loadPage(pages[2].id)))!
          .canvasSize(),
      const Size(1400, 1900),
    );
    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('rodinha rola com texto, imagem e laço; Ctrl+roda mantém o zoom',
      (WidgetTester tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    await tester.binding.setSurfaceSize(const Size(900, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));

    await tester.pumpWidget(
      MaterialApp(
        home: ContinuousNotebookEditorScreen(
          storage: storage,
          notebookId: notebook.id,
          notebookTitle: notebook.title,
          initialPageId: notebook.pages.single.id,
          rootPagesOnly: true,
          onSaved: () {},
          onAutoSync: () async => null,
          onSwitchToSinglePage: (_) async {},
        ),
      ),
    );
    const Key listKey = ValueKey<String>('continuous-page-list');
    for (int attempt = 0;
        attempt < 40 && find.byKey(listKey).evaluate().isEmpty;
        attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    final Offset center = tester.getCenter(find.byKey(listKey));
    final controller =
        tester.widget<EditorToolbar>(find.byType(EditorToolbar)).controller;
    final scroll = tester.widget<ListView>(find.byKey(listKey)).controller!;
    for (final tool in [EditorTool.text, EditorTool.image, EditorTool.lasso]) {
      controller.selectTool(tool);
      await tester.pump();
      final double start = scroll.offset;
      await tester.sendEventToBinding(PointerScrollEvent(
          position: center, scrollDelta: const Offset(0, 120)));
      await tester.pump();
      expect(scroll.offset, closeTo(start + 120, .001), reason: '$tool');
      await tester.sendEventToBinding(PointerScrollEvent(
          position: center, scrollDelta: const Offset(0, -120)));
      await tester.pump();
      expect(scroll.offset, closeTo(start, .001), reason: '$tool');
      expect(find.text('100%'), findsOneWidget);
    }
    controller.selectTool(EditorTool.text);
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: center,
        scrollDelta: const Offset(0, -100),
      ),
    );
    await tester.pump();
    expect(find.text('110%'), findsOneWidget);

    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: center,
        scrollDelta: const Offset(0, 100),
      ),
    );
    await tester.pump();
    int currentZoom() => int.parse(
          tester
              .widget<Text>(find.byWidgetPredicate(
                (Widget widget) =>
                    widget is Text && (widget.data?.endsWith('%') ?? false),
              ))
              .data!
              .replaceAll('%', ''),
        );
    expect(currentZoom(), lessThan(110));

    for (int index = 0; index < 30; index++) {
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: center,
          scrollDelta: const Offset(0, 100),
        ),
      );
    }
    await tester.pump();
    final int minimumZoom = currentZoom();
    expect(minimumZoom, lessThanOrEqualTo(26));
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: center,
        scrollDelta: const Offset(0, -100),
      ),
    );
    await tester.pump();
    expect(currentZoom(), greaterThan(minimumZoom));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('permite digitar no ponto clicado na rolagem contínua do Windows',
      (WidgetTester tester) async {
    int savedCalls = 0;
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    await tester.binding.setSurfaceSize(const Size(900, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));

    await tester.pumpWidget(
      MaterialApp(
        home: ContinuousNotebookEditorScreen(
          storage: storage,
          notebookId: notebook.id,
          notebookTitle: notebook.title,
          initialPageId: notebook.pages.single.id,
          rootPagesOnly: true,
          onSaved: () => savedCalls++,
          onAutoSync: () async => null,
          onSwitchToSinglePage: (_) async {},
        ),
      ),
    );
    const Key listKey = ValueKey<String>('continuous-page-list');
    for (int attempt = 0;
        attempt < 40 && find.byKey(listKey).evaluate().isEmpty;
        attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }

    expect(find.byTooltip('Digitar texto'), findsNothing);
    final Finder placement = find.byKey(
      ValueKey<String>(
        'continuous-desktop-text-${notebook.pages.single.id}',
      ),
    );
    expect(placement, findsOneWidget);
    for (int click = 0; click < 2; click++) {
      final mouse = await tester.startGesture(
          tester.getTopLeft(placement) + const Offset(160, 120),
          kind: PointerDeviceKind.mouse);
      await mouse.up();
      await tester.pump(const Duration(milliseconds: 80));
    }
    await tester.pump();
    expect(find.byType(TextField), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Texto no modo contínuo');
    expect(find.text('Texto no modo contínuo'), findsOneWidget);
    for (int attempt = 0; attempt < 80 && savedCalls == 0; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(savedCalls, 1);

    final InkDocument saved = (await tester
        .runAsync(() => storage.loadPage(notebook.pages.single.id)))!;
    expect(saved.textBlocks.single.text, 'Texto no modo contínuo');
    debugDefaultTargetPlatformOverride = null;
  });
}
