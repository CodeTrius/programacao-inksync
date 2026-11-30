import 'package:flutter/material.dart';
import '../model/favorite_pen.dart';
import '../model/ink_document.dart';
import '../storage/favorite_pen_store.dart';
import 'custom_color_dialog.dart';
import 'ink_canvas.dart';
import 'ink_controller.dart';
import 'input_options.dart';
import 'pen_sample.dart';
import 'editor_panel.dart';

String penStyleLabel(InkStrokeStyle style) => switch (style) {
      InkStrokeStyle.ballpoint => 'Esferográfica',
      InkStrokeStyle.fountain => 'Caneta-tinteiro',
      InkStrokeStyle.brush => 'Pincel',
      InkStrokeStyle.pencil => 'Lápis',
      InkStrokeStyle.marker => 'Marcador',
      InkStrokeStyle.highlighter => 'Marca-texto',
      InkStrokeStyle.laser => 'Laser',
    };

Future<void> showPenSettingsSheet(
    BuildContext context, InkController controller,
    {FavoritePenStore? favorites}) async {
  try {
    await controller.inputOptions?.load();
    await favorites?.load();
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content:
              Text('Não foi possível carregar as canetas. Tente novamente.')));
    }
    return;
  }
  if (!context.mounted) return;
  await showEditorPanel<void>(
      context, (_) => _PenSettings(controller, favorites));
}

class _PenSettings extends StatefulWidget {
  const _PenSettings(this.controller, this.favorites);
  final InkController controller;
  final FavoritePenStore? favorites;
  @override
  State<_PenSettings> createState() => _PenSettingsState();
}

class _PenSettingsState extends State<_PenSettings> {
  final preview = InkController()..allowMouseDrawing = true;
  final name = TextEditingController();
  late InkStrokeStyle style = widget.controller.tool == EditorTool.highlighter
      ? InkStrokeStyle.highlighter
      : (FavoritePen.styles.contains(widget.controller.penStyle)
          ? widget.controller.penStyle
          : InkStrokeStyle.ballpoint);
  late Color color = widget.controller.selectedColor.withAlpha(255);
  late double width = widget.controller.penWidth
      .clamp(FavoritePen.minWidth, FavoritePen.maxWidth);
  late PenResponse response = widget.controller.effectivePenResponse;
  int? favorite;
  bool busy = false;
  String? error;

  @override
  void dispose() {
    preview.dispose();
    name.dispose();
    super.dispose();
  }

