import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inksync/src/model/ink_document.dart';
import 'package:inksync/src/model/notebook_library.dart';
import 'package:inksync/src/sync/notebook_snapshot_merge.dart';

void main() {
  final DateTime baseTime = DateTime.utc(2026, 8, 29, 10);
  final DateTime localTime = DateTime.utc(2026, 8, 29, 11);
  final DateTime cloudTime = DateTime.utc(2026, 8, 29, 12);

  test('rejeita páginas duplicadas sem sobrescrever conteúdo', () {
    final snapshot = _snapshot(updatedAt: baseTime, documents: [
      _document('page-main', baseTime, [_stroke('original')])
    ]);
    final payload = jsonDecode(snapshot.encode()) as Map<String, dynamic>;
    final documents = payload['pages'] as List<dynamic>;
    documents.add(_document('page-main', cloudTime, [_stroke('outro')]).toJson());
    expect(() => NotebookSnapshot.decode(jsonEncode(payload)), throwsFormatException);
  });

  test('decodifica instantâneo válido sem perder conteúdo', () {
    final snapshot = _snapshot(updatedAt: baseTime, documents: [
      _document('page-main', baseTime, [_stroke('original')])
    ]);
    expect(NotebookSnapshot.decode(snapshot.encode()).hasSameContent(snapshot), isTrue);
  });

  test('preserva folha personalizada ao receber traços mais recentes', () {
    const paper = PaperAppearance(
        spacing: 64, lineWidth: 2, template: PaperTemplate.cornell);
    final base = _snapshot(updatedAt: baseTime, documents: [
      _document('page-main', baseTime, [_stroke('base')])
    ]);
    final local = _snapshot(updatedAt: localTime, documents: [
      InkDocument(
          id: 'page-main',
          title: 'Página',
          updatedAt: localTime,
          strokes: [_stroke('base')],
          paper: paper,
          paperColorValue: 0xFFF0F5FF)
    ]);
    final cloud = _snapshot(updatedAt: cloudTime, documents: [
      _document('page-main', cloudTime, [_stroke('base'), _stroke('new')])
    ]);
    for (final merged in [
      mergeNotebookSnapshots(base: base, local: local, cloud: cloud),
      mergeNotebookSnapshots(base: base, local: cloud, cloud: local)
    ]) {
      expect(merged.pages['page-main']!.paper, paper);
      expect(merged.pages['page-main']!.paperColorValue, 0xFFF0F5FF);
      expect(
          merged.pages['page-main']!.strokes.map((s) => s.id), contains('new'));
    }
  });

  test('preserva camadas e grupos ao mesclar uma edição remota não relacionada',
      () {
    final original = _stroke('original');
    final image = _imageBlock('original-image');
    final grouped = InkStroke(
        id: original.id,
        colorValue: original.colorValue,
        width: original.width,
        points: original.points,
        layerId: 'camada-a',
        groupId: 'grupo-a');
    final base = _snapshot(updatedAt: baseTime, documents: [
      _document('page-main', baseTime, [original], imageBlocks: [image])
    ]);
    final local = _snapshot(updatedAt: localTime, documents: [
      _document('page-main', localTime, [
        grouped
      ], imageBlocks: [
        image.copyWith(layerId: 'camada-a', groupId: 'grupo-a')
      ])
    ]);
    final cloud = _snapshot(updatedAt: cloudTime, documents: [
      _document('page-main', cloudTime, [original, _stroke('remote-new')],
          imageBlocks: [image])
    ]);
    for (final pair in [(local, cloud), (cloud, local)]) {
      final merged =
          mergeNotebookSnapshots(base: base, local: pair.$1, cloud: pair.$2)
              .pages['page-main']!;
      expect(merged.strokes.firstWhere((s) => s.id == 'original').groupId,
          'grupo-a');
      expect(merged.strokes.firstWhere((s) => s.id == 'original').layerId,
          'camada-a');
      expect(merged.strokes.any((s) => s.id == 'remote-new'), isTrue);
      expect(merged.imageBlocks.single.groupId, 'grupo-a');
      expect(merged.imageBlocks.single.layerId, 'camada-a');
    }
  });

  test('combina traços feitos offline nos dois aparelhos', () {
    final NotebookSnapshot base = _snapshot(
      updatedAt: baseTime,
      documents: <InkDocument>[
        _document('page-main', baseTime, <InkStroke>[_stroke('base')]),
      ],
    );
    final NotebookSnapshot local = _snapshot(
      updatedAt: localTime,
      documents: <InkDocument>[
        _document(
          'page-main',
          localTime,
          <InkStroke>[_stroke('base'), _stroke('tablet')],
        ),
      ],
    );
    final NotebookSnapshot cloud = _snapshot(
      updatedAt: cloudTime,
      documents: <InkDocument>[
        _document(
          'page-main',
          cloudTime,
          <InkStroke>[_stroke('base'), _stroke('windows')],
        ),
      ],
    );

    final NotebookSnapshot merged = mergeNotebookSnapshots(
      base: base,
      local: local,
      cloud: cloud,
    );

    expect(
      merged.pages['page-main']!.strokes.map((InkStroke stroke) => stroke.id),
      <String>['base', 'tablet', 'windows'],
    );
  });

  test('combina imagens inseridas offline nos dois aparelhos', () {
    final NotebookSnapshot base = _snapshot(
      updatedAt: baseTime,
      documents: <InkDocument>[
        _document('page-main', baseTime, const <InkStroke>[]),
      ],
    );
    final NotebookSnapshot local = _snapshot(
      updatedAt: localTime,
      documents: <InkDocument>[
        _document(
          'page-main',
          localTime,
          const <InkStroke>[],
          imageBlocks: <InkImageBlock>[_imageBlock('tablet')],
        ),
      ],
    );
    final NotebookSnapshot cloud = _snapshot(
      updatedAt: cloudTime,
      documents: <InkDocument>[
        _document(
          'page-main',
          cloudTime,
          const <InkStroke>[],
          imageBlocks: <InkImageBlock>[_imageBlock('windows')],
        ),
      ],
    );

    final NotebookSnapshot merged = mergeNotebookSnapshots(
      base: base,
      local: local,
      cloud: cloud,
    );

    expect(
      merged.pages['page-main']!.imageBlocks
          .map((InkImageBlock block) => block.id),
      <String>['tablet', 'windows'],
    );
  });

  test('mantém imagem excluída mesmo quando a nuvem alterou a página', () {
    final InkImageBlock image = _imageBlock('to-delete');
    final NotebookSnapshot base = _snapshot(
      updatedAt: baseTime,
      documents: <InkDocument>[
        _document(
          'page-main',
          baseTime,
          const <InkStroke>[],
          imageBlocks: <InkImageBlock>[image],
        ),
      ],
    );
    final NotebookSnapshot local = _snapshot(
      updatedAt: localTime,
      documents: <InkDocument>[
        _document('page-main', localTime, const <InkStroke>[]),
      ],
    );
    final NotebookSnapshot cloud = _snapshot(
      updatedAt: cloudTime,
      documents: <InkDocument>[
        _document(
          'page-main',
          cloudTime,
          <InkStroke>[_stroke('cloud-change')],
          imageBlocks: <InkImageBlock>[image],
        ),
      ],
    );

    final NotebookSnapshot merged = mergeNotebookSnapshots(
      base: base,
      local: local,
      cloud: cloud,
    );

    expect(merged.pages['page-main']!.imageBlocks, isEmpty);
    expect(merged.deletedImageIds, contains('to-delete'));
    expect(
      NotebookSnapshot.decode(merged.encode()).deletedImageIds,
      contains('to-delete'),
    );
  });

  test('imagem excluída não retorna de uma cópia antiga sem base', () {
    final InkImageBlock staleImage = _imageBlock('deleted-image');
    final NotebookSnapshot local = _snapshot(
      updatedAt: localTime,
      documents: <InkDocument>[
        _document('page-main', localTime, const <InkStroke>[]),
      ],
      deletedImageIds: const <String>{'deleted-image'},
    );
    final NotebookSnapshot cloud = _snapshot(
      updatedAt: cloudTime,
      documents: <InkDocument>[
        _document(
          'page-main',
          cloudTime,
          const <InkStroke>[],
          imageBlocks: <InkImageBlock>[staleImage],
        ),
      ],
    );

    final NotebookSnapshot merged = mergeNotebookSnapshots(
      local: local,
      cloud: cloud,
    );

    expect(merged.pages['page-main']!.imageBlocks, isEmpty);
    expect(merged.deletedImageIds, contains('deleted-image'));
  });

  test('preserva páginas criadas nos dois aparelhos', () {
    final NotebookSnapshot base = _snapshot(
      updatedAt: baseTime,
      documents: <InkDocument>[
        _document('page-main', baseTime, <InkStroke>[_stroke('base')]),
      ],
    );
    final NotebookSnapshot local = _snapshot(
      updatedAt: localTime,
      documents: <InkDocument>[
        _document('page-main', baseTime, <InkStroke>[_stroke('base')]),
        _document('page-tablet', localTime, <InkStroke>[_stroke('tablet')]),
      ],
    );
    final NotebookSnapshot cloud = _snapshot(
      updatedAt: cloudTime,
      documents: <InkDocument>[
        _document('page-main', baseTime, <InkStroke>[_stroke('base')]),
        _document('page-windows', cloudTime, <InkStroke>[_stroke('windows')]),
      ],
    );

    final NotebookSnapshot merged = mergeNotebookSnapshots(
      base: base,
      local: local,
      cloud: cloud,
    );

    expect(
      merged.library.notebooks.single.pages
          .map((InkPageSummary page) => page.id),
      <String>['page-main', 'page-tablet', 'page-windows'],
    );
    expect(
        merged.pages.keys,
        containsAll(<String>[
          'page-main',
          'page-tablet',
          'page-windows',
        ]));
  });

  test('preserva a ordem manual e mescla conteúdo do outro aparelho', () {
    final List<InkDocument> baseDocuments = <InkDocument>[
      _document('page-a', baseTime, <InkStroke>[_stroke('a')]),
      _document('page-b', baseTime, <InkStroke>[_stroke('b')]),
      _document('page-c', baseTime, <InkStroke>[_stroke('c')]),
    ];
    final NotebookSnapshot base = _snapshot(
      updatedAt: baseTime,
      documents: baseDocuments,
    );
    final NotebookSnapshot local = _snapshot(
      updatedAt: localTime,
      documents: baseDocuments,
      pageOrder: const <String>['page-c', 'page-a', 'page-b'],
      pageOrderUpdatedAt: localTime,
    );
    final NotebookSnapshot cloud = _snapshot(
      updatedAt: cloudTime,
      documents: <InkDocument>[
        baseDocuments[0],
        _document(
          'page-b',
          cloudTime,
          <InkStroke>[_stroke('b'), _stroke('cloud-note')],
        ),
        baseDocuments[2],
      ],
      pageOrderUpdatedAt: baseTime,
    );

    final NotebookSnapshot merged = mergeNotebookSnapshots(
      base: base,
      local: local,
      cloud: cloud,
    );

    expect(
      merged.library.notebooks.single.pages
          .map((InkPageSummary page) => page.id),
      <String>['page-c', 'page-a', 'page-b'],
    );
    expect(
      merged.pages['page-b']!.strokes.map((InkStroke stroke) => stroke.id),
      <String>['b', 'cloud-note'],
    );
    expect(
      NotebookSnapshot.decode(merged.encode())
          .library
          .notebooks
          .single
          .pageOrder,
      <String>['page-c', 'page-a', 'page-b'],
    );
  });

  test('ordens simultâneas convergem e preservam páginas novas', () {
    final List<InkDocument> documents = <InkDocument>[
      _document('a', baseTime, const <InkStroke>[], title: 'Página 1'),
      _document('b', baseTime, const <InkStroke>[], title: 'Página 2'),
      _document('c', baseTime, const <InkStroke>[], title: 'Página 3'),
    ];
    final NotebookSnapshot tablet = _snapshot(
      updatedAt: localTime,
      documents: <InkDocument>[
        ...documents,
        _document('tablet-new', localTime, const <InkStroke>[]),
      ],
      pageOrder: const <String>['c', 'a', 'b', 'tablet-new'],
      pageOrderUpdatedAt: localTime,
    );
    final NotebookSnapshot windows = _snapshot(
      updatedAt: cloudTime,
      documents: <InkDocument>[
        ...documents,
        _document('windows-new', cloudTime, const <InkStroke>[]),
      ],
      pageOrder: const <String>['b', 'c', 'a', 'windows-new'],
      pageOrderUpdatedAt: localTime,
    );
    final NotebookSnapshot first =
        mergeNotebookSnapshots(local: tablet, cloud: windows);
    final NotebookSnapshot second =
        mergeNotebookSnapshots(local: windows, cloud: tablet);
    expect(first.library.notebooks.single.pageOrder,
        second.library.notebooks.single.pageOrder);
    expect(first.library.notebooks.single.pageOrder.toSet(),
        <String>{'a', 'b', 'c', 'tablet-new', 'windows-new'});
    expect(first.pages['a']!.title, 'Página 1');
    expect(first.pages['c']!.title, 'Página 3');
    final NotebookSnapshot repeated =
        mergeNotebookSnapshots(local: first, cloud: tablet);
    expect(repeated.library.notebooks.single.pageOrder,
        first.library.notebooks.single.pageOrder);
  });

  test('converge snapshots separados do tablet e do Windows', () {
    final NotebookSnapshot base = _snapshot(
      updatedAt: baseTime,
      documents: <InkDocument>[
        _document('page-main', baseTime, <InkStroke>[_stroke('base')]),
      ],
    );
    final NotebookSnapshot tablet = _snapshot(
      updatedAt: localTime,
      documents: <InkDocument>[
        _document('page-main', baseTime, <InkStroke>[_stroke('base')]),
        _document(
          'page-tablet',
          localTime,
          <InkStroke>[_stroke('tablet')],
        ),
      ],
    );
    final NotebookSnapshot windows = _snapshot(
      updatedAt: cloudTime,
      documents: <InkDocument>[
        _document('page-main', baseTime, <InkStroke>[_stroke('base')]),
        _document(
          'page-windows',
          cloudTime,
          <InkStroke>[_stroke('windows')],
        ),
      ],
    );

    final NotebookSnapshot publishedByTablet = mergeNotebookSnapshotCollection(
      base: base,
      local: tablet,
      remotes: const <NotebookSnapshot>[],
    );
    final NotebookSnapshot publishedByWindows = mergeNotebookSnapshotCollection(
      base: base,
      local: windows,
      remotes: <NotebookSnapshot>[publishedByTablet],
    );
    final NotebookSnapshot convergedTablet = mergeNotebookSnapshotCollection(
      base: base,
      local: tablet,
      remotes: <NotebookSnapshot>[
        publishedByWindows,
      ],
    );

    expect(
      publishedByWindows.pages.keys,
      containsAll(<String>['page-main', 'page-tablet', 'page-windows']),
    );
    expect(
      convergedTablet.pages.keys,
      containsAll(<String>['page-main', 'page-tablet', 'page-windows']),
    );
    expect(
      convergedTablet.library.notebooks.single.pages
          .map((InkPageSummary page) => page.id),
      <String>['page-main', 'page-tablet', 'page-windows'],
    );
  });

  test('mantém uma exclusão quando o outro aparelho não alterou a página', () {
    final InkDocument original =
        _document('page-old', baseTime, <InkStroke>[_stroke('base')]);
    final NotebookSnapshot base = _snapshot(
      updatedAt: baseTime,
      documents: <InkDocument>[original],
    );
    final NotebookSnapshot local = _snapshot(
      updatedAt: localTime,
      documents: <InkDocument>[
        _document(
          'page-replacement',
          localTime,
          <InkStroke>[_stroke('replacement')],
        ),
      ],
    );
    final NotebookSnapshot cloud = _snapshot(
      updatedAt: baseTime,
      documents: <InkDocument>[original],
    );

    final NotebookSnapshot merged = mergeNotebookSnapshots(
      base: base,
      local: local,
      cloud: cloud,
    );

    expect(merged.pages, isNot(contains('page-old')));
    expect(merged.pages, contains('page-replacement'));
  });

  test('não restaura página excluída a partir de uma cópia remota antiga', () {
    final InkDocument oldRemote =
        _document('page-old', baseTime, <InkStroke>[_stroke('base')]);
    final InkDocument lastMerged = _document(
      'page-old',
      localTime,
      <InkStroke>[_stroke('base'), _stroke('merged')],
    );
    final NotebookSnapshot base = _snapshot(
      updatedAt: localTime,
      documents: <InkDocument>[lastMerged],
    );
    final NotebookSnapshot local = _snapshot(
      updatedAt: cloudTime,
      documents: <InkDocument>[
        _document(
          'page-replacement',
          cloudTime,
          <InkStroke>[_stroke('replacement')],
        ),
      ],
    );
    final NotebookSnapshot staleCloud = _snapshot(
      updatedAt: baseTime,
      documents: <InkDocument>[oldRemote],
    );

    final NotebookSnapshot merged = mergeNotebookSnapshots(
      base: base,
      local: local,
      cloud: staleCloud,
    );

    expect(merged.pages, isNot(contains('page-old')));
    expect(merged.deletedPageIds, contains('page-old'));
    expect(merged.deletedPageTimes['page-old'], cloudTime);
    expect(merged.pages, contains('page-replacement'));
  });

  test('exclusão permanece ao mesclar cópias de vários aparelhos', () {
    final DateTime deletionTime = DateTime.utc(2026, 8, 29, 13);
    final InkDocument original =
        _document('page-old', baseTime, <InkStroke>[_stroke('base')]);
    final NotebookSnapshot base = _snapshot(
      updatedAt: baseTime,
      documents: <InkDocument>[original],
    );
    final NotebookSnapshot deletingDevice = _snapshot(
      updatedAt: deletionTime,
      documents: <InkDocument>[
        _document(
          'page-replacement',
          deletionTime,
          <InkStroke>[_stroke('replacement')],
        ),
      ],
    );
    final NotebookSnapshot staleDevice = _snapshot(
      updatedAt: baseTime,
      documents: <InkDocument>[original],
    );
    final NotebookSnapshot previouslyEditedDevice = _snapshot(
      updatedAt: cloudTime,
      documents: <InkDocument>[
        _document(
          'page-old',
          cloudTime,
          <InkStroke>[_stroke('base'), _stroke('older-edit')],
        ),
      ],
    );

    final NotebookSnapshot merged = mergeNotebookSnapshotCollection(
      base: base,
      local: deletingDevice,
      remotes: <NotebookSnapshot>[staleDevice, previouslyEditedDevice],
    );

    expect(merged.pages, isNot(contains('page-old')));
    expect(merged.deletedPageIds, contains('page-old'));
    expect(merged.deletedPageTimes['page-old'], deletionTime);
  });

  test('preserva uma página editada enquanto o outro aparelho a excluiu', () {
    final InkDocument original =
        _document('page-old', baseTime, <InkStroke>[_stroke('base')]);
    final NotebookSnapshot base = _snapshot(
      updatedAt: baseTime,
      documents: <InkDocument>[original],
    );
    final NotebookSnapshot local = _snapshot(
      updatedAt: localTime,
      documents: <InkDocument>[
        _document(
          'page-replacement',
          localTime,
          <InkStroke>[_stroke('replacement')],
        ),
      ],
    );
    final NotebookSnapshot cloud = _snapshot(
      updatedAt: cloudTime,
      documents: <InkDocument>[
        _document(
          'page-old',
          cloudTime,
          <InkStroke>[_stroke('base'), _stroke('windows')],
        ),
      ],
    );

    final NotebookSnapshot merged = mergeNotebookSnapshots(
      base: base,
      local: local,
      cloud: cloud,
    );

    expect(merged.pages, contains('page-old'));
    expect(merged.pages, contains('page-replacement'));
    expect(merged.deletedPageIds, isNot(contains('page-old')));
    expect(
      merged.pages['page-old']!.strokes.map((InkStroke stroke) => stroke.id),
      <String>['base', 'windows'],
    );
  });

  test('mescla conservadoramente quando ainda não existe uma cópia-base', () {
    final NotebookSnapshot local = _snapshot(
      notebookId: 'tablet-notebook',
      updatedAt: localTime,
      documents: <InkDocument>[
        _document('tablet-page', localTime, <InkStroke>[_stroke('tablet')]),
      ],
    );
    final NotebookSnapshot cloud = _snapshot(
      notebookId: 'windows-notebook',
      updatedAt: cloudTime,
      documents: <InkDocument>[
        _document('windows-page', cloudTime, <InkStroke>[_stroke('windows')]),
      ],
    );

    final NotebookSnapshot merged = mergeNotebookSnapshots(
      local: local,
      cloud: cloud,
    );

    expect(
      merged.library.notebooks.map((InkNotebook notebook) => notebook.id),
      <String>['tablet-notebook', 'windows-notebook'],
    );
    expect(merged.pages, hasLength(2));
  });

  test('ignora somente a data de exportação ao comparar snapshots', () {
    final NotebookSnapshot first = _snapshot(
      updatedAt: baseTime,
      exportedAt: baseTime,
      documents: <InkDocument>[
        _document('page-main', baseTime, <InkStroke>[_stroke('base')]),
      ],
    );
    final NotebookSnapshot second = NotebookSnapshot.decode(
      NotebookSnapshot(
        library: first.library,
        pages: first.pages,
        exportedAt: cloudTime,
      ).encode(),
    );

    expect(first.hasSameContent(second), isTrue);
  });

  test('distingue tombstones do conteúdo ativo', () {
    final NotebookSnapshot active = _snapshot(
      updatedAt: baseTime,
      documents: <InkDocument>[
        _document('page-main', baseTime, <InkStroke>[_stroke('base')]),
      ],
    );
    final NotebookSnapshot withTombstone = NotebookSnapshot(
      library: active.library,
      pages: active.pages,
      deletedPageIds: const <String>{'page-deleted'},
      deletedPageTimes: <String, DateTime>{'page-deleted': localTime},
    );
    final NotebookSnapshot decoded =
        NotebookSnapshot.decode(withTombstone.encode());

    expect(active.hasSameActiveContent(withTombstone), isTrue);
    expect(active.hasSameContent(withTombstone), isFalse);
    expect(decoded.deletedPageTimes['page-deleted'], localTime);
  });

  test('não apaga uma página ausente sem registro explícito de exclusão', () {
    final InkDocument original =
        _document('page-old', baseTime, <InkStroke>[_stroke('base')]);
    final NotebookSnapshot base = _snapshot(
      updatedAt: baseTime,
      documents: <InkDocument>[original],
    );
    final NotebookSnapshot local = _snapshot(
      updatedAt: baseTime,
      documents: <InkDocument>[original],
    );
    final NotebookSnapshot cloud = _snapshot(
      updatedAt: cloudTime,
      documents: <InkDocument>[
        _document('page-cloud', cloudTime, <InkStroke>[_stroke('cloud')]),
      ],
    );

    final NotebookSnapshot merged = mergeNotebookSnapshots(
      base: base,
      local: local,
      cloud: cloud,
    );

    expect(merged.pages, contains('page-old'));
    expect(merged.pages, contains('page-cloud'));
  });

  test('aplica uma exclusão explícita quando a página ficou inalterada', () {
    final InkDocument original =
        _document('page-old', baseTime, <InkStroke>[_stroke('base')]);
    final NotebookSnapshot base = _snapshot(
      updatedAt: baseTime,
      documents: <InkDocument>[original],
    );
    final NotebookSnapshot local = _snapshot(
      updatedAt: baseTime,
      documents: <InkDocument>[original],
    );
    final NotebookSnapshot cloud = _snapshot(
      updatedAt: cloudTime,
      deletedPageIds: const <String>{'page-old'},
      documents: <InkDocument>[
        _document('page-cloud', cloudTime, <InkStroke>[_stroke('cloud')]),
      ],
    );

    final NotebookSnapshot merged = mergeNotebookSnapshots(
      base: base,
      local: local,
      cloud: cloud,
    );

    expect(merged.pages, isNot(contains('page-old')));
    expect(merged.deletedPageIds, contains('page-old'));
  });

  test('ordena páginas pela criação e renumera apenas títulos automáticos', () {
    final NotebookSnapshot unordered = _snapshot(
      updatedAt: cloudTime,
      documents: <InkDocument>[
        _document(
          'page-late',
          cloudTime,
          <InkStroke>[_stroke('late')],
          title: 'Página 13',
        ),
        _document(
          'page-early',
          baseTime,
          <InkStroke>[_stroke('early')],
          title: 'Página 1',
        ),
        _document(
          'page-custom',
          localTime,
          <InkStroke>[_stroke('custom')],
          title: 'Reunião',
        ),
      ],
    );

    final NotebookSnapshot normalized = normalizeNotebookSnapshot(unordered);

    expect(
      normalized.library.notebooks.single.pages
          .map((InkPageSummary page) => page.id),
      <String>['page-early', 'page-custom', 'page-late'],
    );
    expect(normalized.pages['page-early']!.title, 'Página 1');
    expect(normalized.pages['page-custom']!.title, 'Reunião');
    expect(normalized.pages['page-late']!.title, 'Página 3');
  });

  test('mantém o papel da versão mais recente ao mesclar traços', () {
    final NotebookSnapshot local = _snapshot(
      updatedAt: localTime,
      documents: <InkDocument>[
        _document(
          'page-main',
          localTime,
          <InkStroke>[_stroke('tablet')],
          paperStyle: PaperStyle.ruled,
        ),
      ],
    );
    final NotebookSnapshot cloud = _snapshot(
      updatedAt: cloudTime,
      documents: <InkDocument>[
        _document(
          'page-main',
          cloudTime,
          <InkStroke>[_stroke('windows')],
          paperStyle: PaperStyle.grid,
          paperColorValue: 0xFFEEF7FF,
        ),
      ],
    );

    final InkDocument merged = mergeNotebookSnapshots(
      local: local,
      cloud: cloud,
    ).pages['page-main']!;

    expect(merged.paperStyle, PaperStyle.grid);
    expect(merged.paperColorValue, 0xFFEEF7FF);
    expect(
      merged.strokes.map((InkStroke stroke) => stroke.id),
      <String>['tablet', 'windows'],
    );
  });

  test('preserva texto do Windows enquanto o tablet adiciona traços offline',
      () {
    final NotebookSnapshot base = _snapshot(
      updatedAt: baseTime,
      documents: <InkDocument>[
        _document('page-main', baseTime, <InkStroke>[_stroke('base')]),
      ],
    );
    final NotebookSnapshot local = _snapshot(
      updatedAt: localTime,
      documents: <InkDocument>[
        _document(
          'page-main',
          localTime,
          <InkStroke>[_stroke('base')],
          plainText: 'Texto digitado no Windows',
        ),
      ],
    );
    final NotebookSnapshot cloud = _snapshot(
      updatedAt: cloudTime,
      documents: <InkDocument>[
        _document(
          'page-main',
          cloudTime,
          <InkStroke>[_stroke('base'), _stroke('tablet')],
        ),
      ],
    );

    final InkDocument merged = mergeNotebookSnapshots(
      base: base,
      local: local,
      cloud: cloud,
    ).pages['page-main']!;

    expect(merged.plainText, 'Texto digitado no Windows');
    expect(
      merged.strokes.map((InkStroke stroke) => stroke.id),
      <String>['base', 'tablet'],
    );
  });

  test('sincroniza pasta, movimentação e tamanho personalizado da página', () {
    final NotebookSnapshot base = _snapshot(
      updatedAt: baseTime,
      documents: <InkDocument>[
        _document('page-main', baseTime, <InkStroke>[_stroke('base')]),
      ],
    );
    final InkPageFolder folder = InkPageFolder(
      id: 'folder-study',
      title: 'Estudos',
      createdAt: localTime,
      updatedAt: localTime,
    );
    final NotebookSnapshot local = _snapshot(
      updatedAt: localTime,
      folders: <InkPageFolder>[folder],
      folderIds: const <String, String?>{'page-main': 'folder-study'},
      documents: <InkDocument>[
        _document(
          'page-main',
          localTime,
          <InkStroke>[_stroke('base')],
          pageWidth: 2800,
          pageHeight: 1200,
        ),
      ],
    );
    final NotebookSnapshot cloud = _snapshot(
      updatedAt: baseTime,
      documents: <InkDocument>[
        _document('page-main', baseTime, <InkStroke>[_stroke('base')]),
      ],
    );

    final NotebookSnapshot merged = mergeNotebookSnapshots(
      base: base,
      local: local,
      cloud: cloud,
    );

    expect(merged.library.notebooks.single.folders.single.title, 'Estudos');
    expect(
      merged.library.notebooks.single.pages.single.folderId,
      'folder-study',
    );
    expect(merged.pages['page-main']!.canvasSize(), const Size(2800, 1200));
  });
}

