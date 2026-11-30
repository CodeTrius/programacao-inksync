import 'dart:io';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as im;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart' as rx;
import 'package:inksync/src/editor/document_scanner.dart';
import 'package:inksync/src/editor/ink_controller.dart';
import 'package:inksync/src/editor/ink_canvas.dart';
import 'package:inksync/src/editor/input_options.dart';
import 'package:inksync/src/editor/input_settings_dialog.dart';
import 'package:inksync/src/editor/notebook_ink_editor_screen.dart';
import 'package:inksync/src/editor/presentation_screen.dart';
import 'package:inksync/src/model/workspace_record.dart';
import 'package:inksync/src/model/ink_document.dart';
import 'package:inksync/src/pdf/notebook_pdf_export_service.dart';
import 'package:inksync/src/search/notebook_search_service.dart';
import 'package:inksync/src/storage/notebook_storage.dart';
import 'package:inksync/src/workspace/notebook_index.dart';
import 'package:inksync/src/workspace/page_tools.dart';
import 'package:inksync/src/workspace/review_schedule.dart';
import 'package:inksync/src/workspace/study_calendar.dart';

Future<void> tickCreative(WidgetTester tester, [int frames = 35]) async {
  for (var i = 0; i < frames; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 30));
  }
}

Future<void> untilCreative(WidgetTester tester, bool Function() ready) async {
  for (var i = 0; i < 300 && !ready(); i++) {
    await tickCreative(tester, 1);
  }
  expect(ready(), isTrue);
  // A newly loaded FAB/dialog can exist before its entrance animation accepts taps.
  await tester.pump(const Duration(milliseconds: 350));
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late NotebookStorage storage;
  setUpAll(() => rx.pdfrxInitialize(tmpPath: Directory.systemTemp.path));
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('inksync-creative-test-');
    storage =
        NotebookStorage(documentsDirectoryProvider: () async => directory);
  });
  tearDown(() async {
    await directory.delete(recursive: true);
  });

  test('curva de pressão mantém padrão e permite limitar a faixa', () {
    expect(const PenResponse().map(.5), .5);
    const response = PenResponse(sensitivity: 2, minimum: .2, maximum: .8);
    expect(response.map(0), closeTo(.2, .00001));
    expect(response.map(1), closeTo(.8, .00001));
    expect(response.map(.25), closeTo(.5, .00001));
    final parsed = PenResponse.fromJson(
        {'sensitivity': -1, 'minimum': 99, 'maximum': -20, 'smoothing': 90});
    expect(parsed.minimum < parsed.maximum, isTrue);
    expect(parsed.smoothing, 3);
    expect(parsed.sensitivity, .4);
  });
  test('preferências locais sobrevivem à reabertura e mudanças simultâneas',
      () async {
    final options = InputOptions.of(storage);
    await Future.wait([
      options.update(pen: const PenResponse(sensitivity: 2)),
      options.update(snap: true)
    ]);
    final other =
        NotebookStorage(documentsDirectoryProvider: () async => directory);
    final reopened = InputOptions.of(other);
    await reopened.load();
    expect(reopened.pen.sensitivity, 2);
    expect(reopened.snap, isTrue);
    expect(reopened.calibrated, isTrue);
    expect((await storage.exportSnapshot()).toString(),
        isNot(contains('input-options')));
  });
  test('pressão calibrada é gravada nos pontos sem modificar traços antigos',
      () async {
    final options = InputOptions.of(storage);
    await options.update(
        pen: const PenResponse(minimum: .2, maximum: .8, smoothing: 0));
    final ink = InkController()..inputOptions = options;
    addTearDown(ink.dispose);
    ink.begin(const PointerDownEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(100, 100),
        pressure: 0,
        pressureMin: 0,
        pressureMax: 1));
    ink.update(const PointerMoveEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(200, 100),
        pressure: 1,
        pressureMin: 0,
        pressureMax: 1));
    ink.end(const PointerUpEvent(
        kind: PointerDeviceKind.stylus, position: Offset(200, 100)));
    final before = ink.strokes.single.toJson();
    expect(ink.strokes.single.points.first.pressure, .2);
    expect(ink.strokes.single.points.last.pressure, closeTo(.8, .00001));
    await options.update(pen: const PenResponse(sensitivity: 2));
    expect(ink.strokes.single.toJson(), before);
    ink.undo();
    expect(ink.strokes, isEmpty);
    ink.redo();
    expect(ink.strokes.single.toJson(), before);
  });
  test('calibração não habilita mouse e preserva curva do traço em andamento',
      () async {
    final options = InputOptions.of(storage);
    await options.update(
        pen: const PenResponse(minimum: .3, maximum: .7, smoothing: 0));
    final ink = InkController()..inputOptions = options;
    addTearDown(ink.dispose);
    ink.begin(const PointerDownEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(10, 10),
        pressure: 1,
        pressureMin: 0,
        pressureMax: 1));
    await options.update(pen: const PenResponse(maximum: .4));
    // A rejected palm contact must not reset the curve of the active pen stroke.
    ink.begin(const PointerDownEvent(
        kind: PointerDeviceKind.touch, position: Offset(25, 25)));
    ink.update(const PointerMoveEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(100, 10),
        pressure: 1,
        pressureMin: 0,
        pressureMax: 1));
    ink.end(const PointerUpEvent(
        kind: PointerDeviceKind.stylus, position: Offset(100, 10)));
    expect(ink.strokes.single.points.last.pressure, closeTo(.7, .00001));
    ink.begin(const PointerDownEvent(
        kind: PointerDeviceKind.mouse, position: Offset(10, 40)));
    ink.end(const PointerUpEvent(
        kind: PointerDeviceKind.mouse, position: Offset(10, 40)));
    expect(ink.strokes, hasLength(1));
  });
  test('guias encaixam centros e podem ser apenas visuais', () {
    const box = Rect.fromLTWH(453, 200, 100, 100);
    final enabled = alignObject(box, const Size(1000, 1400), [], snap: true);
    expect(enabled.rect.center.dx, 500);
    expect(enabled.guides.any((g) => g.vertical && g.position == 500), isTrue);
    expect(alignObject(box, const Size(1000, 1400), []).rect, box);
  });
  test('guias encontram espaçamento igual e respeitam linhas do papel', () {
    final spaced = alignObject(
        const Rect.fromLTWH(307, 250, 100, 100),
        const Size(1200, 1400),
        [
          const Rect.fromLTWH(100, 200, 100, 200),
          const Rect.fromLTWH(500, 200, 100, 200)
        ],
        snap: true);
    expect(spaced.rect.left, 300);
    expect(spaced.guides.any((g) => g.equalSpacing), isTrue);
    final ruled = alignObject(
        const Rect.fromLTWH(453, 654, 100, 100), const Size(1000, 1400), [],
        snap: true, verticalSnap: false);
    expect(ruled.rect.top, 654);
  });
  test('arrastar imagem sai do encaixe em pequenos passos e desfaz uma vez',
      () async {
    final options = InputOptions.of(storage);
    await options.update(snap: true);
    final ink = InkController()..inputOptions = options;
    addTearDown(ink.dispose);
    final image = ink.addImageBlock(
        assetId: 'test-image-123',
        sourceName: 'imagem',
        width: 100,
        height: 100,
        position: const Offset(500, 200));
    ink.beginImageTransform(image.id);
    ink.moveSelectedImage(const Offset(147, 0));
    expect(ink.selectedImage!.dx, 650);
    for (var i = 0; i < 20; i++) {
      ink.moveSelectedImage(const Offset(1, 0));
    }
    expect(ink.selectedImage!.dx, 667);
    ink.endImageTransform();
    expect(ink.alignmentGuides, isEmpty);
    ink.undo();
    expect(ink.imageBlocks.single.dx, 500);
    ink.redo();
    expect(ink.imageBlocks.single.dx, 667);
    ink.beginImageTransform(image.id);
    ink.moveSelectedImage(const Offset(-100, 0));
    ink.cancelImageTransform();
    expect(ink.imageBlocks.single.dx, 667);
  });
  test('encaixe de texto não cria sobreposição e respeita camada bloqueada',
      () async {
    final options = InputOptions.of(storage);
    await options.update(snap: true);
    final ink = InkController()..inputOptions = options;
    addTearDown(ink.dispose);
    ink.setPaperStyle(PaperStyle.blank);
    final moving = ink.addTextBlock(const Offset(100, 100), pageWidth: 1400);
    ink.updateTextBlock(moving.id, 'Texto móvel');
    final fixed = ink.addTextBlock(const Offset(400, 400), pageWidth: 1400);
    ink.updateTextBlock(fixed.id, 'Texto fixo');
    ink.beginTextBlockTransform(moving.id);
    final rejected = ink.moveTextBlock(moving.id, const Offset(403, 403))!;
    expect(Offset(rejected.dx, rejected.dy), const Offset(100, 100));
    final accepted = ink.moveTextBlock(moving.id, const Offset(403, 600))!;
    expect(accepted.dx, 400);
    expect(
        typedTextWouldOverlap(
            candidate: accepted,
            existingBlocks: ink.textBlocks,
            alignedToPaper: false),
        isFalse);
    ink.endTextBlockTransform();
    ink.undo();
    expect(ink.textBlocks.first.dy, 100);
    ink.redo();
    expect(ink.textBlocks.first.dy, 600);
    ink.configureLayers(hidden: {}, locked: {'default'});
    ink.beginTextBlockTransform(moving.id);
    ink.moveTextBlock(moving.id, const Offset(800, 800));
    ink.endTextBlockTransform();
    expect(ink.textBlocks.first.dx, 400);
  });
  test('perspectiva projeta exatamente os quatro cantos', () {
    const corners = [
      Offset(.1, .2),
      Offset(.8, .1),
      Offset(.9, .9),
      Offset(.2, .8)
    ];
    final h = scanHomography(corners);
    const unit = [Offset.zero, Offset(1, 0), Offset(1, 1), Offset(0, 1)];
    for (var i = 0; i < 4; i++) {
      expect(
          (projectScanPoint(h, unit[i]) - corners[i]).distance, lessThan(1e-8));
    }
    expect(validScanCorners([corners[0], corners[2], corners[1], corners[3]]),
        isFalse);
    expect(() => scanHomography(List.filled(4, Offset.zero)),
        throwsFormatException);
  });
  test('scanner recorta, gira, tira cor e não altera os bytes originais', () {
    final source = im.Image(width: 100, height: 80);
    im.fill(source, color: im.ColorRgb8(240, 20, 60));
    final original = im.encodePng(source), copy = original.toList();
    final prepared = prepareScan(original);
    final result = rectifyScan({
      'bytes': prepared['bytes']!,
      'corners': [
        [.1, .1],
        [.9, .1],
        [.9, .9],
        [.1, .9]
      ],
      'turns': 1,
      'gray': true
    });
    expect(result['width'], 64);
    expect(result['height'], 80);
    final pixel =
        im.decodeImage(result['bytes'] as Uint8List)!.getPixel(20, 20);
    expect((pixel.r - pixel.g).abs(), lessThan(3));
    expect(original, copy);
    expect(() => prepareScan(Uint8List.fromList([1, 2, 3])),
        throwsFormatException);
  });
  test(
      'índice ordena e mescla assuntos independentes, sem ressuscitar excluídos',
      () async {
    final n = (await storage.loadLibrary()).notebooks.single;
    WorkspaceRecord entry(String id, double rank) => WorkspaceRecord(
        id: id,
        kind: 'index-entry',
        title: id,
        notebookId: n.id,
        updatedAt: DateTime.utc(2026),
        data: {'rank': rank, 'targetPageId': n.pages.first.id});
    final a = entry('index-a', 2), b = entry('index-b', 1);
    final merged = WorkspaceRecord.merge(
        [a], [b, a.copyWith(deleted: true, updatedAt: DateTime.utc(2026, 2))]);
    expect(notebookIndexEntries(merged, n.id).map((r) => r.id), ['index-b']);
    await storage.saveResource(b.copyWith(title: 'Termodinâmica'));
    expect(
        (await NotebookSearchIndex.build(storage, await storage.loadLibrary()))
            .search('Termodinâmica'),
        isNotEmpty);
  });
  test('calendário conta agendadas e histórico sem duplicar última revisão',
      () async {
    final library = await storage.loadLibrary();
    final n = library.notebooks.single;
    final now = DateTime.utc(2026, 10, 17, 12);
    final card = WorkspaceRecord(
        id: 'card-calendar',
        kind: 'review',
        title: 'Resposta',
        notebookId: n.id,
        pageId: n.pages.first.id,
        updatedAt: now);
    final progress = ReviewSchedule.rate(card, null, ReviewRating.easy, now);
    final event = WorkspaceRecord(
        id: 'event-calendar',
        kind: 'review-event',
        title: 'Resposta',
        notebookId: n.id,
        pageId: card.pageId,
        updatedAt: now,
        data: {'cardId': card.id, 'reviewedAt': now.toIso8601String()});
    await storage.saveResource(card);
    await storage.saveReviewProgress(progress, event);
    final entries =
        studyCalendarEntries(library, await storage.loadResources(), now);
    expect(entries.where((e) => e.completed), hasLength(1));
    expect(entries.where((e) => !e.completed).single.when.toUtc(),
        now.add(const Duration(days: 3)));
    expect(
        studyCalendarEntries(
            library, [card.copyWith(deleted: true), progress, event], now),
        isEmpty);
    final before = await storage.loadResources();
    expect(
        () => storage.saveReviewProgress(card, event), throwsFormatException);
    expect((await storage.loadResources()).map((r) => r.toJson()),
        before.map((r) => r.toJson()));
  });
  test('calendário aceita cartões novos e mantém a última revisão antiga',
      () async {
    final library = await storage.loadLibrary();
    final now = DateTime.utc(2026, 12, 31, 23);
    final n = library.notebooks.single;
    final card = WorkspaceRecord(
        id: 'legacy-card',
        kind: 'review',
        title: 'Antigo',
        pageId: n.pages.first.id,
        updatedAt: now);
    expect(studyCalendarEntries(library, [card], now).single.notebookId, n.id);
    expect(studyDay(studyCalendarEntries(library, [card], now).single.when),
        studyDay(now));
    final progress = ReviewSchedule.rate(card, null, ReviewRating.hard, now);
    expect(
        studyCalendarEntries(library, [card, progress], now)
            .where((e) => e.completed),
        hasLength(1));
  });

  testWidgets(
      'calibração oferece teste isolado e cancelar não salva preferências',
      (tester) async {
    final options = (await tester.runAsync(() async {
      final options = InputOptions.of(storage);
      await options.load();
      return options;
    }))!;
    await tester.binding.setSurfaceSize(const Size(900, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Builder(
                builder: (ctx) => TextButton(
                    onPressed: () => showDialog<void>(
                        context: ctx,
                        builder: (_) => InputSettingsDialog(options: options)),
                    child: const Text('Abrir teste'))))));
    await tester.tap(find.text('Abrir teste'));
    await tester.pumpAndSettle();
    final pad = find.byKey(const ValueKey('pen-calibration-pad'));
    final gesture = await tester.startGesture(tester.getCenter(pad),
        kind: PointerDeviceKind.stylus);
    await gesture.moveBy(const Offset(50, 10));
    await gesture.up();
    await tester.pump();
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(
        (await tester
            .runAsync(() => storage.loadDeviceState('input-options')))!,
        isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tickCreative(tester);
  });
  testWidgets('índice cria, renomeia e remove assunto sem apagar a folha',
      (tester) async {
    final n = (await tester.runAsync(storage.loadLibrary))!.notebooks.single;
    await tester.binding.setSurfaceSize(const Size(900, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
        home: NotebookIndexScreen(
            storage: storage, notebookId: n.id, onSaved: () {})));
    await untilCreative(
        tester,
        () =>
            find.byType(LinearProgressIndicator).evaluate().isEmpty &&
            find.text('Novo assunto').evaluate().isNotEmpty);
    await tester.tap(find.text('Novo assunto'));
    await untilCreative(
        tester, () => find.byType(TextField).evaluate().isNotEmpty);
    await tester.enterText(find.byType(TextField), 'Primeiro assunto');
    await tester.tap(find.text('Salvar'));
    await untilCreative(
        tester,
        () =>
            find
                .widgetWithText(ListTile, 'Primeiro assunto')
                .evaluate()
                .isNotEmpty &&
            find.byType(LinearProgressIndicator).evaluate().isEmpty);
    expect(find.widgetWithText(ListTile, 'Primeiro assunto'), findsOneWidget);
    await tester.tap(find.byTooltip('Opções de Primeiro assunto'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Editar assunto'));
    await untilCreative(
        tester, () => find.byType(TextField).evaluate().isNotEmpty);
    await tester.enterText(find.byType(TextField), 'Assunto revisado');
    await tester.tap(find.text('Salvar'));
    await untilCreative(
        tester,
        () =>
            find
                .widgetWithText(ListTile, 'Assunto revisado')
                .evaluate()
                .isNotEmpty &&
            find.byType(LinearProgressIndicator).evaluate().isEmpty);
    await tester.tap(find.byTooltip('Opções de Assunto revisado'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remover do índice'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remover'));
    await untilCreative(
        tester,
        () =>
            find
                .widgetWithText(ListTile, 'Assunto revisado')
                .evaluate()
                .isEmpty &&
            find.byType(LinearProgressIndicator).evaluate().isEmpty);
    expect(find.widgetWithText(ListTile, 'Assunto revisado'), findsNothing);
    expect(
        (await tester.runAsync(storage.loadLibrary))!
            .notebooks
            .single
            .pages
            .length,
        n.pages.length);
    expect(
        (await tester.runAsync(storage.loadResources))!.single.deleted, isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tickCreative(tester);
  });
  testWidgets('calendário alterna mês/semana e muda período em tela estreita',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(380, 740));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
        home: StudyCalendarScreen(
            storage: storage, now: DateTime(2026, 12, 31))));
    await untilCreative(
        tester, () => find.byType(LinearProgressIndicator).evaluate().isEmpty);
    expect(find.text('12/2026'), findsOneWidget);
    await tester.tap(find.byTooltip('Próximo período'));
    await tester.pump();
    expect(find.text('01/2027'), findsOneWidget);
    await tester.tap(find.text('Semana'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hoje'));
    await tester.pumpAndSettle();
    expect(find.text('12/2026'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tickCreative(tester);
  });
  testWidgets(
      'scanner mostra correção antes de inserir e preserva foto original',
      (tester) async {
    final original = im.encodePng(im.Image(width: 120, height: 180));
    final file = File('${directory.path}/foto.png');
    await tester.runAsync(() => file.writeAsBytes(original));
    const picker = MethodChannel('miguelruivo.flutter.plugins.filepicker');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            picker,
            (_) async => [
                  {
                    'name': 'foto.png',
                    'size': original.length,
                    'path': file.path
                  }
                ]);
    addTearDown(() => TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(picker, null));
    await tester.binding.setSurfaceSize(const Size(900, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    DocumentScan? result;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Builder(
                builder: (ctx) => TextButton(
                    onPressed: () async {
                      result = await showDialog<DocumentScan>(
                          context: ctx,
                          builder: (_) => const DocumentScannerDialog());
                    },
                    child: const Text('Scanner'))))));
    await tester.tap(find.text('Scanner'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Abrir foto'));
    await untilCreative(
        tester, () => find.text('Corrigir e visualizar').evaluate().isNotEmpty);
    expect(find.text('Inserir imagem'), findsNothing);
    await tester.tap(find.text('Cinza'));
    await tester.tap(find.text('Girar: 0°'));
    await tester.tap(find.text('Corrigir e visualizar'));
    await untilCreative(
        tester, () => find.text('Inserir imagem').evaluate().isNotEmpty);
    await tester.tap(find.text('Inserir imagem'));
    await tickCreative(tester);
    expect(result, isNotNull);
    expect(result!.width, 180);
    expect(result!.height, 120);
    expect(result!.asPdf, isFalse);
    expect(await tester.runAsync(file.readAsBytes), original);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tickCreative(tester);
  });
  for (final asPdf in [false, true]) {
    testWidgets('scanner insere resultado confirmado no editor PDF=$asPdf',
        (tester) async {
      final n = (await tester.runAsync(storage.loadLibrary))!.notebooks.single;
      final folder = (await tester
          .runAsync(() => storage.createFolder(n.id, 'Digitalizados')))!;
      await tester.runAsync(
          () => storage.movePagesToFolder(n.id, {n.pages.first.id}, folder.id));
      await tester.binding.setSurfaceSize(const Size(1100, 850));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(MaterialApp(
          home: NotebookInkEditorScreen(
              storage: storage,
              notebookId: n.id,
              notebookTitle: n.title,
              pageId: n.pages.first.id,
              onSaved: () {},
              onAutoSync: () async => null)));
      await tickCreative(tester);
      final tools = tester.state<PageToolsState>(find.byType(PageToolsHost));
      expect(tools.widget.ink!.inputOptions, isNotNull);
      tools.scanDocument();
      await untilCreative(tester,
          () => find.byType(DocumentScannerDialog).evaluate().isNotEmpty);
      final bytes = im.encodeJpg(im.Image(width: 150, height: 200));
      Navigator.of(tester.element(find.byType(DocumentScannerDialog)))
          .pop(DocumentScan(bytes, 150, 200, asPdf));
      await untilCreative(tester, () => !tools.busy);
      final library = (await tester.runAsync(storage.loadLibrary))!;
      if (asPdf) {
        expect(library.notebooks.single.pages, hasLength(n.pages.length + 1));
        expect(library.notebooks.single.pages.last.folderId, folder.id);
        final page = (await tester.runAsync(
            () => storage.loadPage(library.notebooks.single.pages.last.id)))!;
        expect(page.pdfBackground, isNotNull);
        expect(
            await tester.runAsync(
                () => storage.hasPdfAsset(page.pdfBackground!.assetId)),
            isTrue);
      } else {
        final page =
            (await tester.runAsync(() => storage.loadPage(n.pages.first.id)))!;
        expect(page.imageBlocks, hasLength(1));
        tools.widget.ink!.undo();
        expect(tools.widget.ink!.imageBlocks, isEmpty);
        await tickCreative(tester, 60);
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tickCreative(tester);
    });
  }
  testWidgets('cancelar scanner no editor não cria arquivos nem páginas',
      (tester) async {
    final n = (await tester.runAsync(storage.loadLibrary))!.notebooks.single;
    await tester.pumpWidget(MaterialApp(
        home: NotebookInkEditorScreen(
            storage: storage,
            notebookId: n.id,
            notebookTitle: n.title,
            pageId: n.pages.first.id,
            onSaved: () {},
            onAutoSync: () async => null)));
    await tickCreative(tester);
    final tools = tester.state<PageToolsState>(find.byType(PageToolsHost));
    tools.scanDocument();
    await untilCreative(
        tester, () => find.byType(DocumentScannerDialog).evaluate().isNotEmpty);
    await tester.tap(find.text('Cancelar'));
    await untilCreative(tester, () => !tools.busy);
    expect(tools.widget.ink!.imageBlocks, isEmpty);
    expect((await tester.runAsync(storage.loadLibrary))!.notebooks.single.pages,
        hasLength(1));
    await tester.pumpWidget(const SizedBox());
    await tickCreative(tester);
  });
  testWidgets('apresentação permite escolher somente as páginas desejadas',
      (tester) async {
    final n = (await tester.runAsync(storage.loadLibrary))!.notebooks.single;
    final second = (await tester.runAsync(() => storage.createPage(n.id)))!;
    final notebook =
        (await tester.runAsync(storage.loadLibrary))!.notebooks.single;
    Set<String>? selected;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Builder(
                builder: (ctx) => TextButton(
                    onPressed: () async {
                      selected = await choosePresentationPages(
                          ctx, notebook, second.id);
                    },
                    child: const Text('Selecionar páginas'))))));
    await tester.tap(find.text('Selecionar páginas'));
    await tester.pumpAndSettle();
    final boxes = tester
        .widgetList<CheckboxListTile>(find.byType(CheckboxListTile))
        .toList();
    expect(boxes.map((b) => b.value), [false, true]);
    await tester.tap(find.text('Apresentar'));
    await tester.pumpAndSettle();
    expect(selected, {second.id});
    final bytes = await tester.runAsync(() => NotebookPdfExportService(storage)
        .buildNotebook(notebook, pageIds: selected));
    final doc = (await tester.runAsync(() => rx.PdfDocument.openData(bytes!)))!;
    expect(doc.pages, hasLength(1));
    await tester.runAsync(doc.dispose);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('apresentação navega, usa laser temporário e restaura tela cheia',
      (tester) async {
    final calls = <bool>[];
    const channel = MethodChannel('inksync/presentation');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call.arguments as bool);
      return null;
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));
    final source = pw.Document()
      ..addPage(pw.Page(build: (_) => pw.Text('Primeiro')))
      ..addPage(pw.Page(build: (_) => pw.Text('Segundo')));
    final bytes = await source.save();
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Builder(
                builder: (ctx) => TextButton(
                    onPressed: () => Navigator.of(ctx).push(
                        MaterialPageRoute<void>(
                            builder: (_) => PresentationScreen(
                                bytes: bytes, title: 'Teste'))),
                    child: const Text('Abrir apresentação'))))));
    await tester.tap(find.text('Abrir apresentação'));
    await tickCreative(tester);
    await untilCreative(tester, () => find.text('1 / 2').evaluate().isNotEmpty);
    await tester.tap(find.byTooltip('Próxima página'));
    await tickCreative(tester);
    expect(find.text('2 / 2'), findsOneWidget);
    await tester.tap(find.text('Laser desligado'));
    await tester.pump();
    await tester.dragFrom(const Offset(220, 200), const Offset(100, 50));
    await tester.pump();
    expect(find.byKey(const ValueKey('presentation-laser')), findsOneWidget);
    final laserPaint = find.descendant(
        of: find.byKey(const ValueKey('presentation-laser')),
        matching: find.byType(CustomPaint));
    expect((tester.widget<CustomPaint>(laserPaint).painter as dynamic).points,
        isNotEmpty);
    await tester.pump(const Duration(milliseconds: 1700));
    expect((tester.widget<CustomPaint>(laserPaint).painter as dynamic).points,
        isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tickCreative(tester);
    expect(find.text('1 / 2'), findsOneWidget);
    await tester.tap(find.byTooltip('Sair da apresentação'));
    await tickCreative(tester);
    expect(find.byType(PresentationScreen), findsNothing);
    if (Platform.isWindows) expect(calls, [true, false]);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tickCreative(tester);
  });
  test('preparar apresentação em PDF não altera notas salvas', () async {
    final n = (await storage.loadLibrary()).notebooks.single;
    final original = (await storage.loadPage(n.pages.first.id)).encode();
    final bytes = await NotebookPdfExportService(storage)
        .buildNotebook(n, pageIds: {n.pages.first.id});
    expect(bytes, isNotEmpty);
    expect((await storage.loadPage(n.pages.first.id)).encode(), original);
  });
}
