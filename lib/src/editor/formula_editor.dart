import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_math_fork/tex.dart';

class FormulaResult {
  const FormulaResult(this.source, this.png, this.size);
  final String source;
  final Uint8List png;
  final Size size;
}

class FormulaEditor extends StatefulWidget {
  const FormulaEditor({this.initial = '', super.key});
  final String initial;
  @override
  State<FormulaEditor> createState() => _FormulaEditorState();
}

class _FormulaEditorState extends State<FormulaEditor> {
  late final input = TextEditingController(text: widget.initial);
  final preview = GlobalKey();
  bool saving = false;
  bool renderError = false;
  String? error;
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  Widget equation() {
    renderError = false;
    return Math.tex(input.text.isEmpty ? r'\phantom{x}' : input.text,
        mathStyle: MathStyle.display,
        textStyle: const TextStyle(fontSize: 32, color: Colors.black),
        onErrorFallback: (_) {
      renderError = true;
      return const Text('Fórmula incompleta ou inválida.');
    });
  }

  void insert(String text) {
    final selection = input.selection;
    final start = selection.isValid ? selection.start : input.text.length;
    final end = selection.isValid ? selection.end : start;
    if (input.text.length - (end - start) + text.length > 2000) {
      setState(() => error = 'Use expressões de até 2.000 caracteres.');
      return;
    }
    input.value = TextEditingValue(
        text: input.text.replaceRange(start, end, text),
        selection: TextSelection.collapsed(offset: start + text.length));
    setState(() => error = null);
  }

  Future<void> save() async {
    if (saving || input.text.trim().isEmpty) return;
    setState(() {
      saving = true;
      error = null;
    });
    try {
      // Parse before exporting: the error placeholder must never become a note.
      TexParser(input.text, TexParserSettings()).parse();
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      if (renderError || input.text.length > 2000) {
        throw const FormatException('Fórmula inválida.');
      }
      final boundary =
          preview.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      if (boundary.size.width > 2000 || boundary.size.height > 1200) {
        throw const FormatException('Fórmula muito grande. Divida em partes.');
      }
      final bitmap = await boundary.toImage(pixelRatio: 2);
      try {
        final bytes = await bitmap.toByteData(format: ui.ImageByteFormat.png);
        if (mounted && bytes != null) {
          Navigator.pop(
              context,
              FormulaResult(input.text.trim(), bytes.buffer.asUint8List(),
                  boundary.size));
        }
      } finally {
        bitmap.dispose();
      }
    } catch (_) {
      if (mounted) {
        setState(() => error =
            'Confira a fórmula e feche as chaves. Use expressões de até 2.000 caracteres.');
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
          title: Text(
              widget.initial.isEmpty ? 'Inserir fórmula' : 'Editar fórmula'),
          content: SizedBox(
              width: 570,
              child: SingleChildScrollView(
                  child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    const Text(
                        'Use os botões ou digite LaTeX. Troque a, b e x pelos valores desejados.'),
                    Wrap(spacing: 6, children: [
                      for (final item in <(String, String)>[
                        ('Fração', r'\frac{a}{b}'),
                        ('Raiz', r'\sqrt{x}'),
                        ('Potência', r'x^{2}'),
                        ('Índice', r'x_{1}'),
                        ('π', r'\pi'),
                        ('Soma', r'\sum_{i=1}^{n} x_i'),
                        ('Integral', r'\int_{a}^{b} x\,dx'),
                      ])
                        TextButton(
                            onPressed: saving ? null : () => insert(item.$2),
                            child: Text(item.$1)),
                    ]),
                    TextField(
                        controller: input,
                        enabled: !saving,
                        maxLength: 2000,
                        minLines: 2,
                        maxLines: 5,
                        decoration: const InputDecoration(
                            labelText: 'Fórmula (LaTeX)',
                            hintText: r'E = mc^{2}'),
                        onChanged: (_) => setState(() => error = null)),
                    const Text('Prévia'),
                    ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 220),
                        child: SingleChildScrollView(
                            child: SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                child: RepaintBoundary(
                                    key: preview,
                                    child: Padding(
                                        padding: const EdgeInsets.all(12),
                                        child: equation()))))),
                    if (error != null)
                      Text(error!, style: const TextStyle(color: Colors.red)),
                  ]))),
          actions: [
            TextButton(
                onPressed: saving ? null : () => Navigator.pop(context),
                child: const Text('Cancelar')),
            FilledButton(
                onPressed: saving ||
                        input.text.trim().isEmpty ||
                        input.text.length > 2000
                    ? null
                    : save,
                child: Text(saving ? 'Preparando…' : 'Inserir / salvar')),
          ]);
}