NotebookSnapshot _snapshot({
  String notebookId = 'notebook-main',
  required DateTime updatedAt,
  required List<InkDocument> documents,
  DateTime? exportedAt,
  Set<String> deletedPageIds = const <String>{},
  Set<String> deletedImageIds = const <String>{},
  Map<String, DateTime> deletedPageTimes = const <String, DateTime>{},
  List<InkPageFolder> folders = const <InkPageFolder>[],
  Map<String, String?> folderIds = const <String, String?>{},
  List<String>? pageOrder,
  DateTime? pageOrderUpdatedAt,
}) {
  final List<InkPageSummary> pages = documents
      .map((InkDocument document) => InkPageSummary(
            id: document.id,
            title: document.title,
            createdAt: document.updatedAt,
            updatedAt: document.updatedAt,
            folderId: folderIds[document.id],
          ))
      .toList();
  return NotebookSnapshot(
    library: InkLibrary(
      notebooks: <InkNotebook>[
        InkNotebook(
          id: notebookId,
          title: 'Caderno',
          colorValue: 0xFF6750A4,
          createdAt: pages.map((InkPageSummary page) => page.createdAt).reduce(
              (DateTime first, DateTime second) =>
                  first.isBefore(second) ? first : second),
          updatedAt: updatedAt,
          pages: pages,
          folders: folders,
          pageOrder: pageOrder,
          pageOrderUpdatedAt: pageOrderUpdatedAt,
        ),
      ],
      updatedAt: updatedAt,
    ),
    pages: <String, InkDocument>{
      for (final InkDocument document in documents) document.id: document,
    },
    deletedPageIds: deletedPageIds,
    deletedImageIds: deletedImageIds,
    deletedPageTimes: deletedPageTimes,
    exportedAt: exportedAt ?? updatedAt,
  );
}

InkDocument _document(
  String id,
  DateTime updatedAt,
  List<InkStroke> strokes, {
  String title = 'Página',
  PaperStyle paperStyle = PaperStyle.ruled,
  int paperColorValue = defaultPaperColorValue,
  String plainText = '',
  double pageWidth = defaultPageWidth,
  double pageHeight = defaultPageHeight,
  List<InkImageBlock> imageBlocks = const <InkImageBlock>[],
}) =>
    InkDocument(
      id: id,
      title: title,
      strokes: strokes,
      paperStyle: paperStyle,
      paperColorValue: paperColorValue,
      plainText: plainText,
      pageWidth: pageWidth,
      pageHeight: pageHeight,
      imageBlocks: imageBlocks,
      updatedAt: updatedAt,
    );

InkImageBlock _imageBlock(String id) => InkImageBlock(
      id: id,
      assetId: 'image-asset-$id',
      sourceName: '$id.png',
      dx: 100,
      dy: 120,
      width: 300,
      height: 200,
    );

InkStroke _stroke(String id) => InkStroke(
      id: id,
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
          dx: 12,
          dy: 22,
          pressure: 0.6,
          tilt: 0,
          timeMicros: 2,
        ),
      ],
    );
