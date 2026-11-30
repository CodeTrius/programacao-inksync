import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../editor/handwriting_recognition_service.dart';
import '../model/ink_document.dart';

/// Recognition is explicit. No source content is changed by this dialog.
class RecognitionReviewDialog extends StatefulWidget {
  const RecognitionReviewDialog(
      {required this.title,
      required this.confirmLabel,
      required this.recognize,
      this.handwriting,
      super.key});
  final String title, confirmLabel;
  final Future<String> Function() recognize;
  final HandwritingRecognitionService? handwriting;
  @override
  State<RecognitionReviewDialog> createState() =>
      _RecognitionReviewDialogState();
}

class _RecognitionReviewDialogState extends State<RecognitionReviewDialog> {
  final text = TextEditingController();
  bool busy = true, ready = false;
  String? error;
  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    try {
      final available = await widget.handwriting?.isModelReady() ?? true;
      if (!mounted) return;
      setState(() {
        ready = available;
        busy = false;
      });
      if (available) await _recognize();
    } catch (_) {
      if (mounted) {
        setState(() {
          busy = false;
          error = 'Reconhecimento indisponível neste aparelho.';
        });
      }
    }
  }

  Future<void> _recognize() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final recognized = await widget.recognize();
      if (!mounted) return;
      text.text = recognized;
      if (recognized.isEmpty) {
        error =
            'Nenhum texto reconhecido. Tente um recorte mais nítido ou um trecho menor.';
      }
    } on PlatformException catch (e) {
      error = e.message ?? 'Não foi possível reconhecer.';
    } catch (_) {
      error =
          'Não foi possível reconhecer. O conteúdo original foi preservado.';
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> _download() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.handwriting!.downloadModel();
      if (!mounted) return;
      setState(() => ready = true);
      await _recognize();
    } catch (_) {
      if (mounted) {
        setState(() {
          busy = false;
          error = 'Não foi possível baixar português. Verifique a internet.';
        });
      }
    }
  }

  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
          scrollable: true,
          title: Text(widget.title),
          content: SizedBox(
              width: 500,
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                        'Revise o resultado antes de salvar. O reconhecimento ocorre neste aparelho; o original será mantido.'),
                    if (busy)
                      const Padding(
                          padding: EdgeInsets.all(16),
                          child: LinearProgressIndicator()),
                    if (!busy && !ready && widget.handwriting != null)
                      FilledButton(
                          onPressed: _download,
                          child: const Text(
                              'Baixar modelo de português e reconhecer')),
                    if (error != null)
                      Text(error!, style: const TextStyle(color: Colors.red)),
                    if (!busy && ready)
                      TextButton(
                          onPressed: _recognize,
                          child: const Text('Reconhecer novamente')),
                    TextField(
                        controller: text,
                        readOnly: busy,
                        minLines: 4,
                        maxLines: 12,
                        maxLength: 20000,
                        onChanged: (_) => setState(() {}),
                        decoration:
                            const InputDecoration(labelText: 'Texto revisado')),
                  ])),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancelar')),
            FilledButton(
                onPressed:
                    busy || text.text.trim().isEmpty || text.text.length > 20000
                        ? null
                        : () => Navigator.pop(context, text.text.trim()),
                child: Text(widget.confirmLabel))
          ]);
}

Future<String> recognizeHandwritingPage(
    HandwritingRecognitionService service, List<InkStroke> strokes) async {
  final lines = <String>[];
  var batch = <InkStroke>[];
  int points = 0;
  Future<void> flush() async {
    if (batch.isEmpty) return;
    final results = await service.recognize(batch);
    if (results.isNotEmpty) lines.add(results.first);
    batch = [];
    points = 0;
  }

  for (final stroke in strokes) {
    if (stroke.points.length > 100000) {
      throw const FormatException('Traço muito longo.');
    }
    if (batch.length >= 200 || points + stroke.points.length > 100000) {
      await flush();
    }
    batch.add(stroke);
    points += stroke.points.length;
  }
  await flush();
  return lines.join('\n');
}
