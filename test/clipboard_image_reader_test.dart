import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:inksync/src/editor/clipboard_image_reader.dart';

void main() {
  test('lê os bytes de imagem fornecidos diretamente', () async {
    final ClipboardImageReader reader = ClipboardImageReader(
      imageLoader: () async => Uint8List.fromList(<int>[1, 2, 3]),
      filesLoader: () async => const <String>[],
    );

    final ClipboardImageData? result = await reader.read();

    expect(result?.bytes, <int>[1, 2, 3]);
    expect(result?.sourceName, endsWith('.png'));
  });

  test('usa arquivo de imagem copiado quando não há bitmap', () async {
    final Directory directory =
        await Directory.systemTemp.createTemp('inksync-clipboard-test-');
    addTearDown(() async {
      if (await directory.exists()) await directory.delete(recursive: true);
    });
    final File image =
        File('${directory.path}${Platform.pathSeparator}foto.jpg');
    await image.writeAsBytes(<int>[4, 5, 6]);
    final ClipboardImageReader reader = ClipboardImageReader(
      imageLoader: () async => null,
      filesLoader: () async => <String>[image.path],
    );

    final ClipboardImageData? result = await reader.read();

    expect(result?.bytes, <int>[4, 5, 6]);
    expect(result?.sourceName, 'foto.jpg');
  });

  test('tenta arquivo copiado quando a leitura do bitmap falha', () async {
    final Directory directory =
        await Directory.systemTemp.createTemp('inksync-clipboard-test-');
    addTearDown(() async {
      if (await directory.exists()) await directory.delete(recursive: true);
    });
    final File image =
        File('${directory.path}${Platform.pathSeparator}foto.png');
    await image.writeAsBytes(<int>[7, 8, 9]);
    final ClipboardImageReader reader = ClipboardImageReader(
      imageLoader: () async => throw StateError('formato indisponível'),
      filesLoader: () async => <String>[image.uri.toString()],
    );

    final ClipboardImageData? result = await reader.read();

    expect(result?.bytes, <int>[7, 8, 9]);
    expect(result?.sourceName, 'foto.png');
  });

  test('retorna vazio quando não existe imagem nem arquivo compatível',
      () async {
    final ClipboardImageReader reader = ClipboardImageReader(
      imageLoader: () async => null,
      filesLoader: () async => const <String>['documento.pdf'],
    );

    expect(await reader.read(), isNull);
  });
}
