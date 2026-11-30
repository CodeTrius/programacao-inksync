import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inksync/src/model/ink_document.dart';
import 'package:inksync/src/model/notebook_library.dart';
import 'package:inksync/src/storage/notebook_storage.dart';

void main() {
  late Directory temporaryDirectory;
  late NotebookStorage storage;

  setUp(() async {
    temporaryDirectory =
        await Directory.systemTemp.createTemp('inksync-storage-test-');
    storage = NotebookStorage(
      documentsDirectoryProvider: () async => temporaryDirectory,
    );
  });

  tearDown(() async {
    if (await temporaryDirectory.exists()) {
      await temporaryDirectory.delete(recursive: true);
    }
  });

  test('migra a página da primeira versão sem perder traços', () async {
    final Directory legacyFolder =
        Directory('${temporaryDirectory.path}/InkSync');
    await legacyFolder.create(recursive: true);
    final InkDocument legacy = InkDocument(
      id: 'first-page',
      title: 'Anotação antiga',
      updatedAt: DateTime.utc(2026, 8, 26),
      strokes: <InkStroke>[
        InkStroke(
          id: 'stroke-1',
          colorValue: 0xFF202124,
          width: 3,
          points: const <InkPoint>[
            InkPoint(
              dx: 10,
              dy: 20,
              pressure: 0.5,
              tilt: 0,
              timeMicros: 1,
            ),
            InkPoint(
              dx: 15,
              dy: 25,
              pressure: 0.7,
              tilt: 0,
              timeMicros: 2,
            ),
          ],
        ),
      ],
    );
    await File('${legacyFolder.path}/first-page.ink.json')
        .writeAsString(legacy.encode());

    final InkLibrary library = await storage.loadLibrary();
    final InkPageSummary page = library.notebooks.single.pages.single;
    final InkDocument migrated = await storage.loadPage(page.id);

    expect(library.notebooks.single.title, 'Meu caderno');
    expect(page.title, 'Anotação antiga');
    expect(migrated.strokes, hasLength(1));
    expect(migrated.strokes.single.points, hasLength(2));
  });

  test('cria, renomeia, duplica e exclui páginas', () async {
    await storage.loadLibrary();
    final InkNotebook notebook = await storage.createNotebook(
      title: 'Estudos',
      colorValue: 0xFF2563EB,
    );
    final InkPageSummary second = await storage.createPage(notebook.id);

    await storage.renamePage(notebook.id, second.id, 'Matemática');
    final InkPageSummary copy =
        await storage.duplicatePage(notebook.id, second.id);
    InkLibrary library = await storage.loadLibrary();
    InkNotebook updated = library.notebooks
        .firstWhere((InkNotebook item) => item.id == notebook.id);

    expect(updated.pages, hasLength(3));
    expect(updated.pages[1].title, 'Matemática');
    expect(copy.title, 'Cópia de Matemática');

    for (final InkPageSummary page in List<InkPageSummary>.of(updated.pages)) {
      await storage.deletePage(notebook.id, page.id);
    }
    library = await storage.loadLibrary();
    updated = library.notebooks
        .firstWhere((InkNotebook item) => item.id == notebook.id);

    expect(updated.pages, hasLength(1));
    expect(updated.pages.single.title, 'Página 1');
    expect(await storage.loadPage(updated.pages.single.id), isA<InkDocument>());
  });

  test('reordena páginas e mantém a ordem depois de reabrir', () async {
    final InkNotebook notebook = (await storage.loadLibrary()).notebooks.single;
    final InkPageSummary first = notebook.pages.single;
    final InkPageSummary second = await storage.createPage(notebook.id);
    final InkPageSummary third = await storage.createPage(notebook.id);

    await storage.reorderPages(
      notebook.id,
      <String>[third.id, first.id, second.id],
    );

    InkNotebook reordered = (await storage.loadLibrary()).notebooks.single;
    expect(
      reordered.pages.map((InkPageSummary page) => page.id),
      <String>[third.id, first.id, second.id],
    );
    expect(reordered.pageOrder, <String>[third.id, first.id, second.id]);

    final NotebookStorage reopened = NotebookStorage(
      documentsDirectoryProvider: () async => temporaryDirectory,
    );
    reordered = (await reopened.loadLibrary()).notebooks.single;
    expect(
      reordered.pages.map((InkPageSummary page) => page.id),
      <String>[third.id, first.id, second.id],
    );
  });

  test('reordena apenas o grupo informado sem alterar páginas de PDF',
      () async {
    final InkNotebook notebook = (await storage.loadLibrary()).notebooks.single;
    final InkPageSummary first = notebook.pages.single;
    final InkPageSummary second = await storage.createPage(notebook.id);
    final InkPageSummary pdf = (await storage.createPdfPages(
      notebook.id,
      backgrounds: const <PdfPageBackground>[
        PdfPageBackground(
          assetId: 'pdf-order-123456',
          pageNumber: 1,
          pageWidth: 595,
          pageHeight: 842,
          sourceName: 'Ordem.pdf',
        ),
      ],
    ))
        .single;

    await storage.reorderPages(
      notebook.id,
      <String>[second.id, first.id],
    );

    final InkNotebook reordered =
        (await storage.loadLibrary()).notebooks.single;
    expect(
      reordered.pages
          .where((InkPageSummary page) => page.id != pdf.id)
          .map((InkPageSummary page) => page.id),
      <String>[second.id, first.id],
    );
    expect(reordered.pages.where((InkPageSummary page) => page.id == pdf.id),
        hasLength(1));
  });

  test('ler durante reordenação não recria a biblioteca', () async {
    final InkNotebook notebook = (await storage.loadLibrary()).notebooks.single;
    final InkPageSummary second = await storage.createPage(notebook.id);
    final List<String> ids = <String>[notebook.pages.single.id, second.id];
    await Future.wait<void>(<Future<void>>[
      () async {
        for (int index = 0; index < 20; index++) {
          await storage.reorderPages(
              notebook.id, index.isEven ? ids.reversed.toList() : ids);
        }
      }(),
      () async {
        for (int index = 0; index < 50; index++) {
          final InkNotebook read =
              (await storage.loadLibrary()).notebooks.single;
          expect(read.pages.map((page) => page.id).toSet(), ids.toSet());
        }
      }(),
    ]);
    expect((await storage.loadLibrary()).notebooks.single.pages, hasLength(2));
  });

  test('salva o modo de páginas escolhido para cada caderno', () async {
    final InkLibrary initial = await storage.loadLibrary();
    final InkNotebook notebook = initial.notebooks.single;

    expect(notebook.viewMode, NotebookViewMode.singlePage);

    await storage.setNotebookViewMode(
      notebook.id,
      NotebookViewMode.continuousVertical,
    );
    final InkNotebook updated = (await storage.loadLibrary())
        .notebooks
        .firstWhere((InkNotebook item) => item.id == notebook.id);

    expect(updated.viewMode, NotebookViewMode.continuousVertical);
    expect(
        InkLibrary.decode((await storage.loadLibrary()).encode())
            .notebooks
            .single
            .viewMode,
        NotebookViewMode.continuousVertical);
  });

  test('cria pasta, move páginas e preserva tamanho ao duplicar', () async {
    final InkNotebook notebook = (await storage.loadLibrary()).notebooks.single;
    final InkPageFolder folder = await storage.createFolder(
      notebook.id,
      'Matérias',
    );
    final InkPageSummary folderPage = await storage.createPage(
      notebook.id,
      folderId: folder.id,
    );
    await storage.movePagesToFolder(
      notebook.id,
      <String>{notebook.pages.single.id},
      folder.id,
    );
    await storage.resizePage(notebook.id, folderPage.id, 2800, 1200);
    final InkPageSummary copy =
        await storage.duplicatePage(notebook.id, folderPage.id);

    InkNotebook updated = (await storage.loadLibrary()).notebooks.single;
    expect(updated.folders.single.title, 'Matérias');
    expect(
      updated.pages.where((InkPageSummary page) => page.folderId == folder.id),
      hasLength(3),
    );
    expect(copy.folderId, folder.id);
    expect(
        (await storage.loadPage(copy.id)).canvasSize(), const Size(2800, 1200));

    await storage.movePagesToFolder(
      notebook.id,
      <String>{folderPage.id},
      null,
    );
    updated = (await storage.loadLibrary()).notebooks.single;
    expect(
      updated.pages
          .firstWhere((InkPageSummary page) => page.id == folderPage.id)
          .folderId,
      isNull,
    );
  });

  test('numera raiz e cada pasta sem contar as folhas de PDF', () async {
    final InkNotebook notebook = (await storage.loadLibrary()).notebooks.single;
    final InkPageSummary initialPage = notebook.pages.single;
    await storage.createPdfPages(
      notebook.id,
      backgrounds: List<PdfPageBackground>.generate(
        45,
        (int index) => PdfPageBackground(
          assetId: 'pdf-numbering-123456',
          pageNumber: index + 1,
          pageWidth: 595,
          pageHeight: 842,
          sourceName: 'Apostila.pdf',
        ),
      ),
    );
    await storage.deletePage(notebook.id, initialPage.id);
    final InkPageFolder folder =
        await storage.createFolder(notebook.id, 'Matérias');

    final InkPageSummary rootFirst = await storage.createPage(notebook.id);
    final InkPageSummary folderFirst = await storage.createPage(
      notebook.id,
      folderId: folder.id,
    );
    final InkPageSummary rootSecond = await storage.createPage(notebook.id);
    final InkPageSummary folderSecond = await storage.createPage(
      notebook.id,
      folderId: folder.id,
    );

    expect(rootFirst.title, 'Página 1');
    expect(rootSecond.title, 'Página 2');
    expect(folderFirst.title, 'Página 1');
    expect(folderSecond.title, 'Página 2');
    expect((await storage.loadPage(rootFirst.id)).title, 'Página 1');
    expect((await storage.loadPage(rootSecond.id)).title, 'Página 2');
  });

  test('caderno antigo sem modo salvo abre como página única', () {
    final InkLibrary legacy = InkLibrary.decode('''
      {
        "schemaVersion": 2,
        "updatedAt": "2026-08-30T12:00:00.000Z",
        "notebooks": [{
          "id": "legacy-notebook",
          "title": "Antigo",
          "color": 4284960932,
          "createdAt": "2026-08-30T12:00:00.000Z",
          "updatedAt": "2026-08-30T12:00:00.000Z",
          "pages": [{
            "id": "legacy-page",
            "title": "Página 1",
            "createdAt": "2026-08-30T12:00:00.000Z",
            "updatedAt": "2026-08-30T12:00:00.000Z"
          }]
        }]
      }
    ''');

    expect(legacy.notebooks.single.viewMode, NotebookViewMode.singlePage);
    expect(legacy.notebooks.single.pageOrder, <String>['legacy-page']);
  });

  test('exporta e importa um instantâneo sem perder os traços', () async {
    final InkNotebook notebook = await storage.createNotebook(
      title: 'Sincronizado',
      colorValue: 0xFF0F766E,
    );
    final InkPageSummary page = notebook.pages.single;
    final InkDocument document = InkDocument(
      id: page.id,
      title: page.title,
      updatedAt: DateTime.utc(2026, 8, 29, 12),
      paperStyle: PaperStyle.dotted,
      paperColorValue: 0xFFFFF8E7,
      strokes: <InkStroke>[
        InkStroke(
          id: 'stroke-cloud',
          colorValue: 0xFF202124,
          width: 4,
          points: const <InkPoint>[
            InkPoint(
              dx: 30,
              dy: 40,
              pressure: 0.8,
              tilt: 0.1,
              timeMicros: 10,
            ),
          ],
        ),
      ],
    );
    await storage.savePage(notebook.id, document);
    final String snapshot = await storage.exportSnapshot();

    final Directory importedDirectory =
        Directory('${temporaryDirectory.path}/imported');
    await importedDirectory.create();
    final NotebookStorage imported = NotebookStorage(
      documentsDirectoryProvider: () async => importedDirectory,
    );
    await imported.importSnapshot(snapshot);

    final InkLibrary library = await imported.loadLibrary();
    final InkNotebook importedNotebook = library.notebooks.firstWhere(
      (InkNotebook item) => item.id == notebook.id,
    );
    final InkDocument importedDocument =
        await imported.loadPage(importedNotebook.pages.single.id);

    expect(importedNotebook.title, 'Sincronizado');
    expect(importedDocument.strokes, hasLength(1));
    expect(importedDocument.strokes.single.id, 'stroke-cloud');
    expect(importedDocument.strokes.single.points.single.pressure, 0.8);
    expect(importedDocument.paperStyle, PaperStyle.dotted);
    expect(importedDocument.paperColorValue, 0xFFFFF8E7);
    expect(
      await Directory('${importedDirectory.path}/InkSync/backups').exists(),
      isFalse,
    );
  });

  test('salva o estado de sincronização por usuário', () async {
    await storage.saveSyncState('user-1', <String, Object?>{
      'remoteObjectId': 'snapshot-1',
      'lastSyncedContentUpdatedAt': '2026-08-29T12:00:00.000Z',
    });

    final Map<String, Object?>? state = await storage.loadSyncState('user-1');

    expect(state?['remoteObjectId'], 'snapshot-1');
    expect(
      state?['lastSyncedContentUpdatedAt'],
      '2026-08-29T12:00:00.000Z',
    );
  });

  test('salva a cópia-base usada pela mesclagem', () async {
    const String snapshot = '{"snapshotVersion":1}';

    await storage.saveSyncBaseSnapshot('user-1', snapshot);

    expect(await storage.loadSyncBaseSnapshot('user-1'), snapshot);
    expect(await storage.loadSyncBaseSnapshot('outro-user'), isNull);
  });

  test('mantém um identificador local para este aparelho', () async {
    expect(await storage.loadSyncDeviceId(), isNull);

    await storage.saveSyncDeviceId('windows-device-123456');

    expect(await storage.loadSyncDeviceId(), 'windows-device-123456');
  });

  test('armazena PDF, cria folhas e encontra os arquivos referenciados',
      () async {
    final InkNotebook notebook = await storage.createNotebook(
      title: 'PDFs',
      colorValue: 0xFF6750A4,
    );
    final File source = File('${temporaryDirectory.path}/apostila.pdf');
    await source.writeAsBytes(<int>[0x25, 0x50, 0x44, 0x46, 0x2D, 0x31]);

    final ImportedPdfAsset asset = await storage.importPdfAsset(
      source: source,
      sourceName: 'apostila.pdf',
    );
    final List<InkPageSummary> pages = await storage.createPdfPages(
      notebook.id,
      backgrounds: <PdfPageBackground>[
        PdfPageBackground(
          assetId: asset.id,
          pageNumber: 1,
          pageWidth: 595,
          pageHeight: 842,
          sourceName: asset.sourceName,
        ),
      ],
    );

    final InkDocument page = await storage.loadPage(pages.single.id);
    final Set<String> referenced = await storage.referencedPdfAssetIds();

    expect(await asset.file.exists(), isTrue);
    expect(page.pdfBackground?.assetId, asset.id);
    expect(referenced, contains(asset.id));
    expect(storage.assetChanges.value, greaterThan(0));
  });

  test('salva PDF baixado como stream e avisa a interface', () async {
    const String assetId = 'pdf-remote-123456';
    final int revision = storage.assetChanges.value;

    await storage.savePdfAssetStream(
      assetId,
      Stream<List<int>>.fromIterable(<List<int>>[
        <int>[0x25, 0x50, 0x44],
        <int>[0x46, 0x2D, 0x31],
      ]),
    );

    final File? saved = await storage.findPdfAsset(assetId);
    expect(saved, isNotNull);
    expect(
        await saved!.readAsBytes(), <int>[0x25, 0x50, 0x44, 0x46, 0x2D, 0x31]);
    expect(storage.assetChanges.value, revision + 1);
  });

  test('armazena imagem, preserva ao duplicar e remove só sem referências',
      () async {
    final InkNotebook notebook = await storage.createNotebook(
      title: 'Imagens',
      colorValue: 0xFF6750A4,
    );
    final File source = File('${temporaryDirectory.path}/foto.png');
    await source.writeAsBytes(<int>[1, 2, 3, 4]);
    final ImportedImageAsset asset = await storage.importImageAsset(
      source: source,
      sourceName: 'foto.png',
    );
    final InkPageSummary first = notebook.pages.single;
    final InkDocument original = await storage.loadPage(first.id);
    await storage.savePage(
      notebook.id,
      InkDocument(
        id: original.id,
        title: original.title,
        strokes: original.strokes,
        imageBlocks: <InkImageBlock>[
          InkImageBlock(
            id: 'image-block-123456',
            assetId: asset.id,
            sourceName: asset.sourceName,
            dx: 50,
            dy: 60,
            width: 300,
            height: 200,
          ),
        ],
        updatedAt: DateTime.now().toUtc(),
      ),
    );
    final InkPageSummary duplicate =
        await storage.duplicatePage(notebook.id, first.id);

    expect((await storage.loadPage(duplicate.id)).imageBlocks, hasLength(1));
    expect(await storage.referencedImageAssetIds(), contains(asset.id));

    await storage.deletePage(notebook.id, first.id);
    expect(await asset.file.exists(), isTrue);
    await storage.deletePage(notebook.id, duplicate.id);
    expect(await asset.file.exists(), isFalse);
    expect(await storage.referencedImageAssetIds(), isNot(contains(asset.id)));
  });

  test('armazena bytes de imagem colados e avisa a interface', () async {
    final int revision = storage.assetChanges.value;
    final ImportedImageAsset asset = await storage.importImageBytes(
      bytes: <int>[0x89, 0x50, 0x4E, 0x47],
      sourceName: 'Captura de tela.png',
    );

    expect(await asset.file.readAsBytes(), <int>[0x89, 0x50, 0x4E, 0x47]);
    expect(asset.sourceName, 'Captura de tela.png');
    expect(storage.assetChanges.value, revision + 1);
  });

  test('exclui várias páginas de uma vez e cria só uma página substituta',
      () async {
    final InkNotebook notebook = await storage.createNotebook(
      title: 'Seleção múltipla',
      colorValue: 0xFF2563EB,
    );
    await storage.createPage(notebook.id);
    await storage.createPage(notebook.id);
    InkNotebook current = (await storage.loadLibrary())
        .notebooks
        .firstWhere((InkNotebook item) => item.id == notebook.id);

    await storage.deletePages(
      notebook.id,
      current.pages.take(2).map((InkPageSummary page) => page.id).toSet(),
    );
    current = (await storage.loadLibrary())
        .notebooks
        .firstWhere((InkNotebook item) => item.id == notebook.id);
    expect(current.pages, hasLength(1));

    await storage.deletePages(
      notebook.id,
      current.pages.map((InkPageSummary page) => page.id).toSet(),
    );
    current = (await storage.loadLibrary())
        .notebooks
        .firstWhere((InkNotebook item) => item.id == notebook.id);

    expect(current.pages, hasLength(1));
    expect(current.pages.single.title, 'Página 1');
    expect(await storage.loadPage(current.pages.single.id), isA<InkDocument>());
  });

  test('remove o PDF local quando todas as folhas dele são excluídas',
      () async {
    final InkNotebook notebook = await storage.createNotebook(
      title: 'PDF descartável',
      colorValue: 0xFFD32F2F,
    );
    final File source = File('${temporaryDirectory.path}/material.pdf');
    await source.writeAsBytes(<int>[0x25, 0x50, 0x44, 0x46, 0x2D, 0x31]);
    final ImportedPdfAsset asset = await storage.importPdfAsset(
      source: source,
      sourceName: 'material.pdf',
    );
    final List<InkPageSummary> pages = await storage.createPdfPages(
      notebook.id,
      backgrounds: <PdfPageBackground>[
        PdfPageBackground(
          assetId: asset.id,
          pageNumber: 2,
          pageWidth: 595,
          pageHeight: 842,
          sourceName: asset.sourceName,
        ),
        PdfPageBackground(
          assetId: asset.id,
          pageNumber: 5,
          pageWidth: 595,
          pageHeight: 842,
          sourceName: asset.sourceName,
        ),
      ],
    );

    expect(pages.map((InkPageSummary page) => page.title), <String>[
      'material · 2',
      'material · 5',
    ]);
    await storage.deletePages(
      notebook.id,
      pages.map((InkPageSummary page) => page.id).toSet(),
    );

    expect(await asset.file.exists(), isFalse);
    expect(await storage.referencedPdfAssetIds(), isNot(contains(asset.id)));
    final InkNotebook current = (await storage.loadLibrary())
        .notebooks
        .firstWhere((InkNotebook item) => item.id == notebook.id);
    expect(current.pages, hasLength(1));
  });
}
