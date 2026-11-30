import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inksync/src/editor/ink_text_block_view.dart';
import 'package:inksync/src/editor/windows_spell_check_service.dart';
import 'package:inksync/src/model/ink_document.dart';

void main() {
  const channel = MethodChannel('inksync/spell_check');
  const locale = Locale('pt', 'BR');
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final List<MethodCall> calls = <MethodCall>[];
  setUp(() {
    calls.clear();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async {
      calls.add(call);
      return <Map<String, Object>>[
        <String, Object>{
          'start': 0,
          'end': 3,
          'suggestions': <String>['olá']
        },
      ];
    });
  });
  tearDown(() =>
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));

  testWidgets('consulta só o texto final após uma pausa na digitação',
      (tester) async {
    final service = WindowsSpellCheckService();
    addTearDown(service.dispose);
    final first = service.fetchSpellCheckSuggestions(locale, 'o');
    await tester.pump(const Duration(milliseconds: 200));
    final second = service.fetchSpellCheckSuggestions(locale, 'ol');
    await tester.pump(const Duration(milliseconds: 200));
    final third = service.fetchSpellCheckSuggestions(locale, 'ola');
    expect(await first, isNull);
    expect(await second, isNull);
    await tester.pump(const Duration(milliseconds: 549));
    expect(calls, isEmpty);
    await tester.pump(const Duration(milliseconds: 1));
    expect(calls, hasLength(1));
    expect(calls.single.arguments,
        <String, Object>{'locale': 'pt-BR', 'text': 'ola'});
    expect((await third)!.single.suggestions, <String>['olá']);
  });

  testWidgets('descarta resposta antiga quando há nova digitação',
      (tester) async {
    final response = Completer<Object?>();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) {
      calls.add(call);
      return calls.length == 1 ? response.future : Future.value(<Object?>[]);
    });
    final service = WindowsSpellCheckService();
    addTearDown(service.dispose);
    final first = service.fetchSpellCheckSuggestions(locale, 'antigo');
    await tester.pump(const Duration(milliseconds: 550));
    final second = service.fetchSpellCheckSuggestions(locale, 'novo');
    expect(await first, isNull);
    response.complete(<Object?>[]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 550));
    expect(await second, isEmpty);
    expect(calls, hasLength(2));
  });

  testWidgets('blocos independentes não cancelam a correção um do outro',
      (tester) async {
    final first = WindowsSpellCheckService();
    final second = WindowsSpellCheckService();
    addTearDown(first.dispose);
    addTearDown(second.dispose);
    final a = first.fetchSpellCheckSuggestions(locale, 'ola');
    final b = second.fetchSpellCheckSuggestions(locale, 'ola');
    await tester.pump(const Duration(milliseconds: 550));
    expect(await a, hasLength(1));
    expect(await b, hasLength(1));
    expect(calls, hasLength(2));
  });

  testWidgets('limpar, desfazer e fechar cancelam consultas pendentes',
      (tester) async {
    final service = WindowsSpellCheckService();
    final first = service.fetchSpellCheckSuggestions(locale, 'ola');
    expect(await service.fetchSpellCheckSuggestions(locale, ''), isNull);
    expect(await first, isNull);
    final undo = service.fetchSpellCheckSuggestions(locale, 'modificado');
    service.updateText('anterior');
    expect(await undo, isNull);
    final last = service.fetchSpellCheckSuggestions(locale, 'ola');
    service.dispose();
    expect(await last, isNull);
    await tester.pump(const Duration(seconds: 1));
    expect(calls, isEmpty);
  });

  testWidgets('falha do corretor não interfere na digitação', (tester) async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel, (_) async => throw PlatformException(code: 'unavailable'));
    final service = WindowsSpellCheckService();
    addTearDown(service.dispose);
    final result = service.fetchSpellCheckSuggestions(locale, 'ola');
    await tester.pump(const Duration(milliseconds: 550));
    expect(await result, isNull);
  });

  testWidgets('cada letra aparece e é enviada ao modelo antes do corretor',
      (tester) async {
    final controller = TextEditingController();
    final focus = FocusNode();
    InkTextBlock block =
        const InkTextBlock(id: 'fast', text: '', dx: 0, dy: 0, width: 600);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: StatefulBuilder(
      builder: (context, setState) => InkTextBlockView(
        block: block,
        editing: true,
        interactive: true,
        alignedToPaper: true,
        controller: controller,
        focusNode: focus,
        onTap: () {},
        onChanged: (value) =>
            setState(() => block = block.copyWith(text: value)),
      ),
    ))));
    for (final text in <String>['o', 'ol', 'ola']) {
      await tester.enterText(find.byType(TextField), text);
      await tester.pump(const Duration(milliseconds: 50));
      expect(controller.text, text);
      expect(block.text, text);
      expect(calls, isEmpty);
    }
    await tester.pump(const Duration(milliseconds: 550));
    expect(calls, hasLength(1));
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
    focus.dispose();
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
