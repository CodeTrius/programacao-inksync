import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:inksync/src/drive/google_drive_asset_service.dart';
import 'package:inksync/src/model/workspace_record.dart';
import 'package:inksync/src/model/ink_document.dart';
import 'package:inksync/src/storage/notebook_storage.dart';
import 'package:inksync/src/storage/offline_assets.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late NotebookStorage storage;
  const id = 'image-offline123';
  const key = 'image:$id';
  final bytes = utf8.encode('conteudo do arquivo de teste');
  int calls = 0;
  bool missing = false, mismatch = false, fail = false;
  late GoogleDriveAssetService service;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('inksync-offline-test-');
    storage = NotebookStorage(documentsDirectoryProvider: () async => dir);
    await storage.loadLibrary();
    await storage.saveImageAssetStream(id, Stream.value(bytes));
    await storage.saveResource(WorkspaceRecord(
        id: 'sticker',
        kind: 'sticker',
        title: 'Recorte',
        updatedAt: DateTime.now().toUtc(),
        data: {'assetId': id, 'width': 100, 'height': 100}));
    await storage.saveSyncBaseSnapshot(
        'test-user', await storage.exportSnapshot());
    calls = 0;
    missing = false;
    mismatch = false;
    fail = false;
    service = GoogleDriveAssetService(
        storage: storage,
        clientProvider: () async => MockClient((request) async {
              calls++;
              expect(request.method, 'GET',
                  reason: 'Nenhum pedido de exclusão remota é permitido');
              if (fail) return http.Response('offline', 503);
              if (request.url.queryParameters['alt'] == 'media') {
                return http.Response.bytes(bytes, 200,
                    headers: {'content-type': 'application/octet-stream'});
              }
              if (request.url.path.endsWith('/files')) {
                return http.Response(
                    jsonEncode({
                      'files': missing
                          ? []
                          : [
                              {'id': 'remote', 'name': 'inksync-$id.img'}
                            ]
                    }),
                    200,
                    headers: {'content-type': 'application/json'});
              }
              return http.Response(
                  jsonEncode({
                    'id': 'remote',
                    'name': 'inksync-$id.img',
                    'size': bytes.length.toString(),
                    'md5Checksum':
                        mismatch ? 'incorrect' : md5.convert(bytes).toString(),
                    'trashed': false
                  }),
                  200,
                  headers: {'content-type': 'application/json'});
            }));
  });
  tearDown(() async {
    service.dispose();
    await dir.delete(recursive: true);
  });
  test('libera apenas cópia local verificada e impede novo download automático',
      () async {
    final snapshot = await storage.exportSnapshot();
    await service.removeLocalCopy(key, userId: 'test-user');
    expect(await storage.findImageAsset(id), isNull);
    expect((await storage.loadOfflinePreferences())['download:$key'], isFalse);
    expect((await storage.loadResources()).single.deleted, isFalse);
    expect(jsonDecode(await storage.exportSnapshot())['pages'],
        jsonDecode(snapshot)['pages']);
    calls = 0;
    final synced = await service.synchronize();
    expect(synced.downloaded, 0);
    expect(calls, 0);
    await storage.setOfflinePreference('download:$key', true);
    final again = await service.synchronize();
    expect(again.downloaded, 1);
    expect(await (await storage.findImageAsset(id))!.readAsBytes(), bytes);
  });
  test('recusa liberar arquivo sem cópia remota', () async {
    missing = true;
    await expectLater(
        service.removeLocalCopy(key, userId: 'test-user'), throwsException);
    expect(await storage.findImageAsset(id), isNotNull);
  });
  test('recusa arquivo remoto com checksum diferente mesmo com tamanho igual',
      () async {
    mismatch = true;
    await expectLater(
        service.removeLocalCopy(key, userId: 'test-user'), throwsException);
    expect(await storage.findImageAsset(id), isNotNull);
    expect(await storage.loadOfflinePreferences(), isEmpty);
  });
  test('falha de rede nunca remove arquivo', () async {
    fail = true;
    await expectLater(
        service.removeLocalCopy(key, userId: 'test-user'), throwsException);
    expect(await storage.findImageAsset(id), isNotNull);
  });
  test(
      'fixado e alterações de metadados pendentes bloqueiam remoção antes da rede',
      () async {
    await storage.setOfflinePreference('pin:$key', true);
    await expectLater(
        service.removeLocalCopy(key, userId: 'test-user'), throwsException);
    expect(calls, 0);
    await storage.setOfflinePreference('pin:$key', false);
    final old = (await storage.loadResources()).single;
    await storage.saveResource(old.copyWith(title: 'Alteração pendente'));
    await expectLater(
        service.removeLocalCopy(key, userId: 'test-user'), throwsException);
    expect(calls, 0);
    expect(await storage.findImageAsset(id), isNotNull);
  });
  test('preferências offline são locais e não entram na sincronização',
      () async {
    await Future.wait([
      storage.setOfflinePreference('pin:$key', true),
      storage.setOfflinePreference('notebook:abc', true)
    ]);
    final prefs = await storage.loadOfflinePreferences();
    expect(prefs.length, 2);
    expect(
        await storage.exportSnapshot(), isNot(contains('offline-preferences')));
    final inventory = await OfflineAssets(storage).inventory();
    expect(inventory.assets.single.bytes, bytes.length);
    expect(OfflineAssets.isPinned(inventory.assets.single, prefs), isTrue);
    expect(
        OfflineAssets.shouldDownload(
            inventory.assets.single, {...prefs, 'download:$key': false}),
        isTrue);
  });
  test('áudio incompleto nunca é liberado', () async {
    const audioId = 'audio-incomplete';
    await storage.saveAudioAssetStream(audioId, Stream.value(bytes));
    await storage.saveResource(WorkspaceRecord(
        id: 'audio',
        kind: 'audio',
        title: 'Aula',
        updatedAt: DateTime.now().toUtc(),
        data: {'assetId': audioId, 'ready': false}));
    await storage.saveSyncBaseSnapshot(
        'test-user', await storage.exportSnapshot());
    await expectLater(
        service.removeLocalCopy('audio:$audioId', userId: 'test-user'),
        throwsException);
    expect(await storage.findAudioAsset(audioId), isNotNull);
    expect(calls, 0);
  });

  test(
      'arquivo usado em várias páginas conta uma vez e herda proteção do caderno',
      () async {
    final book = (await storage.loadLibrary()).notebooks.single;
    final other = await storage.createPage(book.id);
    for (final page in [book.pages.first, other]) {
      await storage.savePage(
          book.id,
          InkDocument(
              id: page.id,
              title: page.title,
              strokes: [],
              imageBlocks: const [
                InkImageBlock(
                    id: 'image-block',
                    assetId: id,
                    sourceName: 'Compartilhada',
                    dx: 20,
                    dy: 20,
                    width: 100,
                    height: 100)
              ],
              updatedAt: DateTime.now().toUtc()));
    }
    await storage.saveSyncBaseSnapshot(
        'test-user', await storage.exportSnapshot());
    await storage.setOfflinePreference('notebook:${book.id}', true);
    final inventory = await OfflineAssets(storage).inventory();
    expect(inventory.assets, hasLength(1));
    expect(inventory.notebookBytes(book.id),
        inventory.noteBytes[book.id]! + bytes.length);
    await expectLater(
        service.removeLocalCopy(key, userId: 'test-user'), throwsException);
    expect(calls, 0);
    expect(await storage.findImageAsset(id), isNotNull);
  });
}
