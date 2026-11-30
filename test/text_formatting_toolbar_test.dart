import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inksync/src/editor/text_formatting_toolbar.dart';

void main() {
  test('aplica marcadores somente às linhas selecionadas', () {
    const TextEditingValue value = TextEditingValue(
      text: 'Primeira\nSegunda\nTerceira',
      selection: TextSelection(baseOffset: 9, extentOffset: 16),
    );

    final TextEditingValue formatted =
        applyInkTextListStyle(value, InkTextListStyle.bullets);

    expect(formatted.text, 'Primeira\n• Segunda\nTerceira');
  });

  test('numera várias linhas e substitui marcadores existentes', () {
    const TextEditingValue value = TextEditingValue(
      text: '• Um\n☐ Dois\nTrês',
      selection: TextSelection(baseOffset: 0, extentOffset: 16),
    );

    final TextEditingValue formatted =
        applyInkTextListStyle(value, InkTextListStyle.numbering);

    expect(formatted.text, '1. Um\n2. Dois\n3. Três');
  });

  test('aplica checklist na linha do cursor', () {
    const TextEditingValue value = TextEditingValue(
      text: 'Comprar pão\nEstudar',
      selection: TextSelection.collapsed(offset: 3),
    );

    final TextEditingValue formatted =
        applyInkTextListStyle(value, InkTextListStyle.checklist);

    expect(formatted.text, '☐ Comprar pão\nEstudar');
    expect(formatted.selection.isCollapsed, isTrue);
  });
}
