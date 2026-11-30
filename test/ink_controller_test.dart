import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inksync/src/editor/editor_toolbar.dart';
import 'package:inksync/src/editor/ink_controller.dart';
import 'package:inksync/src/model/ink_document.dart';

void main() {
  testWidgets('borracha remove somente o trecho tocado e permite desfazer',
      (WidgetTester tester) async {
    final InkController controller = InkController();
    final InkStroke original = InkStroke(
      id: 'original',
      colorValue: 0xFF202124,
      width: 2,
      points: List<InkPoint>.generate(
        9,
        (int index) => InkPoint(
          dx: index * 5,
          dy: 20,
          pressure: 0.5,
          tilt: 0,
          timeMicros: index,
        ),
      ),
    );
    controller
      ..load(<InkStroke>[original])
      ..selectTool(EditorTool.eraser)
      ..setEraserRadius(6)
      ..begin(const PointerDownEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(20, 20),
      ))
      ..end(const PointerUpEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(20, 20),
      ));

    expect(controller.strokes, hasLength(2));
    expect(
      controller.strokes
          .expand((InkStroke stroke) => stroke.points)
          .every((InkPoint point) => (point.dx - 20).abs() > 7),
      isTrue,
    );
    expect(
      controller.strokes.map((InkStroke stroke) => stroke.id),
      isNot(contains('original')),
    );
    expect(controller.canUndo, isTrue);

    controller.undo();
    expect(controller.strokes, <InkStroke>[original]);

    controller.redo();
    expect(controller.strokes, hasLength(2));
  });

  testWidgets('caneta invertida usa a borracha mesmo com caneta selecionada',
      (WidgetTester tester) async {
    final InkController controller = InkController();
    controller.load(<InkStroke>[
      InkStroke(
        id: 'dot',
        colorValue: 0xFF202124,
        width: 3,
        points: const <InkPoint>[
          InkPoint(
            dx: 10,
            dy: 10,
            pressure: 0.5,
            tilt: 0,
            timeMicros: 1,
          ),
          InkPoint(
            dx: 10.01,
            dy: 10.01,
            pressure: 0.5,
            tilt: 0,
            timeMicros: 2,
          ),
        ],
      ),
    ]);

    controller
      ..begin(const PointerDownEvent(
        kind: PointerDeviceKind.invertedStylus,
        position: Offset(10, 10),
      ))
      ..end(const PointerUpEvent(
        kind: PointerDeviceKind.invertedStylus,
        position: Offset(10, 10),
      ));

    expect(controller.strokes, isEmpty);
    controller.undo();
    expect(controller.strokes.single.id, 'dot');
  });

  testWidgets('eco idêntico da sincronização preserva desfazer e refazer',
      (WidgetTester tester) async {
    final InkController controller = InkController();
    final InkStroke original = InkStroke(
      id: 'original',
      colorValue: 0xFF202124,
      width: 3,
      points: const <InkPoint>[
        InkPoint(
          dx: 10,
          dy: 10,
          pressure: 0.5,
          tilt: 0,
          timeMicros: 1,
        ),
        InkPoint(
          dx: 20,
          dy: 20,
          pressure: 0.5,
          tilt: 0,
          timeMicros: 2,
        ),
      ],
    );
    controller
      ..load(<InkStroke>[original])
      ..clear();

    expect(controller.strokes, isEmpty);
    expect(controller.canUndo, isTrue);

    controller.load(const <InkStroke>[]);
    expect(controller.canUndo, isTrue);

    controller.undo();
    expect(controller.strokes.single.id, 'original');
    expect(controller.canRedo, isTrue);

    controller.load(<InkStroke>[original]);
    expect(controller.canRedo, isTrue);

    controller.redo();
    expect(controller.strokes, isEmpty);
  });

  testWidgets('alteração remota diferente reinicia o histórico local',
      (WidgetTester tester) async {
    final InkController controller = InkController();
    final InkStroke local = _simpleStroke('local', 10);
    final InkStroke remote = _simpleStroke('remote', 30);
    controller
      ..load(<InkStroke>[local])
      ..clear();

    expect(controller.canUndo, isTrue);
    controller.load(<InkStroke>[remote]);

    expect(controller.strokes.single.id, 'remote');
    expect(controller.canUndo, isFalse);
    expect(controller.canRedo, isFalse);
  });

  testWidgets('laço seleciona e move somente os traços cercados',
      (WidgetTester tester) async {
    final InkController controller = InkController();
    final InkStroke inside = _simpleStroke('inside', 20);
    final InkStroke outside = _simpleStroke('outside', 100);
    controller
      ..load(<InkStroke>[inside, outside])
      ..selectTool(EditorTool.lasso)
      ..begin(const PointerDownEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(10, 10),
      ))
      ..update(const PointerMoveEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(50, 10),
      ))
      ..update(const PointerMoveEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(50, 50),
      ))
      ..update(const PointerMoveEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(10, 50),
      ))
      ..end(const PointerUpEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(10, 10),
      ));

    expect(controller.selectedStrokeIds, <String>{'inside'});
    expect(controller.contentRevision, 0);

    controller
      ..begin(const PointerDownEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(22, 22),
      ))
      ..update(const PointerMoveEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(42, 32),
      ))
      ..end(const PointerUpEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(42, 32),
      ));

    expect(controller.strokes[0].points.first.dx, 40);
    expect(controller.strokes[0].points.first.dy, 30);
    expect(controller.strokes[1].points.first.dx, 100);
    expect(controller.contentRevision, 1);

    controller.undo();
    expect(controller.strokes[0].points.first.dx, 20);
    controller.redo();
    expect(controller.strokes[0].points.first.dx, 40);
  });

  testWidgets('laço com mouse seleciona e move traços, textos e imagens juntos',
      (WidgetTester tester) async {
    final InkController controller = InkController();
    controller
      ..load(
        <InkStroke>[_simpleStroke('stroke', 20)],
        textBlocks: const <InkTextBlock>[
          InkTextBlock(
            id: 'text',
            text: 'Texto',
            dx: 60,
            dy: 50,
            width: 140,
            bold: true,
          ),
        ],
        imageBlocks: const <InkImageBlock>[
          InkImageBlock(
            id: 'image',
            assetId: 'asset-12345678',
            sourceName: 'foto.png',
            dx: 230,
            dy: 60,
            width: 100,
            height: 80,
          ),
        ],
        canvasSize: const Size(600, 600),
      )
      ..selectTool(EditorTool.lasso)
      ..begin(const PointerDownEvent(
        kind: PointerDeviceKind.mouse,
        position: Offset(5, 5),
      ))
      ..update(const PointerMoveEvent(
        kind: PointerDeviceKind.mouse,
        position: Offset(380, 5),
      ))
      ..update(const PointerMoveEvent(
        kind: PointerDeviceKind.mouse,
        position: Offset(380, 180),
      ))
      ..update(const PointerMoveEvent(
        kind: PointerDeviceKind.mouse,
        position: Offset(5, 180),
      ))
      ..end(const PointerUpEvent(
        kind: PointerDeviceKind.mouse,
        position: Offset(5, 5),
      ));

    expect(controller.selectedStrokeIds, <String>{'stroke'});
    expect(controller.selectedTextBlockIds, <String>{'text'});
    expect(controller.selectedImageBlockIds, <String>{'image'});

    controller
      ..begin(const PointerDownEvent(
        kind: PointerDeviceKind.mouse,
        position: Offset(100, 90),
      ))
      ..update(const PointerMoveEvent(
        kind: PointerDeviceKind.mouse,
        position: Offset(125, 120),
      ))
      ..end(const PointerUpEvent(
        kind: PointerDeviceKind.mouse,
        position: Offset(125, 120),
      ));

    expect(controller.strokes.single.points.first.offset, const Offset(45, 50));
    expect(controller.textBlocks.single.dx, 85);
    expect(controller.textBlocks.single.dy, 80);
    expect(controller.imageBlocks.single.dx, 255);
    expect(controller.imageBlocks.single.dy, 90);
    expect(controller.contentRevision, 1);

    controller.undo();
    expect(controller.strokes.single.points.first.offset, const Offset(20, 20));
    expect(controller.textBlocks.single.dx, 60);
    expect(controller.imageBlocks.single.dx, 230);
  });

  testWidgets('seleção unificada pode ser copiada para outra página',
      (WidgetTester tester) async {
    final InkController source = InkController();
    source
      ..load(
        <InkStroke>[_simpleStroke('stroke-copy', 20)],
        textBlocks: const <InkTextBlock>[
          InkTextBlock(
            id: 'text-copy',
            text: 'Copiado',
            dx: 60,
            dy: 50,
            width: 160,
            italic: true,
            backgroundColorValue: 0xFFFFF8E7,
          ),
        ],
        imageBlocks: const <InkImageBlock>[
          InkImageBlock(
            id: 'image-copy',
            assetId: 'asset-copy-1234',
            sourceName: 'copiada.png',
            dx: 240,
            dy: 60,
            width: 90,
            height: 70,
            rotation: 0.25,
          ),
        ],
        canvasSize: const Size(600, 600),
      )
      ..selectTool(EditorTool.lasso)
      ..begin(const PointerDownEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(5, 5),
      ))
      ..update(const PointerMoveEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(380, 5),
      ))
      ..update(const PointerMoveEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(380, 180),
      ))
      ..update(const PointerMoveEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(5, 180),
      ))
      ..end(const PointerUpEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(5, 5),
      ))
      ..copySelection();

    final InkController target = InkController();
    target
      ..load(const <InkStroke>[], canvasSize: const Size(600, 600))
      ..selectTool(EditorTool.lasso)
      ..pasteSelection();

    expect(target.strokes, hasLength(1));
    expect(target.textBlocks, hasLength(1));
    expect(target.imageBlocks, hasLength(1));
    expect(target.selectedStrokeIds, hasLength(1));
    expect(target.selectedTextBlockIds, hasLength(1));
    expect(target.selectedImageBlockIds, hasLength(1));
    expect(target.strokes.single.id, isNot('stroke-copy'));
    expect(target.strokes.single.points.first.offset, const Offset(44, 44));
    expect(target.textBlocks.single.text, 'Copiado');
    expect(target.textBlocks.single.italic, isTrue);
    expect(target.textBlocks.single.backgroundColorValue, 0xFFFFF8E7);
    expect(target.imageBlocks.single.assetId, 'asset-copy-1234');
    expect(target.imageBlocks.single.rotation, 0.25);

    target.undo();
    expect(target.strokes, isEmpty);
    expect(target.textBlocks, isEmpty);
    expect(target.imageBlocks, isEmpty);
    target.redo();
    expect(target.strokes, hasLength(1));
    expect(target.textBlocks, hasLength(1));
    expect(target.imageBlocks, hasLength(1));
  });

  testWidgets('seleção pode ser duplicada, excluída e desfeita',
      (WidgetTester tester) async {
    final InkController controller = InkController();
    controller
      ..load(<InkStroke>[
        _simpleStroke('inside', 20),
        _simpleStroke('outside', 100),
      ])
      ..selectTool(EditorTool.lasso)
      ..begin(const PointerDownEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(10, 10),
      ))
      ..update(const PointerMoveEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(50, 10),
      ))
      ..update(const PointerMoveEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(50, 50),
      ))
      ..update(const PointerMoveEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(10, 50),
      ))
      ..end(const PointerUpEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(10, 10),
      ))
      ..duplicateSelection();

    expect(controller.strokes, hasLength(3));
    expect(controller.selectedStrokeIds, hasLength(1));
    final String duplicateId = controller.selectedStrokeIds.single;
    expect(duplicateId, isNot('inside'));
    expect(
      controller.strokes
          .firstWhere((InkStroke stroke) => stroke.id == duplicateId)
          .points
          .first
          .dx,
      44,
    );

    controller.deleteSelection();
    expect(controller.strokes, hasLength(2));
    expect(
      controller.strokes.map((InkStroke stroke) => stroke.id),
      isNot(contains(duplicateId)),
    );

    controller.undo();
    expect(controller.strokes, hasLength(3));
    controller.undo();
    expect(controller.strokes, hasLength(2));
  });

  testWidgets('seleção pode mudar cor, tamanho e rotação com desfazer',
      (WidgetTester tester) async {
    final InkController controller = InkController();
    controller
      ..load(<InkStroke>[
        _simpleStroke('inside', 20),
        _simpleStroke('outside', 100),
      ])
      ..selectTool(EditorTool.lasso)
      ..begin(const PointerDownEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(10, 10),
      ))
      ..update(const PointerMoveEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(50, 10),
      ))
      ..update(const PointerMoveEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(50, 50),
      ))
      ..update(const PointerMoveEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(10, 50),
      ))
      ..end(const PointerUpEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(10, 10),
      ));

    InkStroke selectedStroke() => controller.strokes
        .firstWhere((InkStroke stroke) => stroke.id == 'inside');
    double selectedLength() => (selectedStroke().points.last.offset -
            selectedStroke().points.first.offset)
        .distance;
    final double originalLength = selectedLength();
    controller.recolorSelection(const Color(0xFFD93025));
    expect(
      controller.strokes
          .firstWhere((InkStroke stroke) => stroke.id == 'inside')
          .colorValue,
      0xFFD93025,
    );
    expect(
      controller.strokes
          .firstWhere((InkStroke stroke) => stroke.id == 'outside')
          .colorValue,
      0xFF202124,
    );

    controller.scaleSelection(2);
    expect(selectedLength(), closeTo(originalLength * 2, 0.01));
    controller.rotateSelection(90);
    final Offset rotatedDelta = selectedStroke().points.last.offset -
        selectedStroke().points.first.offset;
    expect(rotatedDelta.dx, closeTo(-10, 0.01));
    expect(rotatedDelta.dy, closeTo(10, 0.01));

    controller.undo();
    final Offset scaledDelta = selectedStroke().points.last.offset -
        selectedStroke().points.first.offset;
    expect(scaledDelta.dx, closeTo(10, 0.01));
    expect(scaledDelta.dy, closeTo(10, 0.01));
    controller.undo();
    expect(selectedLength(), closeTo(originalLength, 0.01));
    controller.undo();
    expect(
      controller.strokes
          .firstWhere((InkStroke stroke) => stroke.id == 'inside')
          .colorValue,
      0xFF202124,
    );
  });

  testWidgets('trocar ferramenta e selecionar não altera o documento',
      (WidgetTester tester) async {
    final InkController controller = InkController();
    controller
      ..load(<InkStroke>[_simpleStroke('stroke', 20)])
      ..selectTool(EditorTool.lasso)
      ..setPenWidth(5)
      ..setEraserRadius(24)
      ..clearSelection();

    expect(controller.contentRevision, 0);
    expect(controller.canUndo, isFalse);
  });

  testWidgets('papel pode ser alterado, desfeito e refeito',
      (WidgetTester tester) async {
    final InkController controller = InkController();
    controller.load(const <InkStroke>[]);

    controller
      ..setPaperStyle(PaperStyle.dotted)
      ..setPaperColor(const Color(0xFFFFF8E7));

    expect(controller.paperStyle, PaperStyle.dotted);
    expect(controller.paperColorValue, 0xFFFFF8E7);
    expect(controller.contentRevision, 2);

    controller.undo();
    expect(controller.paperStyle, PaperStyle.dotted);
    expect(controller.paperColorValue, defaultPaperColorValue);

    controller.undo();
    expect(controller.paperStyle, PaperStyle.ruled);
    controller.redo();
    expect(controller.paperStyle, PaperStyle.dotted);
  });

  testWidgets('eco idêntico do papel preserva o histórico',
      (WidgetTester tester) async {
    final InkController controller = InkController();
    controller
      ..load(
        const <InkStroke>[],
        paperStyle: PaperStyle.grid,
        paperColorValue: 0xFFEEF7FF,
      )
      ..setPaperStyle(PaperStyle.blank);

    controller.load(
      const <InkStroke>[],
      paperStyle: PaperStyle.blank,
      paperColorValue: 0xFFEEF7FF,
    );

    expect(controller.canUndo, isTrue);
    controller.undo();
    expect(controller.paperStyle, PaperStyle.grid);
  });

  testWidgets('mouse não cria traços, mas a caneta continua escrevendo',
      (WidgetTester tester) async {
    final InkController controller = InkController();
    controller
      ..load(const <InkStroke>[])
      ..begin(const PointerDownEvent(
        kind: PointerDeviceKind.mouse,
        position: Offset(10, 10),
      ))
      ..update(const PointerMoveEvent(
        kind: PointerDeviceKind.mouse,
        position: Offset(30, 30),
      ))
      ..end(const PointerUpEvent(
        kind: PointerDeviceKind.mouse,
        position: Offset(30, 30),
      ));

    expect(controller.strokes, isEmpty);

    controller
      ..begin(const PointerDownEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(10, 10),
      ))
      ..update(const PointerMoveEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(30, 30),
      ))
      ..end(const PointerUpEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(30, 30),
      ));

    expect(controller.strokes, hasLength(1));
  });

  testWidgets('seletor escolhe lápis e oculta as formas automáticas',
      (WidgetTester tester) async {
    final InkController controller = InkController();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListenableBuilder(
            listenable: controller,
            builder: (BuildContext context, Widget? child) => EditorToolbar(
              controller: controller,
              onClear: () {},
            ),
          ),
        ),
      ),
    );

    expect(find.byTooltip('Formas automáticas'), findsNothing);
    await tester.tap(find.byTooltip('Caneta: Esferográfica'));
    await tester.pumpAndSettle();
    expect(find.text('Caneta-tinteiro'), findsOneWidget);
    expect(find.text('Lápis'), findsOneWidget);
    expect(find.text('Marcador'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const ValueKey('pen-style-pencil')));
    await tester.tap(find.byKey(const ValueKey('pen-style-pencil')));
    await tester.pumpAndSettle();
    final selectedWidth = tester
        .widget<Slider>(find.byKey(const ValueKey('advanced-pen-width')))
        .value;
    await tester.tap(find.byKey(const ValueKey('apply-pen')));
    await tester.pumpAndSettle();
    expect(controller.penStyle, InkStrokeStyle.pencil);
    expect(controller.tool, EditorTool.pen);
    expect(controller.penWidth, selectedWidth);
  });

  testWidgets('cada novo traço preserva o tipo de caneta selecionado',
      (WidgetTester tester) async {
    final InkController controller = InkController();
    controller
      ..load(const <InkStroke>[])
      ..setPenStyle(InkStrokeStyle.marker)
      ..begin(const PointerDownEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(20, 20),
      ))
      ..update(const PointerMoveEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(80, 60),
      ))
      ..end(const PointerUpEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(80, 60),
      ));

    expect(controller.strokes.single.style, InkStrokeStyle.marker);
    expect(controller.strokes.single.width, 11);
  });

  testWidgets('botão lateral da S Pen apaga somente durante o gesto',
      (WidgetTester tester) async {
    final InkController controller = InkController();
    controller
      ..load(<InkStroke>[_simpleStroke('original', 20)])
      ..selectTool(EditorTool.pen)
      ..setEraserRadius(8)
      ..begin(const PointerDownEvent(
        kind: PointerDeviceKind.stylus,
        buttons: kStylusContact | kPrimaryStylusButton,
        position: Offset(22, 22),
      ))
      ..update(const PointerMoveEvent(
        kind: PointerDeviceKind.stylus,
        buttons: kStylusContact | kPrimaryStylusButton,
        position: Offset(24, 24),
      ))
      ..end(const PointerUpEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(24, 24),
      ));

    expect(controller.strokes, isEmpty);
    expect(controller.tool, EditorTool.pen);

    controller
      ..begin(const PointerDownEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(40, 40),
      ))
      ..update(const PointerMoveEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(70, 70),
      ))
      ..end(const PointerUpEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(70, 70),
      ));

    expect(controller.strokes, hasLength(1));
    expect(controller.strokes.single.style, InkStrokeStyle.ballpoint);
  });

  testWidgets('suavização forte reduz tremores e preserva as extremidades',
      (WidgetTester tester) async {
    final InkController raw = InkController()
      ..load(const <InkStroke>[])
      ..setStrokeStabilization(StrokeStabilization.off);
    final InkController smooth = InkController()
      ..load(const <InkStroke>[])
      ..setStrokeStabilization(StrokeStabilization.strong);
    const List<Offset> input = <Offset>[
      Offset(10, 50),
      Offset(20, 58),
      Offset(30, 43),
      Offset(40, 59),
      Offset(50, 42),
      Offset(60, 56),
      Offset(70, 50),
    ];

    for (final InkController controller in <InkController>[raw, smooth]) {
      controller.begin(const PointerDownEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(10, 50),
      ));
      for (final Offset point in input.skip(1)) {
        controller.update(PointerMoveEvent(
          kind: PointerDeviceKind.stylus,
          position: point,
        ));
      }
      controller.end(const PointerUpEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(70, 50),
      ));
    }

    final List<InkPoint> rawPoints = raw.strokes.single.points;
    final List<InkPoint> smoothPoints = smooth.strokes.single.points;
    expect(smoothPoints.first.offset, rawPoints.first.offset);
    expect(smoothPoints.last.offset, rawPoints.last.offset);
    expect(_verticalRoughness(smoothPoints),
        lessThan(_verticalRoughness(rawPoints)));
  });

  testWidgets('nível de suavização pode ser escolhido pela barra',
      (WidgetTester tester) async {
    final InkController controller = InkController();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListenableBuilder(
            listenable: controller,
            builder: (BuildContext context, Widget? child) => EditorToolbar(
              controller: controller,
              onClear: () {},
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byTooltip('Mais ferramentas'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Suavização: Média'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Forte'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Forte'));
    await tester.pumpAndSettle();

    expect(controller.stabilization, StrokeStabilization.strong);
    await tester.tap(find.byTooltip('Mais ferramentas'));
    await tester.pumpAndSettle();
    expect(find.text('Suavização: Forte'), findsOneWidget);
  });

  testWidgets('converte linha ao levantar a caneta sem exigir pausa',
      (WidgetTester tester) async {
    final InkController controller = InkController();
    controller
      ..load(const <InkStroke>[])
      ..selectTool(EditorTool.shape)
      ..begin(const PointerDownEvent(
        timeStamp: Duration.zero,
        kind: PointerDeviceKind.stylus,
        position: Offset(10, 10),
      ))
      ..update(const PointerMoveEvent(
        timeStamp: Duration(milliseconds: 100),
        kind: PointerDeviceKind.stylus,
        position: Offset(50, 14),
      ))
      ..update(const PointerMoveEvent(
        timeStamp: Duration(milliseconds: 200),
        kind: PointerDeviceKind.stylus,
        position: Offset(100, 10),
      ))
      ..end(const PointerUpEvent(
        timeStamp: Duration(milliseconds: 250),
        kind: PointerDeviceKind.stylus,
        position: Offset(100, 10),
      ));

    expect(controller.strokes.single.points, hasLength(2));
    expect(
      controller.strokes.single.points.map((InkPoint point) => point.offset),
      <Offset>[const Offset(10, 10), const Offset(100, 10)],
    );
    controller.undo();
    expect(controller.strokes, isEmpty);
  });

  testWidgets('mostra a forma reconhecida antes de levantar a caneta',
      (WidgetTester tester) async {
    final InkController controller = InkController();
    controller
      ..load(const <InkStroke>[])
      ..selectTool(EditorTool.shape)
      ..begin(const PointerDownEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(10, 10),
      ))
      ..update(const PointerMoveEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(55, 16),
      ))
      ..update(const PointerMoveEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(110, 10),
      ));

    expect(controller.draftPoints, hasLength(3));
    await tester.pump(const Duration(milliseconds: 400));
    expect(controller.draftPoints, hasLength(2));

    controller.end(const PointerUpEvent(
      kind: PointerDeviceKind.stylus,
      position: Offset(110, 10),
    ));
    expect(controller.strokes.single.points, hasLength(2));
  });

  testWidgets('não converte a forma quando o recurso está desativado',
      (WidgetTester tester) async {
    final InkController controller = InkController();
    controller
      ..load(const <InkStroke>[])
      ..selectTool(EditorTool.shape)
      ..setShapeRecognitionEnabled(false)
      ..begin(const PointerDownEvent(
        timeStamp: Duration.zero,
        kind: PointerDeviceKind.stylus,
        position: Offset(10, 10),
      ))
      ..update(const PointerMoveEvent(
        timeStamp: Duration(milliseconds: 100),
        kind: PointerDeviceKind.stylus,
        position: Offset(50, 14),
      ))
      ..update(const PointerMoveEvent(
        timeStamp: Duration(milliseconds: 200),
        kind: PointerDeviceKind.stylus,
        position: Offset(100, 10),
      ))
      ..end(const PointerUpEvent(
        timeStamp: Duration(milliseconds: 800),
        kind: PointerDeviceKind.stylus,
        position: Offset(100, 10),
      ));

    expect(controller.strokes.single.points, hasLength(3));
  });

  testWidgets('converte retângulo fechado ao segurar no final',
      (WidgetTester tester) async {
    final InkController controller = InkController();
    controller
      ..load(const <InkStroke>[])
      ..selectTool(EditorTool.shape)
      ..begin(const PointerDownEvent(
        timeStamp: Duration.zero,
        kind: PointerDeviceKind.stylus,
        position: Offset(20, 20),
      ))
      ..update(const PointerMoveEvent(
        timeStamp: Duration(milliseconds: 100),
        kind: PointerDeviceKind.stylus,
        position: Offset(100, 24),
      ))
      ..update(const PointerMoveEvent(
        timeStamp: Duration(milliseconds: 200),
        kind: PointerDeviceKind.stylus,
        position: Offset(104, 80),
      ))
      ..update(const PointerMoveEvent(
        timeStamp: Duration(milliseconds: 300),
        kind: PointerDeviceKind.stylus,
        position: Offset(18, 82),
      ))
      ..update(const PointerMoveEvent(
        timeStamp: Duration(milliseconds: 400),
        kind: PointerDeviceKind.stylus,
        position: Offset(20, 20),
      ))
      ..end(const PointerUpEvent(
        timeStamp: Duration(milliseconds: 1000),
        kind: PointerDeviceKind.stylus,
        position: Offset(20, 20),
      ));

    final List<InkPoint> points = controller.strokes.single.points;
    expect(points, hasLength(5));
    expect(points.first.offset, const Offset(18, 20));
    expect(points[2].offset, const Offset(104, 82));
    expect(points.last.offset.dx, closeTo(points.first.offset.dx, 0.001));
    expect(points.last.offset.dy, closeTo(points.first.offset.dy, 0.001));
  });

  testWidgets('converte círculo fechado ao segurar no final',
      (WidgetTester tester) async {
    final InkController controller = InkController();
    final List<Offset> circle = <Offset>[
      const Offset(150, 100),
      const Offset(135, 65),
      const Offset(100, 50),
      const Offset(65, 65),
      const Offset(50, 100),
      const Offset(65, 135),
      const Offset(100, 150),
      const Offset(135, 135),
      const Offset(150, 100),
    ];
    controller
      ..load(const <InkStroke>[])
      ..selectTool(EditorTool.shape);
    controller.begin(PointerDownEvent(
      timeStamp: Duration.zero,
      kind: PointerDeviceKind.stylus,
      position: circle.first,
    ));
    for (int index = 1; index < circle.length; index++) {
      controller.update(PointerMoveEvent(
        timeStamp: Duration(milliseconds: index * 60),
        kind: PointerDeviceKind.stylus,
        position: circle[index],
      ));
    }
    controller.end(PointerUpEvent(
      timeStamp: const Duration(milliseconds: 1100),
      kind: PointerDeviceKind.stylus,
      position: circle.last,
    ));

    final List<InkPoint> points = controller.strokes.single.points;
    expect(points, hasLength(65));
    expect(points.first.offset.dx, closeTo(150, 0.01));
    expect(points.first.offset.dy, closeTo(100, 0.01));
    expect(points.last.offset.dx, closeTo(points.first.offset.dx, 0.001));
    expect(points.last.offset.dy, closeTo(points.first.offset.dy, 0.001));
  });

  testWidgets('completa meia-lua ampla como círculo em vez de quadrado',
      (WidgetTester tester) async {
    final InkController controller = InkController();
    final List<Offset> arc = List<Offset>.generate(17, (int index) {
      final double angle = math.pi - (math.pi * index / 16);
      return Offset(
        100 + math.cos(angle) * 50,
        100 + math.sin(angle) * 50,
      );
    });
    controller
      ..load(const <InkStroke>[])
      ..selectTool(EditorTool.shape)
      ..begin(PointerDownEvent(
        kind: PointerDeviceKind.stylus,
        position: arc.first,
      ));
    for (final Offset point in arc.skip(1)) {
      controller.update(PointerMoveEvent(
        kind: PointerDeviceKind.stylus,
        position: point,
      ));
    }
    controller.end(PointerUpEvent(
      kind: PointerDeviceKind.stylus,
      position: arc.last,
    ));

    final List<InkPoint> points = controller.strokes.single.points;
    expect(points, hasLength(65));
    final Rect bounds = Rect.fromPoints(
      Offset(
        points.map((InkPoint point) => point.dx).reduce(math.min),
        points.map((InkPoint point) => point.dy).reduce(math.min),
      ),
      Offset(
        points.map((InkPoint point) => point.dx).reduce(math.max),
        points.map((InkPoint point) => point.dy).reduce(math.max),
      ),
    );
    expect(bounds.width, closeTo(100, 2));
    expect(bounds.height, closeTo(100, 2));
  });

  testWidgets('converte seta desenhada em um único gesto',
      (WidgetTester tester) async {
    final InkController controller = InkController();
    final List<Offset> arrow = <Offset>[
      const Offset(20, 100),
      const Offset(80, 100),
      const Offset(160, 100),
      const Offset(135, 80),
      const Offset(160, 100),
      const Offset(135, 120),
    ];
    controller
      ..load(const <InkStroke>[])
      ..selectTool(EditorTool.shape);
    controller.begin(PointerDownEvent(
      timeStamp: Duration.zero,
      kind: PointerDeviceKind.stylus,
      position: arrow.first,
    ));
    for (int index = 1; index < arrow.length; index++) {
      controller.update(PointerMoveEvent(
        timeStamp: Duration(milliseconds: index * 80),
        kind: PointerDeviceKind.stylus,
        position: arrow[index],
      ));
    }
    controller.end(const PointerUpEvent(
      timeStamp: Duration(milliseconds: 1000),
      kind: PointerDeviceKind.stylus,
      position: Offset(135, 120),
    ));

    final List<InkPoint> points = controller.strokes.single.points;
    expect(points, hasLength(5));
    expect(points.first.offset, const Offset(20, 100));
    expect(points[1].offset, const Offset(160, 100));
    expect(points[3].offset, const Offset(160, 100));
  });

  testWidgets('caneta para de escrever ao sair dos limites da folha',
      (WidgetTester tester) async {
    final InkController controller = InkController();
    controller
      ..load(const <InkStroke>[], canvasSize: const Size(100, 100))
      ..begin(const PointerDownEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(50, 50),
      ))
      ..update(const PointerMoveEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(90, 90),
      ))
      ..update(const PointerMoveEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(130, 130),
      ))
      ..update(const PointerMoveEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(70, 70),
      ))
      ..end(const PointerUpEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(70, 70),
      ));

    expect(controller.strokes, hasLength(1));
    expect(
      controller.strokes.single.points.map((InkPoint point) => point.offset),
      <Offset>[const Offset(50, 50), const Offset(90, 90)],
    );

    controller
      ..begin(const PointerDownEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(150, 50),
      ))
      ..end(const PointerUpEvent(
        kind: PointerDeviceKind.stylus,
        position: Offset(150, 50),
      ));
    expect(controller.strokes, hasLength(1));
  });

  testWidgets('texto digitado pode ser desfeito e refeito',
      (WidgetTester tester) async {
    final InkController controller = InkController();
    controller.load(const <InkStroke>[], plainText: 'Antes');

    controller.setPlainText('Depois');

    expect(controller.plainText, 'Depois');
    expect(controller.contentRevision, 1);
    controller.undo();
    expect(controller.plainText, 'Antes');
    controller.redo();
    expect(controller.plainText, 'Depois');
  });

  testWidgets('caixa de texto é criada e editada no ponto escolhido',
      (WidgetTester tester) async {
    final InkController controller = InkController();
    controller.load(const <InkStroke>[]);

    final InkTextBlock block = controller.addTextBlock(
      const Offset(420, 680),
      pageWidth: 1400,
    );
    controller.updateTextBlock(block.id, 'Texto nesta posição');

    expect(controller.textBlocks, hasLength(1));
    expect(controller.textBlocks.single.dx, 420);
    expect(controller.textBlocks.single.dy, 680);
    expect(controller.textBlocks.single.text, 'Texto nesta posição');

    controller.undo();
    expect(controller.textBlocks.single.text, isEmpty);
    controller.undo();
    expect(controller.textBlocks, isEmpty);
  });

  testWidgets('caixa de texto aceita uma largura reservada menor',
      (WidgetTester tester) async {
    final InkController controller = InkController();
    controller.load(const <InkStroke>[]);

    final InkTextBlock block = controller.addTextBlock(
      const Offset(420, 680),
      pageWidth: 1400,
      preferredWidth: 360,
    );

    expect(block.width, 360);
  });

  testWidgets('caixa de texto pode expandir até o fim útil da linha',
      (WidgetTester tester) async {
    final InkController controller = InkController();
    controller.load(const <InkStroke>[]);
    final InkTextBlock block = controller.addTextBlock(
      const Offset(100, 70),
      pageWidth: 1400,
      preferredWidth: 360,
    );

    final InkTextBlock expanded = controller.resizeTextBlock(block.id, 1276);

    expect(expanded.width, 1276);
    expect(controller.textBlocks.single.width, 1276);
    controller.undo();
    expect(controller.textBlocks.single.width, 360);
  });

  testWidgets('formatação da caixa de texto pode ser desfeita e refeita',
      (WidgetTester tester) async {
    final InkController controller = InkController();
    controller.load(const <InkStroke>[]);
    final InkTextBlock block = controller.addTextBlock(
      const Offset(100, 70),
      pageWidth: 1400,
    );

    controller.updateTextBlockFormatting(
      block.id,
      fontSize: 42,
      fontFamily: 'Arial',
      bold: true,
      italic: true,
      alignment: InkTextAlignment.center,
      backgroundColorValue: 0xFFFFF59D,
      hasBorder: true,
    );

    final InkTextBlock formatted = controller.textBlocks.single;
    expect(formatted.fontSize, 42);
    expect(formatted.fontFamily, 'Arial');
    expect(formatted.bold, isTrue);
    expect(formatted.italic, isTrue);
    expect(formatted.alignment, InkTextAlignment.center);
    expect(formatted.backgroundColorValue, 0xFFFFF59D);
    expect(formatted.hasBorder, isTrue);

    controller.undo();
    expect(controller.textBlocks.single.bold, isFalse);
    controller.redo();
    expect(controller.textBlocks.single.bold, isTrue);
  });

  testWidgets('caixa de texto pode ser arrastada com um único desfazer',
      (WidgetTester tester) async {
    final InkController controller = InkController();
    controller.load(
      const <InkStroke>[],
      canvasSize: const Size(1400, 1900),
    );
    final InkTextBlock block = controller.addTextBlock(
      const Offset(100, 70),
      pageWidth: 1400,
      preferredWidth: 400,
    );

    controller
      ..beginTextBlockTransform(block.id)
      ..moveTextBlock(block.id, const Offset(260, 320))
      ..moveTextBlock(block.id, const Offset(300, 360))
      ..endTextBlockTransform();

    expect(controller.textBlocks.single.dx, 300);
    expect(controller.textBlocks.single.dy, 360);
    controller.undo();
    expect(controller.textBlocks.single.dx, 100);
    expect(controller.textBlocks.single.dy, 70);
  });

  testWidgets('imagem pode ser movida, redimensionada e desfeita',
      (WidgetTester tester) async {
    final InkController controller = InkController();
    controller.load(
      const <InkStroke>[],
      canvasSize: const Size(1000, 1000),
    );
    final InkImageBlock created = controller.addImageBlock(
      assetId: 'image-asset-123456',
      sourceName: 'foto.png',
      width: 300,
      height: 200,
      position: const Offset(100, 120),
    );

    controller
      ..beginImageTransform(created.id)
      ..moveSelectedImage(const Offset(40, 30))
      ..resizeSelectedImage(const Offset(60, 40))
      ..endImageTransform();

    expect(controller.imageBlocks.single.dx, 140);
    expect(controller.imageBlocks.single.dy, 150);
    expect(controller.imageBlocks.single.width, greaterThan(300));
    expect(controller.contentRevision, 2);

    controller.undo();
    expect(controller.imageBlocks.single.dx, 100);
    expect(controller.imageBlocks.single.width, 300);
    controller.undo();
    expect(controller.imageBlocks, isEmpty);
    controller.redo();
    expect(controller.imageBlocks.single.id, created.id);
  });

  testWidgets('imagem pode ser girada, duplicada e excluída',
      (WidgetTester tester) async {
    final InkController controller = InkController();
    controller.load(const <InkStroke>[]);
    controller.addImageBlock(
      assetId: 'image-asset-123456',
      sourceName: 'foto.png',
      width: 300,
      height: 200,
      position: const Offset(100, 120),
    );

    controller
      ..rotateSelectedImage(15)
      ..duplicateSelectedImage();

    expect(controller.imageBlocks, hasLength(2));
    expect(controller.imageBlocks.last.assetId, 'image-asset-123456');
    expect(
        controller.imageBlocks.first.rotation, closeTo(math.pi / 12, 0.0001));
    controller.deleteSelectedImage();
    expect(controller.imageBlocks, hasLength(1));
    controller.undo();
    expect(controller.imageBlocks, hasLength(2));
  });

  testWidgets('recorte substitui o arquivo, ajusta a proporção e pode desfazer',
      (WidgetTester tester) async {
    final InkController controller = InkController();
    controller.load(
      const <InkStroke>[],
      canvasSize: const Size(1000, 1000),
    );
    controller.addImageBlock(
      assetId: 'image-original-123456',
      sourceName: 'foto.png',
      width: 300,
      height: 200,
      position: const Offset(100, 120),
    );

    controller.replaceSelectedImageAsset(
      assetId: 'image-crop-123456',
      sourceName: 'Recorte de foto.png',
      pixelWidth: 1000,
      pixelHeight: 50,
    );

    expect(controller.imageBlocks.single.assetId, 'image-crop-123456');
    expect(controller.imageBlocks.single.sourceName, 'Recorte de foto.png');
    expect(controller.imageBlocks.single.width, 300);
    expect(controller.imageBlocks.single.height, 15);
    controller.undo();
    expect(controller.imageBlocks.single.assetId, 'image-original-123456');
    expect(controller.imageBlocks.single.width, 300);
    expect(controller.imageBlocks.single.height, 200);
  });
}

InkStroke _simpleStroke(String id, double start) => InkStroke(
      id: id,
      colorValue: 0xFF202124,
      width: 3,
      points: <InkPoint>[
        InkPoint(
          dx: start,
          dy: start,
          pressure: 0.5,
          tilt: 0,
          timeMicros: 1,
        ),
        InkPoint(
          dx: start + 5,
          dy: start + 5,
          pressure: 0.5,
          tilt: 0,
          timeMicros: 2,
        ),
      ],
    );

double _verticalRoughness(List<InkPoint> points) {
  double roughness = 0;
  for (int index = 1; index < points.length - 1; index++) {
    roughness +=
        (points[index - 1].dy - 2 * points[index].dy + points[index + 1].dy)
            .abs();
  }
  return roughness;
}
