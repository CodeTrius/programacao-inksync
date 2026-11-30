import 'package:flutter/material.dart';

class PageCommentDialog extends StatefulWidget {
  const PageCommentDialog({this.initial = '', super.key});
  final String initial;
  @override
  State<PageCommentDialog> createState() => _PageCommentDialogState();
}

class _PageCommentDialogState extends State<PageCommentDialog> {
  late final text = TextEditingController(text: widget.initial);
  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
          title: const Text('Comentário da página'),
          content: SizedBox(
              width: 460,
              child: TextField(
                  controller: text,
                  autofocus: true,
                  minLines: 3,
                  maxLines: 8,
                  maxLength: 4000,
                  decoration: const InputDecoration(
                      hintText: 'Sua observação sobre este trecho'),
                  onChanged: (_) => setState(() {}))),
          actions: [
            if (widget.initial.isNotEmpty)
              TextButton(
                  onPressed: () => Navigator.pop(context, ''),
                  child: const Text('Excluir comentário')),
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancelar')),
            FilledButton(
                onPressed: text.text.trim().isEmpty
                    ? null
                    : () => Navigator.pop(context, text.text.trim()),
                child: const Text('Salvar comentário')),
          ]);
}

class InsertSpaceDialog extends StatefulWidget {
  const InsertSpaceDialog({required this.position, super.key});
  final double position;
  @override
  State<InsertSpaceDialog> createState() => _InsertSpaceDialogState();
}

class _InsertSpaceDialogState extends State<InsertSpaceDialog> {
  double amount = 126;
  @override
  Widget build(BuildContext context) => AlertDialog(
          title: const Text('Inserir espaço entre anotações'),
          content: SizedBox(
              width: 430,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(
                    'Deslocar o conteúdo abaixo da posição ${widget.position.round()} para baixo.'),
                const SizedBox(height: 12),
                const Text(
                    'Move traços, textos e imagens juntos. Não corta objetos. Se faltar espaço, aumente a folha primeiro.'),
                Slider(
                    value: amount,
                    min: 42,
                    max: 420,
                    divisions: 9,
                    label: '${amount.round()} unidades',
                    onChanged: (v) => setState(() => amount = v)),
                Text('${amount.round()} unidades de espaço'),
              ])),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancelar')),
            FilledButton(
                onPressed: () => Navigator.pop(context, amount),
                child: const Text('Abrir espaço')),
          ]);
}
