import 'package:flutter/material.dart';
import '../model/ink_document.dart';
import 'custom_color_dialog.dart';
import 'ink_canvas.dart';
import 'ink_controller.dart';
import 'editor_panel.dart';

Future<void> showPaperPickerSheet(
        BuildContext context, InkController controller) =>
    showEditorPanel<void>(context, (_) => _PaperPicker(controller: controller));

class _PaperPicker extends StatefulWidget {
  const _PaperPicker({required this.controller});
  final InkController controller;
  @override
  State<_PaperPicker> createState() => _PaperPickerState();
}

class _PaperPickerState extends State<_PaperPicker> {
  late PaperStyle style = widget.controller.paperStyle;
  late Color color = widget.controller.paperColor;
  late PaperAppearance paper = widget.controller.paper;

  Widget _modelCard(String label, PaperAppearance appearance,
          PaperStyle pattern, bool selected, VoidCallback onTap) =>
      Semantics(
          button: true,
          selected: selected,
          child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(12),
              child: Container(
                  width: 100,
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                          width: selected ? 2 : 1,
                          color: selected
                              ? Theme.of(context).colorScheme.primary
                              : Theme.of(context).colorScheme.outlineVariant)),
                  child: Column(children: [
                    SizedBox(
                        height: 90,
                        child: FittedBox(
                            child: SizedBox(
                                width: 420,
                                height: 600,
                                child: CustomPaint(
                                    painter: InkCanvasPainter(
                                        strokes: const [],
                                        draftPoints: const [],
                                        draftColor: Colors.black,
                                        draftWidth: 2,
                                        paper: appearance,
                                        paperStyle: pattern,
                                        paperColor: color))))),
                    const SizedBox(height: 6),
                    Text(label, style: Theme.of(context).textTheme.labelMedium)
                  ]))));

  @override
  Widget build(BuildContext context) => SafeArea(
      child: SizedBox(
          height: MediaQuery.sizeOf(context).height * .85,
          child: Column(children: [
            Text('Personalizar página',
                style: Theme.of(context).textTheme.titleLarge),
            const Padding(
                padding: EdgeInsets.all(8),
                child: Text('Confira a prévia e aplique nesta página.')),
            Expanded(
                child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Center(
                              child: Container(
                                  height: 190,
                                  padding: const EdgeInsets.all(8),
                                  color: Theme.of(context)
                                      .colorScheme
                                      .surfaceContainerHighest,
                                  child: FittedBox(
                                      child: SizedBox.fromSize(
                                          size: widget.controller.canvasSize,
                                          child: CustomPaint(
                                              painter: InkCanvasPainter(
                                                  strokes: const [],
                                                  draftPoints: const [],
                                                  draftColor: Colors.black,
                                                  draftWidth: 2,
                                                  paperStyle: style,
                                                  paperColor: color,
                                                  paper: paper)))))),
                          const SizedBox(height: 16),
                          const Text('Organização da folha'),
                          Wrap(spacing: 10, runSpacing: 10, children: [
                            for (final value in PaperTemplate.values)
                              _modelCard(
                                  value.label,
                                  paper.copyWith(template: value),
                                  style,
                                  paper.template == value,
                                  () => setState(() =>
                                      paper = paper.copyWith(template: value))),
                          ]),
                          if (paper.template == PaperTemplate.cornell)
                            const Text(
                                'Coluna para palavras-chave, área de anotações e espaço inferior para resumo.'),
                          const SizedBox(height: 16),
                          const Text('Pauta'),
                          Wrap(spacing: 10, runSpacing: 10, children: [
                            for (final value in PaperStyle.values)
                              _modelCard(
                                  value.label,
                                  paper,
                                  value,
                                  style == value,
                                  () => setState(() => style = value)),
                          ]),
                          const SizedBox(height: 12),
                          const Text('Cor do papel'),
                          Wrap(spacing: 8, children: [
                            for (final entry in <(String, Color)>[
                              ('Branco', const Color(0xFFFFFFFF)),
                              ('Creme', const Color(0xFFFFF8E7)),
                              ('Cinza', const Color(0xFFF3F4F6)),
                              ('Azul claro', const Color(0xFFEEF7FF)),
                              ('Verde claro', const Color(0xFFEAF5EB)),
                              ('Rosa claro', const Color(0xFFFFEEF3)),
                              ('Escuro', const Color(0xFF202124))
                            ])
                              Tooltip(
                                  message: entry.$1,
                                  child: IconButton(
                                      style: IconButton.styleFrom(
                                          backgroundColor: entry.$2,
                                          side: BorderSide(
                                              color: color == entry.$2
                                                  ? Theme.of(context)
                                                      .colorScheme
                                                      .primary
                                                  : Colors.grey)),
                                      onPressed: () =>
                                          setState(() => color = entry.$2),
                                      icon: Icon(
                                          color == entry.$2
                                              ? Icons.check
                                              : Icons.circle_outlined,
                                          color:
                                              entry.$2.computeLuminance() < .3
                                                  ? Colors.white
                                                  : Colors.black54))),
                            IconButton(
                                tooltip: 'Cor personalizada do papel',
                                icon: const Icon(Icons.colorize),
                                onPressed: () async {
                                  final value = await showCustomColorDialog(
                                      context, color);
                                  if (mounted && value != null) {
                                    setState(() => color = value);
                                  }
                                }),
                          ]),
                          if (style != PaperStyle.blank) ...[
                            const SizedBox(height: 16),
                            Text(
                                'Espaçamento das pautas · ${paper.spacing.round()}'),
                            Slider(
                                key: const ValueKey('paper-spacing'),
                                min: 24,
                                max: 100,
                                divisions: 38,
                                value: paper.spacing,
                                onChanged: (v) => setState(
                                    () => paper = paper.copyWith(spacing: v))),
                            Text(
                                'Espessura das pautas · ${paper.lineWidth.toStringAsFixed(1)}'),
                            Slider(
                                key: const ValueKey('paper-line-width'),
                                min: .5,
                                max: 4,
                                divisions: 7,
                                value: paper.lineWidth,
                                onChanged: (v) => setState(() =>
                                    paper = paper.copyWith(lineWidth: v))),
                            ListTile(
                                contentPadding: EdgeInsets.zero,
                                title: const Text('Cor das pautas'),
                                leading: Icon(Icons.circle,
                                    color:
                                        Color(paper.lineColor).withAlpha(255)),
                                trailing: const Icon(Icons.colorize),
                                onTap: () async {
                                  final value = await showCustomColorDialog(
                                      context, Color(paper.lineColor));
                                  if (mounted && value != null) {
                                    setState(() => paper = paper.copyWith(
                                        lineColor: value
                                            .withAlpha(
                                                (Color(paper.lineColor).a * 255)
                                                    .round())
                                            .toARGB32()));
                                  }
                                }),
                            Text(
                                'Intensidade das pautas · ${(Color(paper.lineColor).a * 100).round()}%'),
                            Slider(
                                min: .05,
                                max: 1,
                                value: Color(paper.lineColor).a.clamp(.05, 1),
                                onChanged: (v) => setState(() => paper =
                                    paper.copyWith(
                                        lineColor: Color(paper.lineColor)
                                            .withValues(alpha: v)
                                            .toARGB32()))),
                          ],
                          if (style == PaperStyle.ruled &&
                              paper.template == PaperTemplate.standard) ...[
                            SwitchListTile(
                                contentPadding: EdgeInsets.zero,
                                title: const Text('Mostrar margem lateral'),
                                value: paper.showMargin,
                                onChanged: (v) => setState(() =>
                                    paper = paper.copyWith(showMargin: v))),
                            if (paper.showMargin) ...[
                              Text(
                                  'Posição da margem · ${paper.margin.round()}'),
                              Slider(
                                  min: 24,
                                  max: 300,
                                  value: paper.margin,
                                  onChanged: (v) => setState(
                                      () => paper = paper.copyWith(margin: v))),
                            ],
                          ],
                          TextButton(
                              onPressed: () => setState(() {
                                    paper = const PaperAppearance();
                                    style = PaperStyle.ruled;
                                    color = Colors.white;
                                  }),
                              child: const Text('Restaurar aparência padrão')),
                        ]))),
            Padding(
                padding: const EdgeInsets.all(12),
                child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                  TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Cancelar')),
                  const SizedBox(width: 12),
                  FilledButton(
                      key: const ValueKey('apply-paper'),
                      onPressed: () {
                        widget.controller
                            .setPaperAppearance(style, color, paper);
                        Navigator.pop(context);
                      },
                      child: const Text('Aplicar à página')),
                ])),
          ])));
}
