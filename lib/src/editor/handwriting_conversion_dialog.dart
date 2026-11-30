import 'package:flutter/material.dart';
import '../model/ink_document.dart';
import 'handwriting_recognition_service.dart';
import 'ink_controller.dart';

Future<void> showHandwritingConversion(
    BuildContext context, InkController controller,
    {HandwritingRecognitionService service =
        const HandwritingRecognitionService()}) async {
  if (controller.isDrawing) return;
  final List<InkStroke> strokes = controller.strokes
      .where((stroke) =>
          controller.selectedStrokeIds.contains(stroke.id) &&
          stroke.points.isNotEmpty &&
          stroke.style != InkStrokeStyle.highlighter &&
          stroke.style != InkStrokeStyle.laser)
      .toList();
  if (strokes.isEmpty) {
    controller.selectTool(EditorTool.lasso);
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text(
            'Selecione a escrita com o laço e toque em Converter manuscrito.')));
    return;
  }
  await showDialog<void>(
      context: context,
      builder: (_) => HandwritingConversionDialog(
            controller: controller,
            strokes: strokes,
            service: service,
          ));
}

class HandwritingConversionDialog extends StatefulWidget {
  const HandwritingConversionDialog(
      {required this.controller,
      required this.strokes,
      required this.service,
      super.key});
  final InkController controller;
  final List<InkStroke> strokes;
  final HandwritingRecognitionService service;
  @override
  State<HandwritingConversionDialog> createState() =>
      _HandwritingConversionDialogState();
}

class _HandwritingConversionDialogState
    extends State<HandwritingConversionDialog> {
  final TextEditingController _text = TextEditingController();
  bool _busy = true;
  bool? _ready;
  bool _keepInk = true;
  String _status = 'Verificando modelo de português…';
  String? _error;
  List<String> _candidates = <String>[];

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final bool ready = await widget.service.isModelReady();
      if (mounted) setState(() => _ready = ready);
    } catch (_) {
      if (mounted) {
        setState(() =>
            _error = 'Não foi possível consultar o modelo. Tente novamente.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _download() async {
    setState(() {
      _busy = true;
      _error = null;
      _status = 'Baixando português… Você pode fechar; o download continua.';
    });
    try {
      await widget.service.downloadModel();
      if (mounted) setState(() => _ready = true);
    } catch (_) {
      if (mounted) {
        setState(() => _error =
            'Não foi possível concluir o download. Verifique a internet e tente novamente.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _recognize() async {
    setState(() {
      _busy = true;
      _error = null;
      _status = 'Reconhecendo no tablet…';
    });
    try {
      final List<String> candidates =
          await widget.service.recognize(widget.strokes);
      if (!mounted) return;
      setState(() {
        _candidates = candidates;
        if (candidates.isEmpty) {
          _error =
              'Não consegui reconhecer este trecho. Tente selecionar uma linha por vez.';
        } else {
          _text.text = candidates.first;
        }
      });
    } on FormatException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) {
        setState(() => _error =
            'Não foi possível reconhecer. Seus traços foram preservados. Tente novamente.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _apply() {
    final HandwritingConversionResult result = widget.controller
        .applyRecognizedText(widget.strokes, _text.text, replaceInk: !_keepInk);
    if (result == HandwritingConversionResult.applied) {
      Navigator.of(context).pop();
    } else {
      setState(() => _error = result ==
              HandwritingConversionResult.selectionChanged
          ? 'A escrita foi alterada durante a revisão. Feche e selecione o trecho novamente.'
          : 'Não há espaço livre para este texto. Reduza o texto ou desmarque Manter manuscrito.');
    }
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        scrollable: true,
        title: const Text('Converter manuscrito'),
        content: SizedBox(
            width: 460,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                const Text(
                    'Português · reconhecimento no aparelho. Para maior precisão, selecione uma linha por vez.'),
                const SizedBox(height: 16),
                if (_busy) ...<Widget>[
                  const LinearProgressIndicator(),
                  const SizedBox(height: 8),
                  Text(_status),
                ] else if (_ready == false) ...<Widget>[
                  const Text(
                      'Baixe o modelo uma vez (cerca de 20 MB). Depois funciona sem internet; a escrita não é enviada para reconhecimento.'),
                  const SizedBox(height: 8),
                  FilledButton.icon(
                      onPressed: _download,
                      icon: const Icon(Icons.download),
                      label: const Text('Baixar modelo de português')),
                ] else if (_ready == true)
                  OutlinedButton.icon(
                      onPressed: _recognize,
                      icon: const Icon(Icons.draw_outlined),
                      label: Text(_candidates.isEmpty
                          ? 'Reconhecer escrita'
                          : 'Reconhecer novamente'))
                else
                  TextButton(
                      onPressed: _check, child: const Text('Tentar novamente')),
                if (_candidates.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 12),
                  TextField(
                      key: const ValueKey<String>('recognized-text'),
                      controller: _text,
                      enabled: !_busy,
                      minLines: 2,
                      maxLines: 6,
                      maxLength: 5000,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(
                          labelText: 'Revise e corrija antes de inserir',
                          border: OutlineInputBorder())),
                  if (_candidates.length > 1)
                    Wrap(
                        spacing: 6,
                        children: _candidates
                            .skip(1)
                            .map((String candidate) => ActionChip(
                                label: Text(candidate,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis),
                                onPressed: _busy
                                    ? null
                                    : () =>
                                        setState(() => _text.text = candidate)))
                            .toList()),
                  CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: _keepInk,
                      onChanged: _busy
                          ? null
                          : (bool? value) =>
                              setState(() => _keepInk = value ?? true),
                      title: const Text('Manter manuscrito'),
                      subtitle: const Text(
                          'Desmarque para substituir os traços. Desfazer restaura a escrita.')),
                ],
                if (_error != null)
                  Text(_error!,
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.error)),
              ],
            )),
        actions: <Widget>[
          TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Fechar')),
          FilledButton(
              onPressed: !_busy &&
                      _candidates.isNotEmpty &&
                      _text.text.trim().isNotEmpty
                  ? _apply
                  : null,
              child: const Text('Inserir texto')),
        ],
      );
}
