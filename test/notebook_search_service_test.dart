import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:inksync/src/model/ink_document.dart';
import 'package:inksync/src/model/notebook_library.dart';
import 'package:inksync/src/search/notebook_search_service.dart';
import 'package:inksync/src/storage/notebook_storage.dart';

void main() {
  late Directory temporaryDirectory;
  late NotebookStorage storage;

  setUp(() async {
    temporaryDirectory =
        await Directory.systemTemp.createTemp('inksync-search-test-');
    storage = NotebookStorage(
      documentsDirectoryProvider: () async => temporaryDirectory,
    );
  });

  tearDown(() async {
    if (await temporaryDirectory.exists()) {
      await temporaryDirectory.delete(recursive: true);
    }
  });

  test('encontra caderno, pasta, página e texto ignorando acentos', () async {
    final InkNotebook notebook = (await storage.loadLibrary()).notebooks.single;
    await storage.renameNotebook(notebook.id, 'Física aplicada');
    final InkPageFolder folder =
        await storage.createFolder(notebook.id, 'Cálculos úteis');
    final InkPageSummary page =
        await storage.createPage(notebook.id, folderId: folder.id);
    await storage.renamePage(notebook.id, page.id, 'Aula de Óptica');

    final InkDocument current = await storage.loadPage(page.id);
    await storage.savePage(
      notebook.id,
      InkDocument(
        id: current.id,
        title: current.title,
        strokes: current.strokes,
        textBlocks: const <InkTextBlock>[
          InkTextBlock(
            id: 'texto-busca',
            text: 'A refração altera a direção da luz.',
            dx: 100,
            dy: 120,
            width: 600,
          ),
        ],
        updatedAt: DateTime.now().toUtc(),
      ),
    );

    final NotebookSearchIndex index = await NotebookSearchIndex.build(
      storage,
      await storage.loadLibrary(),
    );

    expect(
      index.search('fisica').single.kind,
      NotebookSearchResultKind.notebook,
    );
    expect(
      index.search('calculos').single.kind,
      NotebookSearchResultKind.folder,
    );
    expect(index.search('optica').single.pageId, page.id);
    expect(index.search('refracao').single.pageId, page.id);
    expect(index.search('palavra inexistente'), isEmpty);
  });

  test('prioriza correspondência no título antes do conteúdo', () async {
    final InkNotebook notebook = (await storage.loadLibrary()).notebooks.single;
    await storage.renameNotebook(notebook.id, 'Biologia');
    final InkPageSummary page = notebook.pages.single;
    await storage.renamePage(notebook.id, page.id, 'Biologia celular');
    final InkDocument current = await storage.loadPage(page.id);
    await storage.savePage(
      notebook.id,
      InkDocument(
        id: current.id,
        title: current.title,
        strokes: current.strokes,
        textBlocks: const <InkTextBlock>[
          InkTextBlock(
            id: 'texto-secundario',
            text: 'Resumo geral de biologia.',
            dx: 80,
            dy: 80,
            width: 500,
          ),
        ],
        updatedAt: DateTime.now().toUtc(),
      ),
    );

    final NotebookSearchIndex index = await NotebookSearchIndex.build(
      storage,
      await storage.loadLibrary(),
    );
    final List<NotebookSearchResult> results = index.search('biologia');

    expect(results.first.kind, NotebookSearchResultKind.notebook);
    expect(results[1].kind, NotebookSearchResultKind.page);
  });
}
