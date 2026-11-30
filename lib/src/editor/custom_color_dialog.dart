import 'package:flutter/material.dart';

Future<Color?> showCustomColorDialog(BuildContext context, Color initial) =>
    showDialog<Color>(context: context, builder: (_) => _ColorDialog(initial));

class _ColorDialog extends StatefulWidget {
  const _ColorDialog(this.initial);
  final Color initial;
  @override
  State<_ColorDialog> createState() => _ColorDialogState();
}

class _ColorDialogState extends State<_ColorDialog> {
  late final field = TextEditingController(
      text: widget.initial
          .toARGB32()
          .toRadixString(16)
          .padLeft(8, '0')
          .substring(2)
          .toUpperCase());
  String? error;
  @override
  void dispose() {
    field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Cor personalizada'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
              controller: field,
              autofocus: true,
              maxLength: 7,
              decoration: InputDecoration(
                  labelText: 'Código da cor',
                  hintText: 'Exemplo 8AB4F8',
                  errorText: error),
              onChanged: (_) => setState(() => error = null)),
          Wrap(children: [
            for (final color in [
              Colors.white,
              Colors.black,
              Colors.blue,
              Colors.teal,
              Colors.purple,
              Colors.pink,
              Colors.orange
            ])
              IconButton(
                  tooltip:
                      '#${color.toARGB32().toRadixString(16).substring(2).toUpperCase()}',
                  icon: Icon(Icons.circle, color: color),
                  onPressed: () => setState(() => field.text = color
                      .toARGB32()
                      .toRadixString(16)
                      .substring(2)
                      .toUpperCase()))
          ]),
        ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancelar')),
          FilledButton(
              onPressed: () {
                final value = field.text.trim().replaceFirst('#', '');
                if (!RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(value)) {
                  setState(() => error = 'Digite os seis caracteres da cor.');
                  return;
                }
                Navigator.pop(
                    context, Color(0xFF000000 | int.parse(value, radix: 16)));
              },
              child: const Text('Usar cor'))
        ],
      );
}
