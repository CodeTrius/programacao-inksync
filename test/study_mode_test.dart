import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as im;
import 'package:inksync/src/editor/editor_toolbar.dart';
import 'package:inksync/src/editor/ink_controller.dart';
import 'package:inksync/src/editor/notebook_ink_editor_screen.dart';
import 'package:inksync/src/editor/study_mode_screen.dart';
import 'package:inksync/src/editor/pdf_region_selector.dart';
import 'package:inksync/src/pdf/pdf_clip_service.dart';
import 'package:inksync/src/library/notebook_library_screen.dart';
import 'package:inksync/src/model/ink_document.dart';
import 'package:inksync/src/model/notebook_library.dart';
import 'package:inksync/src/storage/notebook_storage.dart';
import 'package:inksync/src/sync/back4app_sync_service.dart';

class _TestStorage extends NotebookStorage {
  _TestStorage(Directory directory)
      : super(documentsDirectoryProvider: () async => directory);
  bool failSave = false;
  String? delayedPageId;
  Completer<void>? readGate;
  Future<void> pendingDeviceWrites = Future<void>.value();

  @override
  Future<void> saveDeviceState(String key, Map<String, Object?> value) {
    return pendingDeviceWrites = super.saveDeviceState(key, value);
  }

  @override
  Future<InkDocument> loadPage(String pageId) async {
    if (pageId == delayedPageId) await readGate?.future;
    return super.loadPage(pageId);
  }

  @override
  Future<void> savePage(String notebookId, InkDocument document) async {
    if (failSave) throw const FileSystemException('Disco indisponível');
    await super.savePage(notebookId, document);
  }
}

class _TestClipService extends PdfClipService {
  _TestClipService(super.storage);
  int calls = 0;
  Rect? selection;
  PdfPageBackground? background;
  bool fail = false;
  VoidCallback? beforeReturn;
  @override
  Future<Uint8List> capture(
      PdfPageBackground background, Rect selection) async {
    calls++;
    this.selection = selection;
    this.background = background;
    if (fail) {
      throw const PdfClipFailure(
          'Aguarde o download deste PDF antes de recortar.');
    }
    beforeReturn?.call();
    return im.encodePng(im.Image(width: 300, height: 30));
  }
}

