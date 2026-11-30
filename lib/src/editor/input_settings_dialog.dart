import 'package:flutter/material.dart';
import '../model/ink_document.dart';
import 'ink_controller.dart';
import 'ink_canvas.dart';
import 'input_options.dart';

class InputSettingsDialog extends StatefulWidget {
  const InputSettingsDialog(
      {required this.options, this.calibration = true, super.key});
  final InputOptions options;
  final bool calibration;
  @override
  State<InputSettingsDialog> createState() => _InputSettingsDialogState();
}

class _InputSettingsDialogState extends State<InputSettingsDialog> {
  final preview = InkController()
    ..penStyle = InkStrokeStyle.fountain
    ..penWidth = 7;
  late PenResponse pen = widget.options.pen;
  late bool guides = widget.options.guides, snap = widget.options.snap;
  bool busy = false;
  String? error;
  void change({double? sensitivity, double? min, double? max, int? smoothing}) {
    preview.cancel();
    setState(() => pen = PenResponse(
        brush: pen.brush,
        opacity: pen.opacity,
        sensitivity: sensitivity ?? pen.sensitivity,
        minimum: min ?? pen.minimum,
        maximum: max ?? pen.maximum,
        smoothing: smoothing ?? pen.smoothing));
  }

  @override
  void dispose() {
    preview.dispose();
    super.dispose();
  }

  Future<void> save() async {
    setState(() => busy = true);
    try {
      await widget.options.update(
          pen: widget.calibration ? pen : null,
          guides: widget.calibration ? null : guides,
          snap: widget.calibration ? null : snap);
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) {
        setState(() {
          busy = false;
          error = 'Não foi possível salvar. Tente novamente.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    preview.previewPenResponse = pen;
    return PopScope(
        canPop: !busy,
        child: AlertDialog(
          title: Text(
              widget.calibration ? 'Calibrar S Pen' : 'Guias de alinhamento'),
          content: SizedBox(
              width: 560,
              child: SingleChildScrollView(
                  child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    if (error != null)
                      Text(error!, style: const TextStyle(color: Colors.red)),
                    if (widget.calibration) ...[
                      const Text(
                          'Afeta somente novos traços. Teste aqui com a caneta; nada desta área será salvo no caderno.'),
                      Text(
                          'Sensibilidade: ${pen.sensitivity.toStringAsFixed(1)}×'),
                      Slider(
                          min: .4,
                          max: 2.5,
                          value: pen.sensitivity,
                          onChanged:
                              busy ? null : (v) => change(sensitivity: v)),
                      const Text(
                          'Faixa de espessura pela pressão (leve → forte)'),
                      RangeSlider(
                          min: 0,
                          max: 1,
                          divisions: 20,
                          labels: RangeLabels('${(pen.minimum * 100).round()}%',
                              '${(pen.maximum * 100).round()}%'),
                          values: RangeValues(pen.minimum, pen.maximum),
                          onChanged: busy
                              ? null
                              : (v) {
                                  if (v.end - v.start >= .049) {
                                    change(min: v.start, max: v.end);
                                  }
                                }),
                      const Text(
                          'A faixa controla a pressão usada na espessura. O efeito depende da caneta; a tinteiro varia mais que a esferográfica.'),
                      DropdownButton<int>(
                          value: pen.smoothing,
                          isExpanded: true,
                          items: [
                            for (var i = 0; i < 4; i++)
                              DropdownMenuItem(
                                  value: i,
                                  child: Text('Suavização: ${[
                                    'desligada',
                                    'leve',
                                    'média',
                                    'forte'
                                  ][i]}'))
                          ],
                          onChanged: busy ? null : (v) => change(smoothing: v)),
                      SizedBox(
                          height: 190,
                          child: ListenableBuilder(
                              listenable: preview,
                              builder: (_, child) => Listener(
                                  key: const ValueKey('pen-calibration-pad'),
                                  onPointerDown: preview.begin,
                                  onPointerMove: preview.update,
                                  onPointerUp: preview.end,
                                  onPointerCancel: preview.cancelPointer,
                                  child: ClipRect(
                                      child: CustomPaint(
                                          size:
                                              const Size(double.infinity, 190),
                                          painter: InkCanvasPainter(
                                              strokes: preview.strokes,
                                              draftPoints: preview.draftPoints,
                                              draftColor: preview.selectedColor,
                                              draftBrush: preview.effectivePenResponse.brush,
                                    draftWidth: preview.penWidth,
                                              draftStyle: preview.penStyle,
                                              paperStyle: PaperStyle.grid)))))),
                      Wrap(children: [
                        TextButton(
                            onPressed: busy ? null : preview.clear,
                            child: const Text('Limpar teste')),
                        TextButton(
                            onPressed: busy
                                ? null
                                : () {
                                    preview.cancel();
                                    setState(() => pen = const PenResponse());
                                  },
                            child: const Text('Restaurar padrão'))
                      ]),
                    ] else ...[
                      SwitchListTile(
                          title: const Text('Mostrar guias'),
                          value: guides,
                          onChanged:
                              busy ? null : (v) => setState(() => guides = v)),
                      SwitchListTile(
                          title: const Text('Encaixe automático'),
                          value: snap,
                          onChanged: busy || !guides
                              ? null
                              : (v) => setState(() => snap = v)),
                      const Text(
                          'Ao arrastar uma imagem ou um bloco de texto, alinhe bordas e centros ou iguale os espaços entre objetos. Em papel pautado/quadriculado, o texto continua respeitando as linhas. Não altera os objetos já posicionados.'),
                    ],
                  ]))),
          actions: [
            TextButton(
                onPressed: busy ? null : () => Navigator.pop(context),
                child: const Text('Cancelar')),
            FilledButton(
                onPressed: busy ? null : save, child: const Text('Salvar'))
          ],
        ));
  }
}
