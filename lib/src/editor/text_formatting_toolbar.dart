import 'package:flutter/material.dart';

import '../model/ink_document.dart';

enum InkTextListStyle { bullets, numbering, checklist }

TextEditingValue applyInkTextListStyle(
  TextEditingValue value,
  InkTextListStyle style,
) {
  final String text = value.text;
  final TextSelection selection = value.selection.isValid
      ? value.selection
      : TextSelection.collapsed(offset: text.length);
  final int selectionStart = selection.start.clamp(0, text.length);
  final int selectionEnd = selection.end.clamp(0, text.length);
  final int lineStart =
      selectionStart == 0 ? 0 : text.lastIndexOf('\n', selectionStart - 1) + 1;
  int lineEnd = text.indexOf('\n', selectionEnd);
  if (lineEnd < 0) lineEnd = text.length;

  final RegExp existingPrefix = RegExp(
    r'^(?:(?:[•*-]|[☐☑])\s+|\d+[.)]\s+)',
  );
  final List<String> lines = text.substring(lineStart, lineEnd).split('\n');
  final List<String> formatted = <String>[];
  for (int index = 0; index < lines.length; index++) {
    final String content = lines[index].replaceFirst(existingPrefix, '');
    final String prefix = switch (style) {
      InkTextListStyle.bullets => '• ',
      InkTextListStyle.numbering => '${index + 1}. ',
      InkTextListStyle.checklist => '☐ ',
    };
    formatted.add('$prefix$content');
  }
  final String replacement = formatted.join('\n');
  final String nextText = text.replaceRange(lineStart, lineEnd, replacement);
  final bool collapsed = selection.isCollapsed;
  final TextSelection nextSelection = collapsed
      ? TextSelection.collapsed(
          offset: (selection.extentOffset +
                  replacement.length -
                  (lineEnd - lineStart))
              .clamp(lineStart, nextText.length),
        )
      : TextSelection(
          baseOffset: lineStart,
          extentOffset: lineStart + replacement.length,
        );
  return TextEditingValue(text: nextText, selection: nextSelection);
}

class TextFormattingToolbar extends StatelessWidget {
  const TextFormattingToolbar({
    required this.block,
    required this.onFontFamilyChanged,
    required this.onFontSizeChanged,
    required this.onBoldChanged,
    required this.onItalicChanged,
    required this.onAlignmentChanged,
    required this.onTextColorChanged,
    required this.onBackgroundColorChanged,
    required this.onBorderChanged,
    required this.onWidthChanged,
    required this.onListStyle,
    super.key,
  });

  final InkTextBlock block;
  final ValueChanged<String> onFontFamilyChanged;
  final ValueChanged<double> onFontSizeChanged;
  final ValueChanged<bool> onBoldChanged;
  final ValueChanged<bool> onItalicChanged;
  final ValueChanged<InkTextAlignment> onAlignmentChanged;
  final ValueChanged<int> onTextColorChanged;
  final ValueChanged<int?> onBackgroundColorChanged;
  final ValueChanged<bool> onBorderChanged;
  final ValueChanged<double> onWidthChanged;
  final ValueChanged<InkTextListStyle> onListStyle;

  static const List<String> _fonts = <String>[
    'Roboto',
    'Arial',
    'Times New Roman',
    'Courier New',
  ];
  static const List<double> _fontSizes = <double>[
    18,
    24,
    28,
    32,
    36,
    42,
    48,
    56,
    64
  ];
  static const List<int> _textColors = <int>[
    0xFF202124,
    0xFF1A73E8,
    0xFFD93025,
    0xFF188038,
    0xFF7B1FA2,
  ];
  static const List<int> _backgroundColors = <int>[
    0x00000000,
    0xFFFFF59D,
    0xFFBBDEFB,
    0xFFC8E6C9,
    0xFFF8BBD0,
    0xFFE0E0E0,
  ];

