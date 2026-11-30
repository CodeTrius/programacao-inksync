import 'dart:io';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inksync/src/editor/android_editor_scope.dart';
import 'package:inksync/src/editor/android_editor_workspace.dart';
import 'package:inksync/src/editor/editor_toolbar.dart';
import 'package:inksync/src/editor/finger_history_gestures.dart';
import 'package:inksync/src/editor/handwriting_conversion_dialog.dart';
import 'package:inksync/src/editor/handwriting_recognition_service.dart';
import 'package:inksync/src/editor/ink_controller.dart';
import 'package:inksync/src/editor/writing_window_controller.dart';
import 'package:inksync/src/editor/writing_zoom_window.dart';
import 'package:inksync/src/model/ink_document.dart';
import 'package:inksync/src/storage/android_editor_preferences.dart';
import 'package:inksync/src/storage/notebook_storage.dart';

class _MemoryPreferences extends AndroidEditorPreferences {
  @override
  Future<void> load() async {}
  @override
  Future<void> update({EditorDock? dock, bool? historyGestures}) async {
    this.dock = dock ?? this.dock;
    this.historyGestures = historyGestures ?? this.historyGestures;
    notifyListeners();
  }
}

void _draw(InkController ink, {Offset start = const Offset(100, 100)}) {
  ink.begin(PointerDownEvent(kind: PointerDeviceKind.stylus, position: start));
  ink.end(PointerUpEvent(
      kind: PointerDeviceKind.stylus, position: start + const Offset(60, 20)));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
      'preferências persistem posição e gestos sem perder gravações simultâneas',
      () async {
    final Directory dir =
        await Directory.systemTemp.createTemp('inksync-android-tools-');
    try {
      final AndroidEditorPreferences prefs =
          AndroidEditorPreferences(directoryProvider: () async => dir);
      await Future.wait(<Future<void>>[
        prefs.update(dock: EditorDock.left),
        prefs.update(historyGestures: false),
      ]);
      final AndroidEditorPreferences restored =
          AndroidEditorPreferences(directoryProvider: () async => dir);
      await restored.load();
      expect(restored.dock, EditorDock.left);
      expect(restored.historyGestures, isFalse);
      prefs.dispose();
      restored.dispose();
    } finally {
      await dir.delete(recursive: true);
    }
  });

  test('janela converte coordenadas, avança linha e respeita bordas', () {
    final WritingWindowController window = WritingWindowController();
    window.configure(const Size(1400, 1900), const Size(700, 160));
    window.place(const Offset(100, 200));
    window.setZoom(2);
    expect(window.toPage(const Offset(80, 60)), const Offset(140, 230));
    window.advance();
    expect(window.origin.dx, 362.5);
    window.place(const Offset(9999, 9999));
    expect(window.region.right, 1400);
    expect(window.region.bottom, 1900);
    window.nextLine();
    expect(window.region.bottom, lessThanOrEqualTo(1900));
    window.configure(const Size(100, 100), const Size(700, 160));
    expect(window.region.right, lessThanOrEqualTo(100));
    window.dispose();
  });

  Future<void> gestureHost(WidgetTester tester, InkController ink) async {
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: FingerHistoryGestures(
      controller: ink,
      child: const SizedBox.expand(),
    ))));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      ink.dispose();
    });
  }

  Future<void> tapFingers(WidgetTester tester, int count,
      {Duration hold = Duration.zero,
      Offset delta = Offset.zero,
      bool cancel = false}) async {
    final List<TestGesture> fingers = <TestGesture>[];
    for (int i = 0; i < count; i++) {
      fingers.add(await tester.startGesture(Offset(120 + i * 55, 150),
          pointer: 10 + i));
    }
    await tester.pump(hold);
    if (delta != Offset.zero) {
      for (int i = 0; i < count; i++) {
        await fingers[i].moveTo(Offset(120 + i * 55, 150) + delta);
      }
    }
    for (final TestGesture gesture in fingers) {
      if (cancel) {
        await gesture.cancel();
      } else {
        await gesture.up();
      }
    }
    await tester.pump();
  }

  testWidgets('dois dedos desfazem e três refazem exatamente uma operação',
      (WidgetTester tester) async {
    final InkController ink = InkController();
    _draw(ink);
    await gestureHost(tester, ink);
    await tapFingers(tester, 2);
    expect(ink.strokes, isEmpty);
    await tapFingers(tester, 3);
    expect(ink.strokes, hasLength(1));
  });

  testWidgets(
      'pinça, arrasto, toque longo, cancelamento e quatro dedos não desfazem',
      (WidgetTester tester) async {
    final InkController ink = InkController();
    _draw(ink);
    await gestureHost(tester, ink);
    await tapFingers(tester, 2, delta: const Offset(0, 40));
    await tapFingers(tester, 2, hold: const Duration(milliseconds: 400));
    await tapFingers(tester, 2, cancel: true);
    await tapFingers(tester, 4);
    await tapFingers(tester, 1);
    expect(ink.strokes, hasLength(1));
  });

  testWidgets(
      'palma durante a S Pen e logo após levantá-la não aciona desfazer',
      (WidgetTester tester) async {
    final InkController ink = InkController();
    _draw(ink);
    await gestureHost(tester, ink);
    final TestGesture pen = await tester.startGesture(const Offset(400, 200),
        pointer: 40, kind: PointerDeviceKind.stylus);
    await tapFingers(tester, 2);
    await pen.up();
    await tapFingers(tester, 2);
    expect(ink.strokes, hasLength(1));
    await tester.pump(const Duration(milliseconds: 500));
    await tapFingers(tester, 2);
    expect(ink.strokes, isEmpty);
  });

  testWidgets('ativar outra página cancela o gesto antes de reconstruir a tela',
      (WidgetTester tester) async {
    final InkController ink = InkController();
    final HistoryGestureGuard guard = HistoryGestureGuard();
    _draw(ink);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: FingerHistoryGestures(
      controller: ink,
      guard: guard,
      child: const SizedBox.expand(),
    ))));
    final TestGesture first =
        await tester.startGesture(const Offset(120, 150), pointer: 1);
    final TestGesture second =
        await tester.startGesture(const Offset(175, 150), pointer: 2);
    guard.suspendUntilNextFrame();
    await first.up();
    await second.up();
    expect(ink.strokes, hasLength(1));
    await tester.pump();
    await tapFingers(tester, 2);
    expect(ink.strokes, isEmpty);
    await tester.pumpWidget(const SizedBox());
    ink.dispose();
  });

  Future<void> workspace(
      WidgetTester tester, InkController ink, _MemoryPreferences prefs,
      {Size size = const Size(700, 900)}) async {
    await tester.binding.setSurfaceSize(size);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: ListenableBuilder(
      listenable: ink,
      builder: (BuildContext context, Widget? child) => AndroidEditorWorkspace(
          controller: ink,
          preferences: prefs,
          storage: NotebookStorage(),
          child: Stack(children: <Widget>[
            EditorCanvasPosition(
                child: Listener(
                    onPointerDown: ink.begin,
                    onPointerMove: ink.update,
                    onPointerUp: ink.end,
                    onPointerCancel: ink.cancelPointer,
                    child: const ColoredBox(
                        key: ValueKey<String>('test-page'),
                        color: Colors.white))),
            EditorToolbarDock(
                child:
                    Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
              EditorToolbarSlot(
                  child: EditorToolbar(
                      controller: ink, onClear: () {}, onInsertImage: () {})),
            ])),
          ])),
    ))));
    await tester.pumpAndSettle();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await tester.binding.setSurfaceSize(null);
      ink.dispose();
      prefs.dispose();
    });
  }

  Future<void> menu(WidgetTester tester, String action) async {
    await tester.tap(find.byTooltip('Mais ferramentas'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(action));
    await tester.pumpAndSettle();
  }

  testWidgets(
      'janela abre sem cobrir página, preserva histórico e fecha pelo botão',
      (WidgetTester tester) async {
    final InkController ink = InkController();
    _draw(ink);
    await workspace(tester, ink, _MemoryPreferences());
    await menu(tester, 'Escrita ampliada');
    expect(find.byType(WritingZoomWindow), findsOneWidget);
    final Rect page =
        tester.getRect(find.byKey(const ValueKey<String>('test-page')));
    final Rect window = tester
        .getRect(find.byKey(const ValueKey<String>('writing-zoom-window')));
    expect(page.overlaps(window), isFalse);
    expect(ink.strokes, hasLength(1));
    await tester.tap(find.byTooltip('Fechar escrita ampliada'));
    await tester.pumpAndSettle();
    expect(find.byType(WritingZoomWindow), findsNothing);
    ink.undo();
    expect(ink.strokes, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('janela aceita S Pen com coordenadas da folha e rejeita dedo',
      (WidgetTester tester) async {
    final InkController ink = InkController()
      ..setStrokeStabilization(StrokeStabilization.off);
    await workspace(tester, ink, _MemoryPreferences());
    await menu(tester, 'Escrita ampliada');
    final Finder input =
        find.byKey(const ValueKey<String>('writing-window-input'));
    final WritingZoomWindow window =
        tester.widget<WritingZoomWindow>(find.byType(WritingZoomWindow));
    final Offset base = tester.getTopLeft(input);
    await tester.dragFrom(base + const Offset(30, 30), const Offset(80, 10));
    expect(ink.strokes, isEmpty);
    final Offset expected = window.window.toPage(const Offset(40, 35));
    final TestGesture pen = await tester.startGesture(
        base + const Offset(40, 35),
        kind: PointerDeviceKind.stylus);
    await pen.moveTo(base + const Offset(100, 45));
    await pen.up();
    await tester.pump();
    expect(ink.strokes, hasLength(1));
    expect(
        ink.strokes.single.points.first.offset.dx, closeTo(expected.dx, 0.01));
    expect(
        ink.strokes.single.points.first.offset.dy, closeTo(expected.dy, 0.01));
    ink.undo();
    expect(ink.strokes, isEmpty);
    ink.redo();
    expect(ink.strokes, hasLength(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'caneta na janela bloqueia gestos da palma na página e não escreve fora da janela',
      (WidgetTester tester) async {
    final InkController ink = InkController()
      ..setStrokeStabilization(StrokeStabilization.off);
    await workspace(tester, ink, _MemoryPreferences());
    await menu(tester, 'Escrita ampliada');
    final Finder input =
        find.byKey(const ValueKey<String>('writing-window-input'));
    final Offset base = tester.getTopLeft(input);
    final WritingWindowController model =
        tester.widget<WritingZoomWindow>(find.byType(WritingZoomWindow)).window;
    final TestGesture pen = await tester.startGesture(
        base + const Offset(40, 35),
        pointer: 40,
        kind: PointerDeviceKind.stylus);
    await pen.moveTo(base + const Offset(80, 45));
    await tapFingers(tester, 2);
    expect(ink.isDrawing, isTrue);
    await tapFingers(tester, 2, cancel: true);
    expect(ink.isDrawing, isTrue);
    await pen.moveTo(base + const Offset(80, -30));
    await pen.up();
    await tester.pump();
    expect(ink.strokes, hasLength(1));
    expect(ink.isDrawing, isFalse);
    expect(
        ink.strokes.single.points
            .every((InkPoint point) => model.region.contains(point.offset)),
        isTrue);
    await tapFingers(tester, 2);
    expect(ink.strokes, hasLength(1));
    await tester.pump(const Duration(milliseconds: 500));
    await tapFingers(tester, 2);
    expect(ink.strokes, isEmpty);
  });

  testWidgets('botão da S Pen apaga na janela ampliada e retorna à caneta',
      (WidgetTester tester) async {
    final InkController ink = InkController()
      ..setStrokeStabilization(StrokeStabilization.off);
    await workspace(tester, ink, _MemoryPreferences());
    await menu(tester, 'Escrita ampliada');
    final Offset base = tester
        .getTopLeft(find.byKey(const ValueKey<String>('writing-window-input')));
    final TestGesture pen = await tester.startGesture(
        base + const Offset(40, 35),
        kind: PointerDeviceKind.stylus);
    await pen.moveTo(base + const Offset(80, 35));
    await pen.up();
    await tester.pump();
    expect(ink.strokes, hasLength(1));
    final TestGesture eraser = await tester.startGesture(
        base + const Offset(60, 35),
        kind: PointerDeviceKind.stylus,
        buttons: kStylusContact | kPrimaryStylusButton);
    await eraser.up();
    await tester.pump();
    expect(ink.tool, EditorTool.pen);
    expect(ink.strokes, isEmpty);
    ink.undo();
    expect(ink.strokes, hasLength(1));
  });

  for (final Size size in <Size>[
    const Size(700, 900),
    const Size(900, 360),
    const Size(320, 600)
  ]) {
    testWidgets(
        'barra em quatro posições cabe em $size e mantém acesso ao menu',
        (WidgetTester tester) async {
      final _MemoryPreferences prefs = _MemoryPreferences();
      await workspace(tester, InkController(), prefs, size: size);
      for (final EditorDock dock in EditorDock.values) {
        await prefs.update(dock: dock);
        await tester.pumpAndSettle();
        expect(find.byKey(ValueKey<String>('editor-dock-${dock.name}')),
            findsOneWidget);
        expect(
            find.byTooltip('Mais ferramentas').hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
      await menu(tester, 'Escrita ampliada');
      expect(find.byTooltip('Mais ferramentas').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('menu altera posição e pode desativar os gestos',
      (WidgetTester tester) async {
    final _MemoryPreferences prefs = _MemoryPreferences();
    await workspace(tester, InkController(), prefs);
    await menu(tester, 'Posição da barra');
    await tester.tap(find.text('Lateral esquerda'));
    await tester.pumpAndSettle();
    expect(prefs.dock, EditorDock.left);
    await menu(tester, 'Desativar gestos de desfazer/refazer');
    expect(prefs.historyGestures, isFalse);
  });

  testWidgets('Windows mantém barra original sem ferramentas Android',
      (WidgetTester tester) async {
    await workspace(
        tester, InkController(), _MemoryPreferences()..dock = EditorDock.left);
    expect(find.byKey(const ValueKey<String>('desktop-editor-toolbar')),
        findsOneWidget);
    await tester.tap(find.byTooltip('Mais ferramentas'));
    await tester.pumpAndSettle();
    expect(find.text('Escrita ampliada'), findsNothing);
    expect(find.text('Converter manuscrito'), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  test('conversão é atômica, substitui só traços originais e desfaz/refaz', () {
    final InkController ink = InkController();
    _draw(ink);
    final List<InkStroke> source = ink.strokes;
    _draw(ink, start: const Offset(100, 300));
    final int revision = ink.contentRevision;
    expect(ink.applyRecognizedText(source, 'Olá, mundo', replaceInk: true),
        HandwritingConversionResult.applied);
    expect(ink.strokes, hasLength(1));
    expect(ink.textBlocks.single.text, 'Olá, mundo');
    expect(ink.contentRevision, revision + 1);
    ink.undo();
    expect(ink.strokes, hasLength(2));
    expect(ink.textBlocks, isEmpty);
    ink.redo();
    expect(ink.strokes, hasLength(1));
    expect(ink.textBlocks, hasLength(1));
    ink.dispose();
  });

  test(
      'conversão preserva manuscrito por opção e recusa seleção alterada pela sincronização',
      () {
    final InkController ink = InkController();
    _draw(ink);
    final List<InkStroke> source = ink.strokes;
    expect(ink.applyRecognizedText(source, 'Teste', replaceInk: false),
        HandwritingConversionResult.applied);
    expect(ink.strokes, hasLength(1));
    expect(ink.textBlocks.single.dy, greaterThan(source.single.points.last.dy));
    ink.clear();
    expect(ink.applyRecognizedText(source, 'Texto antigo', replaceInk: true),
        HandwritingConversionResult.selectionChanged);
    expect(ink.textBlocks, isEmpty);
    ink.dispose();
  });

  test('conversão sem espaço não remove traços nem registra desfazer', () {
    final InkController ink = InkController()
      ..load(const <InkStroke>[], canvasSize: const Size(300, 300));
    _draw(ink);
    final int revision = ink.contentRevision;
    expect(
        ink.applyRecognizedText(
            ink.strokes, List<String>.filled(100, 'Linha longa').join('\n'),
            replaceInk: true),
        HandwritingConversionResult.noSpace);
    expect(ink.contentRevision, revision);
    expect(ink.strokes, hasLength(1));
    expect(ink.textBlocks, isEmpty);
    ink.undo();
    expect(ink.strokes, isEmpty);
    ink.dispose();
  });

  test('conversão recusa página descartada durante a sincronização', () {
    final InkController ink = InkController();
    _draw(ink);
    final List<InkStroke> source = ink.strokes;
    ink.dispose();
    expect(ink.applyRecognizedText(source, 'Teste', replaceInk: true),
        HandwritingConversionResult.selectionChanged);
    expect(ink.strokes, hasLength(1));
    expect(ink.textBlocks, isEmpty);
  });

  testWidgets('recarregar a mesma página preserva posição e zoom da janela',
      (WidgetTester tester) async {
    final InkController original = InkController();
    final InkController reloaded = InkController();
    final _MemoryPreferences prefs = _MemoryPreferences();
    Widget host(InkController? ink, String id) => MaterialApp(
            home: Scaffold(
          body: AndroidEditorWorkspace(
            controller: ink,
            pageId: id,
            storage: NotebookStorage(),
            preferences: prefs,
            child: Builder(
                builder: (BuildContext context) => Stack(children: <Widget>[
                      TextButton(
                          onPressed: AndroidEditorScope.maybeOf(context)
                              ?.onToggleWindow,
                          child: const Text('Abrir janela')),
                    ])),
          ),
        ));
    await tester.pumpWidget(host(original, 'page-1'));
    await tester.tap(find.text('Abrir janela'));
    await tester.pumpAndSettle();
    final WritingWindowController model =
        tester.widget<WritingZoomWindow>(find.byType(WritingZoomWindow)).window;
    model.setZoom(3);
    model.place(const Offset(400, 500));
    await tester.pumpWidget(host(null, 'page-1'));
    expect(find.byType(WritingZoomWindow), findsNothing);
    await tester.pumpWidget(host(reloaded, 'page-1'));
    await tester.pumpAndSettle();
    expect(model.origin, const Offset(400, 500));
    expect(model.zoom, 3);
    expect(
        tester
            .widget<WritingZoomWindow>(find.byType(WritingZoomWindow))
            .controller,
        reloaded);
    await tester.pumpWidget(const SizedBox());
    original.dispose();
    reloaded.dispose();
    prefs.dispose();
  });

  const MethodChannel channel = MethodChannel('inksync/handwriting-test');
  const HandwritingRecognitionService service =
      HandwritingRecognitionService(channel: channel);
  Future<void> dialog(WidgetTester tester, InkController ink,
      Future<dynamic> Function(MethodCall) handler) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, handler);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: HandwritingConversionDialog(
      controller: ink,
      strokes: ink.strokes,
      service: service,
    ))));
    await tester.pumpAndSettle();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      ink.dispose();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });
  }

  testWidgets(
      'modelo só é baixado com autorização e reconhecimento permite revisar antes de aplicar',
      (WidgetTester tester) async {
    final InkController ink = InkController();
    _draw(ink);
    final List<String> calls = <String>[];
    await dialog(tester, ink, (MethodCall call) async {
      calls.add(call.method);
      if (call.method == 'modelStatus') return false;
      if (call.method == 'recognize') return <String>['Ola', 'Olá'];
      return null;
    });
    expect(calls, <String>['modelStatus']);
    expect(ink.textBlocks, isEmpty);
    await tester.tap(find.text('Baixar modelo de português'));
    await tester.pumpAndSettle();
    expect(calls, contains('downloadModel'));
    await tester.tap(find.text('Reconhecer escrita'));
    await tester.pumpAndSettle();
    expect(ink.textBlocks, isEmpty);
    await tester.enterText(
        find.byKey(const ValueKey<String>('recognized-text')),
        'Olá, corrigido');
    await tester.pump();
    expect(tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        isTrue);
    await tester.tap(find.text('Inserir texto'));
    await tester.pumpAndSettle();
    expect(ink.textBlocks.single.text, 'Olá, corrigido');
    expect(ink.strokes, hasLength(1));
  });

  testWidgets(
      'falha offline no download não apaga nada e oferece nova tentativa',
      (WidgetTester tester) async {
    final InkController ink = InkController();
    _draw(ink);
    await dialog(tester, ink, (MethodCall call) async {
      if (call.method == 'modelStatus') return false;
      throw PlatformException(code: 'download_failed');
    });
    await tester.tap(find.text('Baixar modelo de português'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Verifique a internet'), findsOneWidget);
    expect(ink.strokes, hasLength(1));
    expect(ink.textBlocks, isEmpty);
    expect(find.text('Baixar modelo de português'), findsOneWidget);
  });
}
