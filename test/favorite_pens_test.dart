import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inksync/src/editor/editor_toolbar.dart';
import 'package:inksync/src/editor/ink_controller.dart';
import 'package:inksync/src/model/favorite_pen.dart';
import 'package:inksync/src/model/ink_document.dart';
import 'package:inksync/src/storage/favorite_pen_store.dart';

class _MemoryPersistence implements FavoritePenPersistence {
  String? contents;
  bool failRead = false;
  bool failWrite = false;
  Completer<void>? readGate;
  Completer<void>? writeGate;
  int writes = 0;

  @override
  Future<String?> read() async {
    if (readGate != null) await readGate!.future;
    if (failRead) throw const FileSystemException('read failed');
    return contents;
  }

  @override
  Future<void> write(String value) async {
    if (writeGate != null) await writeGate!.future;
    if (failWrite) throw const FileSystemException('write failed');
    contents = value;
    writes++;
  }
}

const FavoritePen _purplePencil = FavoritePen(
    style: InkStrokeStyle.pencil, color: Color(0xFF7B1FA2), width: 7.3);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('primeiro uso oferece três favoritas sem escrever no armazenamento',
      () async {
    final _MemoryPersistence disk = _MemoryPersistence();
    final FavoritePenStore store = FavoritePenStore(persistence: disk);
    addTearDown(store.dispose);
    await store.load();
    expect(store.pens.map((FavoritePen pen) => pen.toJson()),
        FavoritePen.defaults.map((FavoritePen pen) => pen.toJson()));
    expect(disk.writes, 0);
    expect(() => store.pens.clear(), throwsUnsupportedError);
  });

  test('configuração inválida recupera padrões e preserva slots válidos',
      () async {
    for (final String contents in <String>[
      '{invalid',
      '[]',
      '{"version":1,"pens":[null,{},{}]}',
      '{"version":1,"pens":[{"style":"laser","color":4278190080,"width":3}]}',
    ]) {
      final FavoritePenStore store = FavoritePenStore(
          persistence: _MemoryPersistence()..contents = contents);
      await store.load();
      expect(store.pens.first.toJson(), FavoritePen.defaults.first.toJson());
      store.dispose();
    }
    final FavoritePenStore store = FavoritePenStore(
        persistence: _MemoryPersistence()
          ..contents = jsonEncode(<String, Object>{
            'version': 1,
            'pens': <Object>[
              <String, Object>{'style': 'pencil', 'color': -1, 'width': 4},
              _purplePencil.toJson(),
              <String, Object>{
                'style': 'ballpoint',
                'color': 0xFF202124,
                'width': 100
              },
            ]
          }));
    addTearDown(store.dispose);
    await store.load();
    expect(store.pens[0].toJson(), FavoritePen.defaults[0].toJson());
    expect(store.pens[1].toJson(), _purplePencil.toJson());
    expect(store.pens[2].toJson(), FavoritePen.defaults[2].toJson());
    expect(
        FavoritePen.tryParse(<String, Object>{
          'style': 'ballpoint',
          'color': 0xFF000000,
          'width': double.nan,
        }),
        isNull);
  });

  test('favoritas sobrevivem a novo store e atualização do mesmo arquivo',
      () async {
    final Directory directory =
        await Directory.systemTemp.createTemp('inksync-favorite-pens-');
    try {
      final FileFavoritePenPersistence disk =
          FileFavoritePenPersistence(directoryProvider: () async => directory);
      final FavoritePenStore first = FavoritePenStore(persistence: disk);
      await first.replace(0, _purplePencil);
      await first.replace(1, FavoritePen.defaults[2]);
      first.dispose();
      final FavoritePenStore reopened = FavoritePenStore(persistence: disk);
      await reopened.load();
      expect(reopened.pens[0].toJson(), _purplePencil.toJson());
      expect(reopened.pens[1].toJson(), FavoritePen.defaults[2].toJson());
      expect(await directory.list().length, 1);
      reopened.dispose();
    } finally {
      await directory.delete(recursive: true);
    }
  });

  test(
      'edição aguarda carregamento e gravações concorrentes mantêm todos os slots',
      () async {
    final _MemoryPersistence disk = _MemoryPersistence()
      ..readGate = Completer<void>()
      ..writeGate = Completer<void>();
    final FavoritePenStore store = FavoritePenStore(persistence: disk);
    addTearDown(store.dispose);
    final Future<void> loaded = store.load();
    final Future<void> first = store.replace(0, _purplePencil);
    final Future<void> second = store.replace(1, FavoritePen.defaults[2]);
    disk.readGate!.complete();
    await loaded;
    expect(store.pens[0].toJson(), FavoritePen.defaults[0].toJson());
    disk.writeGate!.complete();
    await Future.wait(<Future<void>>[first, second]);
    expect(disk.writes, 2);
    final FavoritePenStore reopened = FavoritePenStore(persistence: disk);
    await reopened.load();
    expect(reopened.pens[0].toJson(), _purplePencil.toJson());
    expect(reopened.pens[1].toJson(), FavoritePen.defaults[2].toJson());
    reopened.dispose();
  });

  test(
      'falhas de leitura e gravação não substituem favoritas e permitem tentar de novo',
      () async {
    final _MemoryPersistence disk = _MemoryPersistence()..failRead = true;
    final FavoritePenStore store = FavoritePenStore(persistence: disk);
    addTearDown(store.dispose);
    await expectLater(
        store.replace(0, _purplePencil), throwsA(isA<FileSystemException>()));
    expect(disk.writes, 0);
    disk
      ..failRead = false
      ..failWrite = true;
    await expectLater(
        store.replace(0, _purplePencil), throwsA(isA<FileSystemException>()));
    expect(store.pens[0].toJson(), FavoritePen.defaults[0].toJson());
    disk.failWrite = false;
    await store.replace(0, _purplePencil);
    expect(store.pens[0].toJson(), _purplePencil.toJson());
  });

  test('trocar favorita preserva conteúdo, histórico e limpeza da seleção', () {
    final InkController controller = InkController();
    addTearDown(controller.dispose);
    controller.addImageBlock(
        assetId: 'image',
        sourceName: 'test.png',
        width: 100,
        height: 100,
        position: const Offset(10, 10));
    final int revision = controller.contentRevision;
    expect(controller.selectedImage, isNotNull);
    controller.useFavoritePen(_purplePencil);
    expect(controller.selectedImage, isNull);
    expect(controller.imageBlocks, hasLength(1));
    expect(controller.contentRevision, revision);
    expect(controller.usesFavoritePen(_purplePencil), isTrue);
    expect(controller.penStyle, InkStrokeStyle.pencil);
    expect(controller.penWidth, 7.3);
    controller.undo();
    expect(controller.imageBlocks, isEmpty);
    controller.useFavoritePen(FavoritePen.defaults[2]);
    expect(controller.canRedo, isTrue);
    controller.redo();
    expect(controller.imageBlocks, hasLength(1));
    controller.selectTool(EditorTool.eraser);
    expect(controller.usesFavoritePen(FavoritePen.defaults[2]), isFalse);
  });

  test(
      'marca-texto favorito desenha realce e caneta seguinte restaura estilo e espessura',
      () {
    final InkController controller = InkController();
    addTearDown(controller.dispose);
    controller.useFavoritePen(FavoritePen.defaults[2]);
    controller.begin(const PointerDownEvent(
        kind: PointerDeviceKind.stylus, position: Offset(20, 20)));
    controller.end(const PointerUpEvent(
        kind: PointerDeviceKind.stylus, position: Offset(50, 20)));
    expect(controller.strokes.single.style, InkStrokeStyle.highlighter);
    expect(controller.strokes.single.width, 27);
    expect(controller.strokes.single.colorValue >> 24, 90);
    controller.useFavoritePen(_purplePencil);
    controller.begin(const PointerDownEvent(
        kind: PointerDeviceKind.stylus, position: Offset(20, 40)));
    controller.end(const PointerUpEvent(
        kind: PointerDeviceKind.stylus, position: Offset(50, 40)));
    expect(controller.strokes.last.style, InkStrokeStyle.pencil);
    expect(controller.strokes.last.width, 7.3);
    expect(controller.strokes.last.colorValue, 0xFF7B1FA2);
  });

  Future<void> openToolbar(
      WidgetTester tester, InkController controller, FavoritePenStore store,
      {double width = 700}) async {
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await tester.binding.setSurfaceSize(null);
      controller.dispose();
      store.dispose();
    });
    await tester.binding.setSurfaceSize(Size(width, 800));
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Align(
      alignment: Alignment.bottomCenter,
      child: ListenableBuilder(
          listenable: controller,
          builder: (BuildContext context, Widget? child) => EditorToolbar(
                controller: controller,
                favoritePenStore: store,
                onClear: () {},
                onInsertImage: () {},
                onTakePhoto: () {},
              )),
    ))));
    await tester.pumpAndSettle();
  }

  testWidgets(
      'Android oferece três favoritas com um toque e destaque fiel à ferramenta',
      (WidgetTester tester) async {
    final InkController controller = InkController();
    final FavoritePenStore store =
        FavoritePenStore(persistence: _MemoryPersistence());
    await openToolbar(tester, controller, store);
    for (int index = 0; index < 3; index++) {
      final Finder button = find.byKey(ValueKey<String>('favorite-pen-$index'));
      expect(button.hitTestable(), findsOneWidget);
      expect(tester.getSize(button), const Size(48, 48));
      await tester.tap(button);
      await tester.pump();
      expect(controller.usesFavoritePen(store.pens[index]), isTrue);
    }
    expect(find.byTooltip('Imagens').hitTestable(), findsOneWidget);
    await tester.tap(find.byTooltip('Borracha'));
    await tester.pump();
    expect(controller.usesFavoritePen(store.pens[2]), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'pressionar favorita edita tipo cor espessura e salva para reabertura',
      (WidgetTester tester) async {
    final _MemoryPersistence disk = _MemoryPersistence();
    final FavoritePenStore store = FavoritePenStore(persistence: disk);
    final InkController controller = InkController();
    await openToolbar(tester, controller, store);
    await tester
        .longPress(find.byKey(const ValueKey<String>('favorite-pen-0')));
    await tester.pumpAndSettle();
    expect(find.text('Editar favorita 1'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey<String>('favorite-pen-style')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lápis').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Cor favorita: Roxo'));
    await tester.drag(find.byKey(const ValueKey<String>('favorite-pen-width')),
        const Offset(40, 0));
    await tester.pumpAndSettle();
    final double width = tester
        .widget<Slider>(
            find.byKey(const ValueKey<String>('favorite-pen-width')))
        .value;
    await tester.tap(find.text('Salvar'));
    await tester.pumpAndSettle();
    expect(find.text('Editar favorita 1'), findsNothing);
    expect(store.pens[0].style, InkStrokeStyle.pencil);
    expect(store.pens[0].color, const Color(0xFF7B1FA2));
    expect(store.pens[0].width, width);
    expect(controller.contentRevision, 0);
    await tester.tap(find.byKey(const ValueKey<String>('favorite-pen-0')));
    await tester.pump();
    expect(controller.usesFavoritePen(store.pens[0]), isTrue);
    final FavoritePenStore reopened = FavoritePenStore(persistence: disk);
    await reopened.load();
    expect(reopened.pens[0].toJson(), store.pens[0].toJson());
    reopened.dispose();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'cancelar não salva; erro de gravação mantém editor aberto para tentar novamente',
      (WidgetTester tester) async {
    final _MemoryPersistence disk = _MemoryPersistence();
    final FavoritePenStore store = FavoritePenStore(persistence: disk);
    final InkController controller = InkController();
    await openToolbar(tester, controller, store);
    controller.useFavoritePen(_purplePencil);
    await tester
        .longPress(find.byKey(const ValueKey<String>('favorite-pen-0')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Usar configuração atual'));
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(disk.writes, 0);
    expect(store.pens[0].toJson(), FavoritePen.defaults[0].toJson());
    await tester
        .longPress(find.byKey(const ValueKey<String>('favorite-pen-0')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Usar configuração atual'));
    disk.failWrite = true;
    await tester.tap(find.text('Salvar'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Não foi possível salvar.'), findsOneWidget);
    expect(store.pens[0].toJson(), FavoritePen.defaults[0].toJson());
    disk.failWrite = false;
    await tester.tap(find.text('Salvar'));
    await tester.pumpAndSettle();
    expect(store.pens[0].style, _purplePencil.style);
    expect(store.pens[0].color, _purplePencil.color);
    expect(store.pens[0].width, _purplePencil.width);
    expect(store.pens[0].response, controller.effectivePenResponse);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'menu permite personalizar em tela estreita sem pressionar por longo tempo',
      (WidgetTester tester) async {
    final FavoritePenStore store =
        FavoritePenStore(persistence: _MemoryPersistence());
    await openToolbar(tester, InkController(), store, width: 320);
    await tester.tap(find.byTooltip('Mais ferramentas'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Personalizar canetas favoritas'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Favorita 2: Esferográfica'));
    await tester.pumpAndSettle();
    expect(find.text('Editar favorita 2'), findsOneWidget);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('Windows não recebe atalhos nem menu de favoritas',
      (WidgetTester tester) async {
    await openToolbar(tester, InkController(),
        FavoritePenStore(persistence: _MemoryPersistence()));
    expect(find.byKey(const ValueKey<String>('favorite-pen-0')), findsNothing);
    await tester.tap(find.byTooltip('Mais ferramentas'));
    await tester.pumpAndSettle();
    expect(find.text('Personalizar canetas favoritas'), findsNothing);
    expect(find.byIcon(Icons.text_fields), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