void main() {
  late Directory directory;
  late _TestStorage storage;
  late InkNotebook notebook;
  late List<InkPageSummary> pdfPages;
  final Finder pdfPane = find.byKey(const ValueKey('study-pdf-pane'));
  final Finder notesPane = find.byKey(const ValueKey('study-notes-pane'));

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('inksync-study-test-');
    storage = _TestStorage(directory);
    notebook = (await storage.loadLibrary()).notebooks.single;
    pdfPages = await storage.createPdfPages(notebook.id, backgrounds: [
      for (final number in [1, 3])
        PdfPageBackground(
            assetId: 'pdf-study-a',
            pageNumber: number,
            pageWidth: 600,
            pageHeight: 800,
            sourceName: 'Livro.pdf'),
    ]);
  });

  tearDown(() async {
    debugDefaultTargetPlatformOverride = null;
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  Future<void> tick(WidgetTester tester, [int times = 1]) async {
    for (int i = 0; i < times; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  Future<void> until(WidgetTester tester, bool Function() ready) async {
    for (int i = 0; i < 150 && !ready(); i++) {
      await tick(tester);
    }
    expect(ready(), isTrue);
  }

  Finder nav(Finder pane) => find.descendant(
      of: pane,
      matching: find.byKey(const ValueKey('editor-navigation-surface')));
  Matrix4 matrix(WidgetTester tester, Finder pane) => tester
      .widget<Transform>(
        find.descendant(
            of: pane,
            matching: find.byKey(const ValueKey('editor-page-transform'))),
      )
      .transform
      .clone();
  InkController controller(WidgetTester tester) => tester
      .widget<EditorToolbar>(
          find.descendant(of: notesPane, matching: find.byType(EditorToolbar)))
      .controller;

  Future<void> open(
    WidgetTester tester, {
    TargetPlatform platform = TargetPlatform.android,
    bool selectNote = true,
    Size size = const Size(1200, 900),
    Future<SyncOutcome?> Function()? sync,
    bool fromNotebook = false,
    PdfClipService? clipService,
  }) async {
    debugDefaultTargetPlatformOverride = platform;
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final Widget study = StudyModeScreen(
        storage: storage,
        notebookId: notebook.id,
        initialPdfAssetId: 'pdf-study-a',
        initialNotePageId: selectNote ? notebook.pages.single.id : null,
        pdfClipService: clipService,
        onLocalChanged: () {},
        onAutoSync: sync ?? () async => null);
    await tester.pumpWidget(MaterialApp(
        home: fromNotebook
            ? NotebookScreen(
                storage: storage,
                notebookId: notebook.id,
                onLocalChanged: () {},
                onAutoSync: sync ?? () async => null)
            : Builder(
                builder: (context) => Scaffold(
                    body: TextButton(
                        onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(builder: (_) => study)),
                        child: const Text('Abrir estudo'))))));
    if (fromNotebook) {
      await until(
          tester,
          () =>
              find.byTooltip('Modo de estudo').evaluate().isNotEmpty &&
              tester
                      .widget<IconButton>(find.widgetWithIcon(
                          IconButton, Icons.vertical_split_outlined))
                      .onPressed !=
                  null);
      await tester.tap(find.byTooltip('Modo de estudo'));
    } else {
      await tester.tap(find.text('Abrir estudo'));
    }
    await tester.pump(const Duration(milliseconds: 350));
    await until(
        tester,
        () =>
            nav(pdfPane).evaluate().isNotEmpty &&
            (fromNotebook ||
                !selectNote ||
                nav(notesPane).evaluate().isNotEmpty));
    await tester.pump();
  }

  Future<void> draw(WidgetTester tester, Finder pane) async {
    final Offset at = tester.getCenter(nav(pane)) - const Offset(0, 70);
    final TestGesture pen =
        await tester.startGesture(at, kind: PointerDeviceKind.stylus);
    await pen.moveBy(const Offset(30, 15));
    await pen.up();
    await tester.pump();
  }

  void testStudy(String description, Future<void> Function(WidgetTester) body) {
    testWidgets(description, (tester) async {
      try {
        await body(tester);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tick(tester, 30);
        // Disposal flushes reading positions asynchronously. Wait for the
        // serialized preference writes before deleting the temporary directory.
        bool preferencesSaved = false;
        storage.pendingDeviceWrites.then((_) => preferencesSaved = true);
        await until(tester, () => preferencesSaved);
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  Future<Rect> selectClip(WidgetTester tester,
      {PointerDeviceKind kind = PointerDeviceKind.stylus}) async {
    if (!tester
        .widget<PdfRegionSelector>(find.byType(PdfRegionSelector))
        .controller
        .enabled) {
      await tester.tap(find.byTooltip('Recortar trecho do PDF'));
    }
    await tester.pump();
    final selectionSurface =
        find.byKey(const ValueKey('pdf-region-selection-surface'));
    final center = tester.getCenter(nav(pdfPane));
    final pen =
        await tester.startGesture(center + const Offset(50, 30), kind: kind);
    await pen.moveTo(center - const Offset(50, 30));
    await pen.up();
    await tester.pump();
    expect(selectionSurface, findsOneWidget);
    final selection = tester
        .widget<PdfRegionSelector>(find.byType(PdfRegionSelector))
        .controller;
    expect(selection.canSend, isTrue);
    return selection.region!;
  }

  testStudy('recorte com mouse usa coordenadas do PDF e não desloca o painel',
      (tester) async {
    final service = _TestClipService(storage);
    await open(tester, platform: TargetPlatform.windows, clipService: service);
    final before = matrix(tester, pdfPane);
    final region = await selectClip(tester, kind: PointerDeviceKind.mouse);
    expect(region.width, closeTo(100 / before.storage[0], .001));
    expect(region.height, closeTo(60 / before.storage[0], .001));
    expect(matrix(tester, pdfPane), before);
    final send = tester
        .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Enviar para anotações'))
        .onPressed!;
    final toolBeforeInsert = controller(tester).tool;
    send();
    send();
    await tester.pump();
    await until(
        tester,
        () =>
            controller(tester).imageBlocks.isNotEmpty &&
            find.text('Trecho inserido nas anotações.').evaluate().isNotEmpty);
    final block = controller(tester).imageBlocks.single;
    expect(service.calls, 1);
    expect(service.selection, region);
    expect(service.background!.pageNumber, 1);
    expect(block.width / block.height, closeTo(10, .001));
    expect(controller(tester).tool, toolBeforeInsert);
    expect(controller(tester).selectedImageId, block.id);
    expect(
        (await tester
                .runAsync(() => storage.loadPage(notebook.pages.single.id)))!
            .imageBlocks
            .single
            .assetId,
        block.assetId);
    expect(await tester.runAsync(() => storage.findImageAsset(block.assetId)),
        isNotNull);
    controller(tester).beginImageTransform(block.id);
    controller(tester).moveSelectedImage(const Offset(20, 10));
    controller(tester).endImageTransform();
    expect(
        controller(tester).imageBlocks.single.dx, closeTo(block.dx + 20, .001));
    controller(tester).undo();
    controller(tester).undo();
    expect(controller(tester).imageBlocks, isEmpty);
    controller(tester).redo();
    expect(controller(tester).imageBlocks.single.assetId, block.assetId);
    controller(tester).selectImage(block.id);
    controller(tester).deleteSelectedImage();
    expect(controller(tester).imageBlocks, isEmpty);
  });

  testStudy(
      'dedos movem o PDF no modo recorte sem criar seleção; zoom mantém coordenadas',
      (tester) async {
    await open(tester);
    await tester.tap(find.byTooltip('Recortar trecho do PDF'));
    await tester.pump();
    final selection = tester
        .widget<PdfRegionSelector>(find.byType(PdfRegionSelector))
        .controller;
    final before = matrix(tester, pdfPane);
    await tester.drag(nav(pdfPane), const Offset(-25, -35));
    await tester.pump();
    expect(matrix(tester, pdfPane), isNot(before));
    expect(selection.region, isNull);
    final center = tester.getCenter(nav(pdfPane));
    final first =
        await tester.startGesture(center - const Offset(40, 0), pointer: 41);
    final second =
        await tester.startGesture(center + const Offset(40, 0), pointer: 42);
    await tester.pump();
    await first.moveTo(center - const Offset(100, 0));
    await second.moveTo(center + const Offset(100, 0));
    await tester.pump();
    await first.up();
    await second.up();
    expect(matrix(tester, pdfPane).storage[0], greaterThan(before.storage[0]));
    final region = await selectClip(tester);
    expect(
        region.width, closeTo(100 / matrix(tester, pdfPane).storage[0], .001));
    await tester.tap(find.byTooltip('Dividir ao meio'));
    await tester.pump();
    expect(selection.region, region);
    expect(controller(tester).strokes, isEmpty);
  });

  testStudy('S Pen seleciona sem rabiscar e troca de PDF cancela a seleção',
      (tester) async {
    final service = _TestClipService(storage);
    await open(tester, clipService: service);
    await selectClip(tester);
    final selection = tester
        .widget<PdfRegionSelector>(find.byType(PdfRegionSelector))
        .controller;
    await tester.tap(find.byTooltip('Próxima página do PDF'));
    await tester.pump();
    await until(tester, () => nav(pdfPane).evaluate().isNotEmpty);
    expect(selection.enabled, isFalse);
    expect(selection.region, isNull);
    expect(
        (await tester.runAsync(() => storage.loadPage(pdfPages.first.id)))!
            .strokes,
        isEmpty);
    expect(service.calls, 0);
    await selectClip(tester);
    await tester.tap(find.byTooltip('Cancelar recorte'));
    await tester.pump();
    expect(selection.enabled, isFalse);
    expect(controller(tester).imageBlocks, isEmpty);
  });

  testStudy(
      'PDF ausente mantém seleção para tentar novamente sem inserir imagem',
      (tester) async {
    final service = _TestClipService(storage)..fail = true;
    await open(tester, clipService: service);
    await selectClip(tester);
    await tester.tap(find.text('Enviar para anotações'));
    await until(
        tester,
        () => find
            .text('Aguarde o download deste PDF antes de recortar.')
            .evaluate()
            .isNotEmpty);
    expect(controller(tester).imageBlocks, isEmpty);
    expect(
        tester
            .widget<PdfRegionSelector>(find.byType(PdfRegionSelector))
            .controller
            .canSend,
        isTrue);
    service.fail = false;
    await tester.tap(find.text('Enviar para anotações'));
    await until(tester, () => controller(tester).imageBlocks.isNotEmpty);
    expect(controller(tester).imageBlocks, hasLength(1));
  });

  testStudy(
      'falha ao salvar mantém recorte e arquivo sem duplicar na tentativa seguinte',
      (tester) async {
    final service = _TestClipService(storage)
      ..beforeReturn = () => storage.failSave = true;
    await open(tester, clipService: service);
    await selectClip(tester);
    await tester.tap(find.text('Enviar para anotações'));
    await until(
        tester,
        () => find
            .text(
                'O recorte foi inserido, mas ainda não foi salvo. Tente salvar novamente antes de sair.')
            .evaluate()
            .isNotEmpty);
    final block = controller(tester).imageBlocks.single;
    expect(await tester.runAsync(() => storage.findImageAsset(block.assetId)),
        isNotNull);
    expect(service.calls, 1);
    storage.failSave = false;
    await tester.tap(find.byTooltip('Sair do modo de estudo'));
    await until(tester, () => find.byType(StudyModeScreen).evaluate().isEmpty);
    expect(
        (await tester
                .runAsync(() => storage.loadPage(notebook.pages.single.id)))!
            .imageBlocks
            .single
            .assetId,
        block.assetId);
  });

  testStudy('sem destino escolhido não cria página nem arquivo automaticamente',
      (tester) async {
    final service = _TestClipService(storage);
    await open(tester, selectNote: false, clipService: service);
    await selectClip(tester);
    await tester.tap(find.text('Enviar para anotações'));
    await tester.pump();
    expect(
        find.text(
            'Escolha ou crie uma página de anotações para receber o recorte.'),
        findsOneWidget);
    expect(service.calls, 0);
    expect((await tester.runAsync(storage.loadLibrary))!.notebooks.single.pages,
        hasLength(3));
  });

  testStudy('abre pelo caderno sem criar anotações automaticamente',
      (tester) async {
    await open(tester, fromNotebook: true);
    expect(find.text('Escolha onde fazer suas anotações.'), findsOneWidget);
    expect(find.byType(NotebookInkEditorScreen), findsOneWidget);
    final library = (await tester.runAsync(storage.loadLibrary))!;
    expect(library.notebooks.single.pages, hasLength(3));
  });

  testStudy(
      'divisória redimensiona e alterna disposição sem perder posição ou tinta',
      (tester) async {
    await open(tester);
    await draw(tester, notesPane);
    expect(controller(tester).strokes, hasLength(1));
    final Matrix4 before = matrix(tester, notesPane);
    final double width = tester.getSize(pdfPane).width;
    await tester.drag(
        find.byKey(const ValueKey('study-divider')), const Offset(130, 0));
    await tester.pump();
    expect(tester.getSize(pdfPane).width, greaterThan(width + 80));
    expect(matrix(tester, notesPane), before);
    await tester.tap(find.byTooltip('Alternar disposição dos painéis'));
    await tester.pump();
    expect(tester.getTopLeft(notesPane).dy,
        greaterThan(tester.getBottomLeft(pdfPane).dy));
    expect(controller(tester).strokes, hasLength(1));
    expect(matrix(tester, notesPane), before);
    expect(tester.takeException(), isNull);
  });

  testStudy('PDF só permite leitura e paginação não troca as anotações',
      (tester) async {
    await open(tester);
    await draw(tester, pdfPane);
    await tick(tester, 30);
    expect(
        (await tester.runAsync(() => storage.loadPage(pdfPages.first.id)))!
            .strokes,
        isEmpty);
    expect(find.descendant(of: pdfPane, matching: find.byType(EditorToolbar)),
        findsNothing);
    await draw(tester, notesPane);
    await tester.tap(find.byTooltip('Próxima página do PDF'));
    await tester.pump();
    await until(tester, () => nav(pdfPane).evaluate().isNotEmpty);
    expect(
        tester
            .widget<NotebookInkEditorScreen>(find.descendant(
                of: pdfPane, matching: find.byType(NotebookInkEditorScreen)))
            .pageId,
        pdfPages.last.id);
    expect(controller(tester).strokes, hasLength(1));
    expect(
        tester
            .widget<DropdownButton<String>>(
                find.byKey(const ValueKey('study-pdf-page-picker')))
            .items!
            .map((item) => (item.child as Text).data)
            .toList(),
        ['Página 1', 'Página 3']);
  });

  testStudy(
      'salva a tinta ao trocar de página e exclui PDFs do seletor de notas',
      (tester) async {
    final second =
        (await tester.runAsync(() => storage.createPage(notebook.id)))!;
    await open(tester);
    await draw(tester, notesPane);
    await tester.tap(find.byTooltip('Escolher página de anotações'));
    await until(tester, () => find.byType(AlertDialog).evaluate().isNotEmpty);
    expect(find.byKey(ValueKey('study-choice-${pdfPages.first.id}')),
        findsNothing);
    await tester.tap(find.byKey(ValueKey('study-choice-${second.id}')));
    await until(
        tester,
        () =>
            find
                .byKey(ValueKey('study-note-${second.id}'))
                .evaluate()
                .isNotEmpty &&
            nav(notesPane).evaluate().isNotEmpty);
    expect(controller(tester).strokes, isEmpty);
    expect(
        (await tester
                .runAsync(() => storage.loadPage(notebook.pages.single.id)))!
            .strokes,
        hasLength(1));
  });

  testStudy('cria anotações na pasta escolhida', (tester) async {
    final folder = (await tester
        .runAsync(() => storage.createFolder(notebook.id, 'Estudos')))!;
    await open(tester, selectNote: false);
    await tester.tap(find.byTooltip('Nova página de anotações'));
    await until(
        tester,
        () => find
            .byKey(ValueKey('study-choice-${folder.id}'))
            .evaluate()
            .isNotEmpty);
    await tester.tap(find.byKey(ValueKey('study-choice-${folder.id}')));
    await until(tester, () => nav(notesPane).evaluate().isNotEmpty);
    final library = (await tester.runAsync(storage.loadLibrary))!;
    final page = library.notebooks.single.pages
        .singleWhere((page) => page.folderId == folder.id);
    expect(
        tester
            .widget<NotebookInkEditorScreen>(find.descendant(
                of: notesPane, matching: find.byType(NotebookInkEditorScreen)))
            .pageId,
        page.id);
  });

  testStudy('rodinha movimenta somente o painel sob o cursor, com a tela presa',
      (tester) async {
    await open(tester, platform: TargetPlatform.windows);
    await tester.tap(find.byTooltip('Prender tela para escrever'));
    await tester.pump();
    final notesBefore = matrix(tester, notesPane);
    final pdfBefore = matrix(tester, pdfPane);
    await tester.sendEventToBinding(PointerScrollEvent(
        position: tester.getCenter(nav(notesPane)),
        scrollDelta: const Offset(0, 120)));
    await tester.pump();
    expect(matrix(tester, notesPane).getTranslation().y,
        closeTo(notesBefore.getTranslation().y - 120, .001));
    expect(matrix(tester, notesPane).storage[0], notesBefore.storage[0]);
    expect(matrix(tester, pdfPane), pdfBefore);
    await tester.sendEventToBinding(PointerScrollEvent(
        position: tester.getCenter(nav(notesPane)),
        scrollDelta: const Offset(0, -120)));
    await tester.pump();
    expect(matrix(tester, notesPane), notesBefore);
    await tester.sendEventToBinding(PointerScrollEvent(
        position: tester.getCenter(nav(pdfPane)),
        scrollDelta: const Offset(0, 120)));
    await tester.pump();
    expect(matrix(tester, pdfPane).getTranslation().y,
        closeTo(pdfBefore.getTranslation().y - 120, .001));
    expect(matrix(tester, pdfPane).storage[0], pdfBefore.storage[0]);
    expect(matrix(tester, notesPane), notesBefore);
    expect(find.byTooltip('Desbloquear tela para mover'), findsOneWidget);
  });

  testStudy('Windows digita e salva ao sair; mouse e Ctrl+roda independentes',
      (tester) async {
    await open(tester, platform: TargetPlatform.windows);
    final Matrix4 notesBefore = matrix(tester, notesPane);
    final Matrix4 pdfBefore = matrix(tester, pdfPane);
    final Offset readerCenter = tester.getCenter(nav(pdfPane));
    final mouse =
        await tester.startGesture(readerCenter, kind: PointerDeviceKind.mouse);
    await mouse.moveBy(const Offset(-40, -60));
    await mouse.up();
    await tester.pump();
    expect(matrix(tester, pdfPane), isNot(pdfBefore));
    expect(matrix(tester, notesPane), notesBefore);
    final double scale = matrix(tester, pdfPane).storage[0];
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendEventToBinding(PointerScrollEvent(
        position: readerCenter, scrollDelta: const Offset(0, -140)));
    await tester.pump();
    expect(matrix(tester, pdfPane).storage[0], greaterThan(scale));
    await tester.sendEventToBinding(PointerScrollEvent(
        position: readerCenter, scrollDelta: const Offset(0, 200)));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(matrix(tester, pdfPane).storage[0], lessThan(scale));
    expect(matrix(tester, notesPane), notesBefore);
    final editPoint = tester.getCenter(nav(notesPane)) - const Offset(0, 70);
    for (int click = 0; click < 2; click++) {
      final mouseClick =
          await tester.startGesture(editPoint, kind: PointerDeviceKind.mouse);
      await mouseClick.up();
      await tester.pump(const Duration(milliseconds: 80));
    }
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'Resumo do capítulo');
    await tester.tap(find.byTooltip('Sair do modo de estudo'));
    await until(tester, () => find.byType(StudyModeScreen).evaluate().isEmpty);
    final document = (await tester
        .runAsync(() => storage.loadPage(notebook.pages.single.id)))!;
    expect(document.textBlocks.single.text, 'Resumo do capítulo');
  });

  testStudy('falha de gravação impede sair e trocar a nota', (tester) async {
    await open(tester);
    await draw(tester, notesPane);
    storage.failSave = true;
    await tester.tap(find.byTooltip('Sair do modo de estudo'));
    await tick(tester, 10);
    expect(find.byType(StudyModeScreen), findsOneWidget);
    expect(
        find.text(
            'Não foi possível salvar. Termine o traço e tente novamente.'),
        findsOneWidget);
    await tester.tap(find.byTooltip('Escolher página de anotações'));
    await tick(tester, 10);
    expect(find.byType(AlertDialog), findsNothing);
    expect(controller(tester).strokes, hasLength(1));
    storage.failSave = false;
    await tester.tap(find.byTooltip('Sair do modo de estudo'));
    await until(tester, () => find.byType(StudyModeScreen).evaluate().isEmpty);
    expect(
        (await tester
                .runAsync(() => storage.loadPage(notebook.pages.single.id)))!
            .strokes,
        hasLength(1));
  });

  testStudy('sincronização é única e saída espera sync em andamento',
      (tester) async {
    int calls = 0;
    final Completer<SyncOutcome?> sync = Completer<SyncOutcome?>();
    await open(tester, sync: () {
      calls++;
      return sync.future;
    });
    await tester.drag(nav(pdfPane), const Offset(-60, -60));
    await tester.pump();
    final Matrix4 readerBefore = matrix(tester, pdfPane);
    await draw(tester, notesPane);
    await tester.pump(const Duration(seconds: 10));
    await until(tester, () => calls == 1);
    await tester.tap(find.byTooltip('Sair do modo de estudo'));
    await tick(tester, 3);
    expect(find.byType(StudyModeScreen), findsOneWidget);
    sync.complete(SyncOutcome.merged);
    await until(tester, () => find.byType(StudyModeScreen).evaluate().isEmpty);
    expect(calls, 1);
    expect(readerBefore, isNot(Matrix4.identity()));
    expect(
        (await tester
                .runAsync(() => storage.loadPage(notebook.pages.single.id)))!
            .strokes,
        hasLength(1));
  });

  testStudy('aguarda a mescla adiada até levantar a caneta antes de sair',
      (tester) async {
    int calls = 0;
    final Completer<SyncOutcome?> sync = Completer<SyncOutcome?>();
    await open(tester, sync: () {
      calls++;
      return sync.future;
    });
    await tester.pump(const Duration(seconds: 10));
    await until(tester, () => calls == 1);
    final Offset at = tester.getCenter(nav(notesPane)) - const Offset(0, 70);
    final pen = await tester.startGesture(at, kind: PointerDeviceKind.stylus);
    await pen.moveBy(const Offset(35, 10));
    sync.complete(SyncOutcome.merged);
    await tick(tester, 25);
    storage.delayedPageId = notebook.pages.single.id;
    final Completer<void> gate = Completer<void>();
    storage.readGate = gate;
    try {
      await pen.up();
      await tester.pump();
      await tester.tap(find.byTooltip('Sair do modo de estudo'));
      await tick(tester, 5);
      expect(find.byType(StudyModeScreen), findsOneWidget);
    } finally {
      gate.complete();
    }
    await until(tester, () => find.byType(StudyModeScreen).evaluate().isEmpty);
    expect(
        (await tester
                .runAsync(() => storage.loadPage(notebook.pages.single.id)))!
            .strokes,
        hasLength(1));
  });

  testStudy('tela estreita abre painéis verticais sem erros', (tester) async {
    await open(tester, size: const Size(600, 1000));
    expect(tester.getTopLeft(notesPane).dy,
        greaterThan(tester.getBottomLeft(pdfPane).dy));
    expect(tester.takeException(), isNull);
  });

  testStudy('pinça no tablet amplia só o painel tocado', (tester) async {
    await open(tester);
    final Matrix4 notesBefore = matrix(tester, notesPane);
    final double scale = matrix(tester, pdfPane).storage[0];
    final Offset center = tester.getCenter(nav(pdfPane));
    final first =
        await tester.startGesture(center - const Offset(40, 0), pointer: 11);
    final second =
        await tester.startGesture(center + const Offset(40, 0), pointer: 12);
    await tester.pump();
    await first.moveTo(center - const Offset(100, 0));
    await second.moveTo(center + const Offset(100, 0));
    await tester.pump();
    await first.up();
    await second.up();
    expect(matrix(tester, pdfPane).storage[0], greaterThan(scale));
    expect(matrix(tester, notesPane), notesBefore);
    expect(controller(tester).strokes, isEmpty);
  });

  testStudy(
      'atualização remota preserva navegação dos dois painéis e tinta local',
      (tester) async {
    int calls = 0;
    final Completer<SyncOutcome?> sync = Completer<SyncOutcome?>();
    await open(tester, sync: () {
      calls++;
      return sync.future;
    });
    await tester.drag(nav(pdfPane), const Offset(-80, -70));
    await tester.pump();
    final Matrix4 readerBefore = matrix(tester, pdfPane);
    final Matrix4 notesBefore = matrix(tester, notesPane);
    await tester.pump(const Duration(seconds: 10));
    await until(tester, () => calls == 1);
    // Keep writing while a downloaded snapshot is being applied.
    await draw(tester, notesPane);
    await tester.runAsync(() async {
      final remote = await storage.loadPage(pdfPages.first.id);
      await storage.savePage(
          notebook.id,
          InkDocument(
              id: remote.id,
              title: 'Livro atualizado',
              strokes: remote.strokes,
              pdfBackground: remote.pdfBackground,
              updatedAt: DateTime.now().toUtc()));
    });
    sync.complete(SyncOutcome.merged);
    await until(
        tester, () => find.text('Livro atualizado').evaluate().isNotEmpty);
    await tick(tester, 25);
    expect(matrix(tester, pdfPane), readerBefore);
    expect(matrix(tester, notesPane), notesBefore);
    expect(controller(tester).strokes, hasLength(1));
    expect(calls, 1);
  });
}