  Future<void> apply() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final pen = FavoritePen(
          style: style,
          color: color,
          width: width,
          name: name.text.trim(),
          response: response);
      if (favorite != null) await widget.favorites!.replace(favorite!, pen);
      await widget.controller.inputOptions?.update(pen: response);
      if (!widget.controller.isDisposed) widget.controller.useFavoritePen(pen);
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) {
        setState(() {
          busy = false;
          error = 'Não foi possível salvar os ajustes. Tente novamente.';
        });
      }
    }
  }

  void change(VoidCallback update) {
    preview.cancel();
    preview.clear();
    setState(update);
  }

  @override
  Widget build(BuildContext context) {
    preview.penStyle = style;
    preview.tool = style == InkStrokeStyle.highlighter
        ? EditorTool.highlighter
        : EditorTool.pen;
    preview.selectedColor = color;
    preview.penWidth = width;
    preview.previewPenResponse = response;
    return PopScope(
        canPop: !busy,
        child: SafeArea(
            child: SizedBox(
                height: MediaQuery.sizeOf(context).height * .9,
                child: Column(children: [
                  Text('Ajustes da caneta',
                      style: Theme.of(context).textTheme.titleLarge),
                  Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 24, vertical: 8),
                      child: SizedBox(
                          height: 54,
                          child: PenSample(
                              style: style,
                              color: color,
                              width: width,
                              response: response))),
                  Expanded(
                      child: IgnorePointer(
                          ignoring: busy,
                          child: SingleChildScrollView(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 20),
                              child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const SizedBox(height: 8),
                                    Wrap(spacing: 8, runSpacing: 8, children: [
                                      for (final value in FavoritePen.styles)
                                        Semantics(
                                            selected: style == value,
                                            button: true,
                                            child: InkWell(
                                                key: ValueKey(
                                                    'pen-style-${value.name}'),
                                                borderRadius:
                                                    BorderRadius.circular(14),
                                                onTap: () =>
                                                    change(() => style = value),
                                                child: Container(
                                                    width: 125,
                                                    padding:
                                                        const EdgeInsets.all(8),
                                                    decoration: BoxDecoration(
                                                        borderRadius:
                                                            BorderRadius
                                                                .circular(14),
                                                        color: style == value
                                                            ? Theme.of(context)
                                                                .colorScheme
                                                                .secondaryContainer
                                                            : Theme.of(context)
                                                                .colorScheme
                                                                .surfaceContainerLow,
                                                        border: Border.all(
                                                            color: style == value
                                                                ? Theme.of(context)
                                                                    .colorScheme
                                                                    .primary
                                                                : Theme.of(context)
                                                                    .colorScheme
                                                                    .outlineVariant)),
                                                    child: Column(children: [
                                                      SizedBox(
                                                          height: 42,
                                                          child: PenSample(
                                                              style: value,
                                                              color: color,
                                                              width: width,
                                                              response:
                                                                  response)),
                                                      Text(penStyleLabel(value),
                                                          style:
                                                              Theme.of(context)
                                                                  .textTheme
                                                                  .labelMedium),
                                                    ]))))
                                    ]),
                                    const SizedBox(height: 12),
                                    Text(switch (style) {
                                      InkStrokeStyle.brush =>
                                        'Ponta flexível que engrossa conforme a pressão.',
                                      InkStrokeStyle.fountain =>
                                        'Ponta caligráfica com espessura sensível à pressão.',
                                      InkStrokeStyle.pencil =>
                                        'Textura de grafite com transparência e variação de pressão.',
                                      InkStrokeStyle.marker =>
                                        'Ponta chata e traço largo com tinta translúcida.',
                                      InkStrokeStyle.highlighter =>
                                        'Realce transparente sobre a folha.',
                                      _ =>
                                        'Traço uniforme para escrita cotidiana.',
                                    }),
                                    Wrap(children: [
                                      for (final value in [
                                        const Color(0xFF202124),
                                        Colors.blue,
                                        Colors.red,
                                        Colors.green,
                                        Colors.purple,
                                        Colors.orange
                                      ])
                                        IconButton(
                                            tooltip:
                                                'Usar cor #${value.toARGB32().toRadixString(16).substring(2)}',
                                            icon: Icon(
                                                value == color
                                                    ? Icons.check_circle
                                                    : Icons.circle,
                                                color: value),
                                            onPressed: () =>
                                                change(() => color = value)),
                                      IconButton(
                                          tooltip:
                                              'Cor personalizada da caneta',
                                          icon: const Icon(Icons.colorize),
                                          onPressed: () async {
                                            final value =
                                                await showCustomColorDialog(
                                                    context, color);
                                            if (mounted && value != null) {
                                              change(() => color = value);
                                            }
                                          })
                                    ]),
                                    const SizedBox(height: 10),
                                    const Text('Formato da ponta'),
                                    SegmentedButton<InkNib>(
                                        segments: const [
                                          ButtonSegment(
                                              value: InkNib.natural,
                                              label: Text('Original')),
                                          ButtonSegment(
                                              value: InkNib.round,
                                              label: Text('Redonda')),
                                          ButtonSegment(
                                              value: InkNib.square,
                                              label: Text('Quadrada')),
                                        ],
                                        selected: {
                                          response.brush.nib
                                        },
                                        onSelectionChanged: (v) => change(() =>
                                            response = response.copyWith(
                                                brush: response.brush
                                                    .copyWith(nib: v.single)))),
                                    if (style == InkStrokeStyle.fountain) ...[
                                      Text(
                                          'Ângulo da ponta · ${response.brush.angle.round()}°'),
                                      Slider(
                                          key: const ValueKey('nib-angle'),
                                          min: -90,
                                          max: 90,
                                          divisions: 36,
                                          value: response.brush.angle,
                                          onChanged: (v) => change(() =>
                                              response = response.copyWith(
                                                  brush: response.brush
                                                      .copyWith(angle: v)))),
                                      Text(
                                          'Largura caligráfica · ${response.brush.nibWidth.toStringAsFixed(1)}×'),
                                      Slider(
                                          key: const ValueKey('nib-width'),
                                          min: .3,
                                          max: 3,
                                          value: response.brush.nibWidth,
                                          onChanged: (v) => change(() =>
                                              response = response.copyWith(
                                                  brush: response.brush
                                                      .copyWith(nibWidth: v)))),
                                    ],
                                    if (style == InkStrokeStyle.pencil) ...[
                                      Text(
                                          'Granulação · ${(response.brush.grain * 100).round()}%'),
                                      Slider(
                                          key: const ValueKey('pencil-grain'),
                                          min: 0,
                                          max: 2,
                                          value: response.brush.grain,
                                          onChanged: (v) => change(() =>
                                              response = response.copyWith(
                                                  brush: response.brush
                                                      .copyWith(grain: v)))),
                                      Text(
                                          'Intensidade do grafite · ${(response.brush.graphite * 100).round()}%'),
                                      Slider(
                                          key:
                                              const ValueKey('pencil-graphite'),
                                          min: .3,
                                          max: 2,
                                          value: response.brush.graphite,
                                          onChanged: (v) => change(() =>
                                              response = response.copyWith(
                                                  brush: response.brush
                                                      .copyWith(graphite: v)))),
                                    ],
                                    Text(
                                        'Espessura · ${width.toStringAsFixed(1)}'),
                                    Slider(
                                        key: const ValueKey(
                                            'advanced-pen-width'),
                                        min: FavoritePen.minWidth,
                                        max: FavoritePen.maxWidth,
                                        value: width,
                                        onChanged: (v) =>
                                            change(() => width = v)),
                                    Text(
                                        'Opacidade · ${(response.opacity * 100).round()}%'),
                                    Slider(
                                        key: const ValueKey(
                                            'advanced-pen-opacity'),
                                        min: .1,
                                        max: 1,
                                        divisions: 18,
                                        value: response.opacity,
                                        onChanged: (v) => change(() =>
                                            response =
                                                response.copyWith(opacity: v))),
                                    Text(
                                        'Sensibilidade à pressão · ${response.sensitivity.toStringAsFixed(1)}×'),
                                    Slider(
                                        min: .4,
                                        max: 2.5,
                                        value: response.sensitivity,
                                        onChanged: (v) => change(() =>
                                            response = response.copyWith(
                                                sensitivity: v))),
                                    const Text(
                                        'Faixa de pressão · leve → forte'),
                                    RangeSlider(
                                        min: 0,
                                        max: 1,
                                        divisions: 20,
                                        values: RangeValues(
                                            response.minimum, response.maximum),
                                        labels: RangeLabels(
                                            '${(response.minimum * 100).round()}%',
                                            '${(response.maximum * 100).round()}%'),
                                        onChanged: (v) {
                                          if (v.end - v.start >= .049) {
                                            change(() => response =
                                                response.copyWith(
                                                    minimum: v.start,
                                                    maximum: v.end));
                                          }
                                        }),
                                    const Text(
                                        'A tinteiro varia mais com a pressão. A esferográfica mantém uma largura mais uniforme.'),
                                    DropdownButton<int>(
                                        value: response.smoothing,
                                        isExpanded: true,
                                        items: [
                                          for (int i = 0; i < 4; i++)
                                            DropdownMenuItem(
                                                value: i,
                                                child: Text('Suavização · ${[
                                                  'Desligada',
                                                  'Leve',
                                                  'Média',
                                                  'Forte'
                                                ][i]}'))
                                        ],
                                        onChanged: (v) {
                                          if (v != null) {
                                            change(() => response = response
                                                .copyWith(smoothing: v));
                                          }
                                        }),
                                    const SizedBox(height: 8),
                                    const Text(
                                        'Teste o traço aqui com a caneta ou o mouse'),
                                    const SizedBox(height: 8),
                                    SizedBox(
                                        height: 160,
                                        child: ListenableBuilder(
                                            listenable: preview,
                                            builder: (_, child) => Listener(
                                                key: const ValueKey(
                                                    'advanced-pen-pad'),
                                                onPointerDown: preview.begin,
                                                onPointerMove: preview.update,
                                                onPointerUp: preview.end,
                                                onPointerCancel:
                                                    preview.cancelPointer,
                                                child: ClipRect(
                                                    child: CustomPaint(
                                                        size: const Size(
                                                            double.infinity,
                                                            160),
                                                        painter: InkCanvasPainter(
                                                            strokes:
                                                                preview.strokes,
                                                            draftPoints: preview
                                                                .draftPoints,
                                                            draftColor: preview
                                                                .drawingColor,
                                                            draftWidth: style ==
                                                                    InkStrokeStyle
                                                                        .highlighter
                                                                ? width * 4.5
                                                                : width,
                                                            draftStyle: style,
                                                            draftBrush:
                                                                response.brush,
                                                            paperStyle:
                                                                PaperStyle.grid)))))),
                                    TextButton(
                                        onPressed: preview.clear,
                                        child: const Text('Limpar teste')),
                                    if (widget.favorites != null) ...[
                                      DropdownButton<int>(
                                          value: favorite ?? -1,
                                          isExpanded: true,
                                          items: [
                                            const DropdownMenuItem(
                                                value: -1,
                                                child: Text(
                                                    'Usar sem substituir favorita')),
                                            for (int i = 0;
                                                i <
                                                    widget
                                                        .favorites!.pens.length;
                                                i++)
                                              DropdownMenuItem(
                                                  value: i,
                                                  child: Text(
                                                      'Salvar na favorita ${i + 1}'))
                                          ],
                                          onChanged: (v) => setState(() =>
                                              favorite = v == -1 ? null : v)),
                                      if (favorite != null)
                                        TextField(
                                            controller: name,
                                            maxLength: 40,
                                            decoration: const InputDecoration(
                                                labelText: 'Nome da caneta',
                                                hintText:
                                                    'Exemplo Azul para títulos')),
                                    ],
                                    const SizedBox(height: 12),
                                    if (error != null)
                                      Text(error!,
                                          style: TextStyle(
                                              color: Theme.of(context)
                                                  .colorScheme
                                                  .error)),
                                  ])))),
                  Padding(
                      padding: const EdgeInsets.all(12),
                      child: Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            TextButton(
                                onPressed:
                                    busy ? null : () => Navigator.pop(context),
                                child: const Text('Cancelar')),
                            const SizedBox(width: 12),
                            FilledButton(
                                key: const ValueKey('apply-pen'),
                                onPressed: busy ? null : apply,
                                child:
                                    Text(busy ? 'Salvando…' : 'Usar caneta')),
                          ])),
                ]))));
  }
}