  @override
  Widget build(BuildContext context) {
    final Color primary = Theme.of(context).colorScheme.primary;
    return Material(
      elevation: 3,
      color: Theme.of(context).colorScheme.surface,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            PopupMenuButton<String>(
              tooltip: 'Fonte',
              initialValue: block.fontFamily,
              onSelected: onFontFamilyChanged,
              itemBuilder: (_) => _fonts
                  .map(
                    (String font) => PopupMenuItem<String>(
                      value: font,
                      child: Text(font, style: TextStyle(fontFamily: font)),
                    ),
                  )
                  .toList(),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 112),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Row(
                    children: <Widget>[
                      const Icon(Icons.font_download_outlined, size: 20),
                      const SizedBox(width: 6),
                      Text(block.fontFamily),
                      const Icon(Icons.arrow_drop_down),
                    ],
                  ),
                ),
              ),
            ),
            PopupMenuButton<double>(
              tooltip: 'Tamanho da fonte',
              initialValue: block.fontSize,
              onSelected: onFontSizeChanged,
              itemBuilder: (_) => _fontSizes
                  .map(
                    (double size) => PopupMenuItem<double>(
                      value: size,
                      child: Text('${size.round()} px'),
                    ),
                  )
                  .toList(),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(
                  children: <Widget>[
                    Text('${block.fontSize.round()}'),
                    const Icon(Icons.arrow_drop_down),
                  ],
                ),
              ),
            ),
            _FormatButton(
              tooltip: 'Negrito',
              icon: Icons.format_bold,
              selected: block.bold,
              onPressed: () => onBoldChanged(!block.bold),
            ),
            _FormatButton(
              tooltip: 'Itálico',
              icon: Icons.format_italic,
              selected: block.italic,
              onPressed: () => onItalicChanged(!block.italic),
            ),
            PopupMenuButton<InkTextAlignment>(
              tooltip: 'Alinhamento',
              initialValue: block.alignment,
              onSelected: onAlignmentChanged,
              itemBuilder: (_) => InkTextAlignment.values
                  .map(
                    (InkTextAlignment alignment) =>
                        PopupMenuItem<InkTextAlignment>(
                      value: alignment,
                      child: Row(
                        children: <Widget>[
                          Icon(_alignmentIcon(alignment)),
                          const SizedBox(width: 10),
                          Text(_alignmentLabel(alignment)),
                        ],
                      ),
                    ),
                  )
                  .toList(),
              icon: Icon(_alignmentIcon(block.alignment)),
            ),
            PopupMenuButton<int>(
              tooltip: 'Cor do texto',
              initialValue: block.colorValue,
              onSelected: onTextColorChanged,
              itemBuilder: (_) => _textColors
                  .map(
                    (int value) => PopupMenuItem<int>(
                      value: value,
                      child: _ColorChoice(
                        color: Color(value),
                        label: 'Cor do texto',
                        selected: value == block.colorValue,
                      ),
                    ),
                  )
                  .toList(),
              icon: Icon(Icons.format_color_text, color: block.color),
            ),
            PopupMenuButton<int>(
              tooltip: 'Cor de fundo',
              initialValue: block.backgroundColorValue ?? 0,
              onSelected: (int value) =>
                  onBackgroundColorChanged(value == 0 ? null : value),
              itemBuilder: (_) => _backgroundColors
                  .map(
                    (int value) => PopupMenuItem<int>(
                      value: value,
                      child: _ColorChoice(
                        color: Color(value),
                        label: value == 0 ? 'Sem fundo' : 'Fundo',
                        selected: value == (block.backgroundColorValue ?? 0),
                      ),
                    ),
                  )
                  .toList(),
              icon: Icon(
                Icons.format_color_fill,
                color: block.backgroundColor ?? primary,
              ),
            ),
            _FormatButton(
              tooltip: 'Borda da caixa',
              icon: Icons.border_outer,
              selected: block.hasBorder,
              onPressed: () => onBorderChanged(!block.hasBorder),
            ),
            IconButton(
              tooltip: 'Diminuir largura da caixa',
              onPressed: () => onWidthChanged(block.width - 100),
              icon: const Icon(Icons.width_normal_outlined),
            ),
            IconButton(
              tooltip: 'Aumentar largura da caixa',
              onPressed: () => onWidthChanged(block.width + 100),
              icon: const Icon(Icons.expand_outlined),
            ),
            const VerticalDivider(width: 12),
            IconButton(
              tooltip: 'Lista com marcadores',
              onPressed: () => onListStyle(InkTextListStyle.bullets),
              icon: const Icon(Icons.format_list_bulleted),
            ),
            IconButton(
              tooltip: 'Lista numerada',
              onPressed: () => onListStyle(InkTextListStyle.numbering),
              icon: const Icon(Icons.format_list_numbered),
            ),
            IconButton(
              tooltip: 'Lista de tarefas',
              onPressed: () => onListStyle(InkTextListStyle.checklist),
              icon: const Icon(Icons.checklist),
            ),
          ],
        ),
      ),
    );
  }

  static IconData _alignmentIcon(InkTextAlignment alignment) =>
      switch (alignment) {
        InkTextAlignment.left => Icons.format_align_left,
        InkTextAlignment.center => Icons.format_align_center,
        InkTextAlignment.right => Icons.format_align_right,
        InkTextAlignment.justify => Icons.format_align_justify,
      };

  static String _alignmentLabel(InkTextAlignment alignment) =>
      switch (alignment) {
        InkTextAlignment.left => 'À esquerda',
        InkTextAlignment.center => 'Centralizado',
        InkTextAlignment.right => 'À direita',
        InkTextAlignment.justify => 'Justificado',
      };
}

class _FormatButton extends StatelessWidget {
  const _FormatButton({
    required this.tooltip,
    required this.icon,
    required this.selected,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: tooltip,
        isSelected: selected,
        style: IconButton.styleFrom(
          backgroundColor: selected
              ? Theme.of(context).colorScheme.secondaryContainer
              : null,
        ),
        onPressed: onPressed,
        icon: Icon(icon),
      );
}

class _ColorChoice extends StatelessWidget {
  const _ColorChoice({
    required this.color,
    required this.label,
    required this.selected,
  });

  final Color color;
  final String label;
  final bool selected;

  @override
  Widget build(BuildContext context) => Row(
        children: <Widget>[
          Container(
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              color: color.a == 0 ? Colors.transparent : color,
              border: Border.all(color: Theme.of(context).dividerColor),
              borderRadius: BorderRadius.circular(4),
            ),
            child: color.a == 0 ? const Icon(Icons.block, size: 18) : null,
          ),
          const SizedBox(width: 10),
          Text(label),
          if (selected) ...<Widget>[
            const Spacer(),
            const Icon(Icons.check, size: 18),
          ],
        ],
      );
}
