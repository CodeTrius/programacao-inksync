import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inksync/src/editor/editor_toolbar.dart';
import 'package:inksync/src/editor/editor_zoom_controls.dart';
import 'package:inksync/src/editor/ink_controller.dart';

void main() {
  Future<void> withPlatform(WidgetTester tester, TargetPlatform platform,
      Future<void> Function() body) async {
    debugDefaultTargetPlatformOverride = platform;
    try {
      await body();
    } finally {
      await tester.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
      await tester.binding.setSurfaceSize(null);
    }
  }

  Future<void> openToolbar(WidgetTester tester, InkController controller,
      {double width = 800,
      VoidCallback? onInsertImage,
      VoidCallback? onTakePhoto,
      VoidCallback? onFinishText,
      VoidCallback? onDeleteText,
      VoidCallback? onClear}) async {
    await tester.binding.setSurfaceSize(Size(width, 700));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
          body: Align(
        alignment: Alignment.bottomCenter,
        child: ListenableBuilder(
          listenable: controller,
          builder: (BuildContext context, Widget? child) => EditorToolbar(
            controller: controller,
            onClear: onClear ?? () {},
            onInsertImage: onInsertImage ?? () {},
            onTakePhoto: onTakePhoto,
            onPasteImage:
                defaultTargetPlatform == TargetPlatform.windows ? () {} : null,
            onFinishText: onFinishText,
            onDeleteText: onDeleteText,
          ),
        ),
      )),
    ));
  }

  testWidgets('Windows remove Tt e mantém imagens e desenho disponíveis',
      (WidgetTester tester) async {
    final InkController controller = InkController();
    addTearDown(controller.dispose);
    await withPlatform(tester, TargetPlatform.windows, () async {
      await openToolbar(tester, controller);
      expect(find.byKey(const ValueKey<String>('desktop-editor-toolbar')),
          findsOneWidget);
      expect(find.byTooltip('Caneta: Esferográfica'), findsNothing);
      expect(find.byTooltip('Digitar texto'), findsNothing);
      expect(find.byIcon(Icons.text_fields), findsNothing);
      expect(find.byTooltip('Inserir imagem'), findsOneWidget);
      await tester.tap(find.byTooltip('Mais ferramentas'));
      await tester.pumpAndSettle();
      expect(find.text('Digitar texto'), findsNothing);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Ferramentas de desenho'));
      await tester.pumpAndSettle();
      expect(find.text('Caneta: Esferográfica'), findsOneWidget);
      expect(find.text('Régua'), findsOneWidget);
      await tester.tap(find.text('Borracha'));
      await tester.pumpAndSettle();
      expect(controller.tool, EditorTool.eraser);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('remover Tt preserva concluir e excluir o texto em edição',
      (WidgetTester tester) async {
    final controller = InkController();
    addTearDown(controller.dispose);
    await withPlatform(tester, TargetPlatform.windows, () async {
      int finished = 0;
      int deleted = 0;
      await openToolbar(tester, controller,
          onFinishText: () => finished++, onDeleteText: () => deleted++);
      expect(find.byIcon(Icons.text_fields), findsNothing);
      await tester.tap(find.byTooltip('Concluir texto (Esc)'));
      await tester.tap(find.byTooltip('Excluir texto atual'));
      expect(finished, 1);
      expect(deleted, 1);
    });
  });

  testWidgets('tablet usa alvos de toque maiores e ajustes de tinta em retrato',
      (WidgetTester tester) async {
    final InkController controller = InkController();
    addTearDown(controller.dispose);
    await withPlatform(tester, TargetPlatform.android, () async {
      await openToolbar(tester, controller, width: 700);
      expect(find.byKey(const ValueKey<String>('touch-editor-toolbar')),
          findsOneWidget);
      expect(find.byTooltip('Digitar texto'), findsNothing);
      expect(tester.getSize(find.byTooltip('Borracha')).width,
          greaterThanOrEqualTo(48));
      expect(tester.getSize(find.byTooltip('Borracha')).height,
          greaterThanOrEqualTo(48));
      expect(find.byTooltip('Cor da caneta'), findsNothing);
      await tester.tap(find.byTooltip('Cor e espessura'));
      await tester.pumpAndSettle();
      expect(find.byType(Slider), findsOneWidget);
      await tester.tap(find.byTooltip('Cor da caneta').at(2));
      await tester.pumpAndSettle();
      expect(controller.selectedColor, const Color(0xFFD93025));
      await tester.drag(find.byType(Slider), const Offset(20, 0));
      await tester.pumpAndSettle();
      expect(controller.penWidth, greaterThan(3.8));
      await tester.tap(find.text('Concluir'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('rotação do tablet expõe cores e espessura sem perder ferramenta',
      (WidgetTester tester) async {
    final InkController controller = InkController();
    addTearDown(controller.dispose);
    await withPlatform(tester, TargetPlatform.android, () async {
      await openToolbar(tester, controller, width: 700);
      await tester.tap(find.byTooltip('Borracha'));
      await tester.pump();
      await tester.binding.setSurfaceSize(const Size(1100, 700));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Cor da caneta'), findsNWidgets(5));
      expect(find.byTooltip('Tamanho da borracha'), findsOneWidget);
      expect(controller.tool, EditorTool.eraser);
      expect(find.byTooltip('Imagens').hitTestable(), findsOneWidget);
      expect(find.byTooltip('Mais ferramentas').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('menu de imagens do tablet mantém importação e câmera',
      (WidgetTester tester) async {
    final InkController controller = InkController();
    addTearDown(controller.dispose);
    await withPlatform(tester, TargetPlatform.android, () async {
      int inserted = 0;
      int photos = 0;
      await openToolbar(tester, controller,
          width: 700,
          onInsertImage: () => inserted++,
          onTakePhoto: () => photos++);
      for (final String action in <String>[
        'Inserir imagem',
        'Tirar foto',
        'Selecionar e mover imagens'
      ]) {
        await tester.tap(find.byTooltip('Imagens'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(action));
        await tester.pumpAndSettle();
      }
      expect(inserted, 1);
      expect(photos, 1);
      expect(controller.tool, EditorTool.image);
    });
  });

  for (final TargetPlatform platform in <TargetPlatform>[
    TargetPlatform.android,
    TargetPlatform.windows
  ]) {
    testWidgets(
        'barra estreita $platform preserva exclusão de imagem e desfazer',
        (WidgetTester tester) async {
      final InkController controller = InkController();
      addTearDown(controller.dispose);
      controller.addImageBlock(
          assetId: 'image',
          sourceName: 'image.png',
          width: 100,
          height: 100,
          position: const Offset(10, 10));
      await withPlatform(tester, platform, () async {
        await openToolbar(tester, controller, width: 320);
        expect(find.byTooltip('Excluir imagem (Delete)').hitTestable(),
            findsOneWidget);
        expect(
            find.byTooltip('Mais ferramentas').hitTestable(), findsOneWidget);
        await tester.tap(find.byTooltip('Excluir imagem (Delete)'));
        await tester.pumpAndSettle();
        expect(controller.imageBlocks, isEmpty);
        await tester.tap(find.byTooltip('Desfazer'));
        await tester.pumpAndSettle();
        expect(controller.imageBlocks, hasLength(1));
        expect(tester.takeException(), isNull);
      });
    });
  }

  testWidgets('ações de papel e limpeza permanecem disponíveis no Windows',
      (WidgetTester tester) async {
    final InkController controller = InkController();
    addTearDown(controller.dispose);
    controller.addImageBlock(
        assetId: 'image',
        sourceName: 'image.png',
        width: 100,
        height: 100,
        position: const Offset(10, 10));
    await withPlatform(tester, TargetPlatform.windows, () async {
      int cleared = 0;
      await openToolbar(tester, controller, onClear: () => cleared++);
      await tester.tap(find.byTooltip('Mais ferramentas'));
      await tester.pumpAndSettle();
      expect(find.text('Modelo e cor do papel'), findsOneWidget);
      await tester.tap(find.text('Limpar página'));
      await tester.pumpAndSettle();
      expect(cleared, 1);
      expect(controller.imageBlocks, hasLength(1),
          reason: 'A confirmação pertence ao editor.');
    });
  });

  testWidgets('zoom do Windows aumenta, diminui e redefine',
      (WidgetTester tester) async {
    await withPlatform(tester, TargetPlatform.windows, () async {
      double zoom = 1;
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
        body: StatefulBuilder(
            builder: (BuildContext context, StateSetter setState) =>
                EditorZoomControls(
                    zoom: zoom,
                    onChanged: (double value) => setState(() => zoom = value))),
      )));
      await tester.tap(find.byTooltip('Aumentar zoom'));
      await tester.pumpAndSettle();
      expect(zoom, greaterThan(1));
      await tester.tap(find.byTooltip('Diminuir zoom'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Diminuir zoom'));
      await tester.pumpAndSettle();
      expect(zoom, lessThan(1));
      await tester.tap(find.byTooltip('Redefinir zoom (100%)'));
      await tester.pumpAndSettle();
      expect(zoom, 1);
    });
  });

  testWidgets(
      'zoom do tablet ocupa um botão e oferece valores menores que 100%',
      (WidgetTester tester) async {
    await withPlatform(tester, TargetPlatform.android, () async {
      double zoom = 1;
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
        body: StatefulBuilder(
            builder: (BuildContext context, StateSetter setState) =>
                EditorZoomControls(
                    zoom: zoom,
                    onChanged: (double value) => setState(() => zoom = value))),
      )));
      expect(find.byTooltip('Diminuir zoom'), findsNothing);
      await tester.tap(find.byTooltip('Zoom da página'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('25%'));
      await tester.pumpAndSettle();
      expect(zoom, 0.25);
      expect(find.text('25%'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
