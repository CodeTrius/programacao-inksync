import 'dart:io';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inksync/src/model/ink_document.dart';
import 'package:inksync/src/model/notebook_library.dart';
import 'package:inksync/src/model/workspace_record.dart';
import 'package:inksync/src/storage/notebook_storage.dart';
import 'package:inksync/src/sync/notebook_snapshot_merge.dart';
import 'package:inksync/src/workspace/note_audio.dart';
import 'package:inksync/src/workspace/notebook_tabs.dart';
import 'package:inksync/src/workspace/page_tools.dart';
import 'package:inksync/src/editor/ink_controller.dart';

WorkspaceRecord record(String id,
        {String kind = 'review', bool deleted = false, int clock = 1}) =>
    WorkspaceRecord(
        id: id,
        kind: kind,
        title: id,
        notebookId: 'book',
        pageId: 'page',
        updatedAt: DateTime.utc(2026, 10, 15, 0, 0, clock),
        deleted: deleted,
        data: {'x': 20, 'y': 30, 'width': 250, 'height': 80});

class _Recorder implements NoteRecorder {
  bool permitted = true, failStop = false;
  VoidCallback? onStart;
  int starts = 0, stops = 0;
  String? path;
  @override
  Future<bool> hasPermission() async => permitted;
  @override
  Future<void> start(String path) async {
    starts++;
    this.path = path;
    await File(path).writeAsBytes([1, 2, 3, 4]);
    onStart?.call();
  }

  @override
  Future<String?> stop() async {
    stops++;
    if (failStop) throw StateError('stop');
    return path;
  }

  @override
  Future<void> dispose() async {}
}

class _FailingStorage extends NotebookStorage {
  _FailingStorage(Directory dir)
      : super(documentsDirectoryProvider: () async => dir);
  bool failFinal = false;
  @override
  Future<void> saveResource(WorkspaceRecord record) {
    if (failFinal && record.data['ready'] == true) {
      throw const FileSystemException('disk');
    }
    return super.saveResource(record);
  }
}

class _MemoryStorage extends NotebookStorage {
  List<WorkspaceRecord> resources = [];
  @override
  Future<List<WorkspaceRecord>> loadResources() async => resources;
  @override
  Future<void> saveResource(WorkspaceRecord item) async {
    resources = WorkspaceRecord.merge(
        resources, [item.copyWith(updatedAt: DateTime.now().toUtc())]);
    resourceChanges.value++;
  }

  @override
  Future<InkLibrary> loadLibrary() async =>
      InkLibrary(updatedAt: DateTime.utc(2026), notebooks: [
        for (final id in ['a', 'b'])
          InkNotebook(
              id: id,
              title: 'Caderno $id',
              colorValue: 0,
              createdAt: DateTime.utc(2026),
              updatedAt: DateTime.utc(2026),
              pages: []),
      ]);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late NotebookStorage storage;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('inksync-workspace-');
    storage = NotebookStorage(documentsDirectoryProvider: () async => dir);
  });
  tearDown(() async {
    await dir.delete(recursive: true);
  });

  test('recursos mesclam inclusões offline e exclusão vence empate', () {
    final merged = WorkspaceRecord.merge(
        [record('a'), record('c')], [record('b'), record('a', deleted: true)]);
    expect(merged.map((r) => r.id), ['a', 'b', 'c']);
    expect(merged.first.deleted, isTrue);
    expect(
        jsonEncode(merged.map((r) => r.toJson()).toList()),
        jsonEncode(WorkspaceRecord.merge(
            [record('b'), record('a', deleted: true)],
            [record('c'), record('a')]).map((r) => r.toJson()).toList()));
  });

  test('dados de modelos são cópias imutáveis e têm ordem canônica', () {
    final nested = <String, Object?>{
      'b': 2,
      'a': <Object>[1]
    };
    final item = record('immutable').copyWith(data: {'nested': nested});
    (nested['a'] as List).add(2);
    expect((item.data['nested'] as Map)['a'], [1]);
    expect(() => ((item.data['nested'] as Map)['a'] as List).add(3),
        throwsUnsupportedError);
    final reversed = record('immutable').copyWith(data: {
      'nested': {
        'a': [1],
        'b': 2
      }
    });
    expect(jsonEncode(item.toJson()), jsonEncode(reversed.toJson()));
  });

  test('sair do aplicativo durante início do microfone encerra e salva',
      () async {
    final recorder = _Recorder();
    final session = NoteAudioSession(
        storage: storage, onSaved: () {}, recorderFactory: () => recorder);
    recorder.onStart =
        () => session.didChangeAppLifecycleState(AppLifecycleState.paused);
    await session.start('book', 'page', 'Aula');
    expect(session.recording, isFalse);
    expect(session.pending, isFalse);
    expect(recorder.stops, 1);
    expect((await storage.loadResources()).single.data['ready'], isTrue);
    session.dispose();
  });
  test('gravações simultâneas e snapshot antigo preservam recursos locais',
      () async {
    await storage.loadLibrary();
    final old = await storage.exportSnapshot();
    await Future.wait(
        [storage.saveResource(record('a')), storage.saveResource(record('b'))]);
    await storage.importSnapshot(old);
    expect((await storage.loadResources()).map((r) => r.id), ['a', 'b']);
    await storage.saveResource(record('a', deleted: true));
    final reopened =
        NotebookStorage(documentsDirectoryProvider: () async => dir);
    expect((await reopened.loadResources()).first.deleted, isTrue);
  });
  test('metadados entram na sincronização e uma exclusão não reaparece',
      () async {
    await storage.loadLibrary();
    final base = NotebookSnapshot.decode(await storage.exportSnapshot());
    final local = NotebookSnapshot(
        library: base.library,
        pages: base.pages,
        resources: [record('a'), record('b')]);
    final cloud = NotebookSnapshot(
        library: base.library,
        pages: base.pages,
        resources: [record('a', deleted: true, clock: 2)]);
    expect(local.hasSameActiveContent(base), isFalse);
    final merged =
        mergeNotebookSnapshots(base: base, local: local, cloud: cloud);
    expect(merged.resources, hasLength(2));
    expect(merged.resources.first.deleted, isTrue);
    final decoded = NotebookSnapshot.decode(merged.encode());
    expect(decoded.hasSameContent(merged), isTrue);
    expect(normalizeNotebookSnapshot(decoded).resources, hasLength(2));
  });
  test('modelo clona os IDs e preserva imagem após excluir a página original',
      () async {
    final notebook = (await storage.loadLibrary()).notebooks.single;
    final asset =
        await storage.importImageBytes(bytes: [1, 2, 3], sourceName: 'imagem');
    final doc = InkDocument(
        id: notebook.pages.single.id,
        title: 'Modelo',
        strokes: [
          InkStroke(
              id: 'stroke-original',
              colorValue: 0xFF000000,
              width: 3,
              points: const [
                InkPoint(dx: 40, dy: 40, pressure: 1, tilt: 0, timeMicros: 0)
              ])
        ],
        imageBlocks: [
          InkImageBlock(
              id: 'image-original',
              assetId: asset.id,
              sourceName: 'imagem',
              dx: 20,
              dy: 30,
              width: 100,
              height: 100)
        ],
        textBlocks: const [
          InkTextBlock(
              id: 'text-original', text: 'Título', dx: 50, dy: 60, width: 300)
        ],
        updatedAt: DateTime.now().toUtc());
    await storage.savePage(notebook.id, doc);
    final template = WorkspaceRecord(
        id: 'template-test',
        kind: 'template',
        title: 'Modelo',
        updatedAt: DateTime.now().toUtc(),
        data: {'document': doc.toJson()});
    await storage.saveResource(template);
    final copySummary =
        await storage.createPageFromTemplate(notebook.id, template);
    final copy = await storage.loadPage(copySummary.id);
    expect(copy.strokes.single.id, isNot(doc.strokes.single.id));
    expect(copy.textBlocks.single.id, isNot(doc.textBlocks.single.id));
    expect(copy.imageBlocks.single.id, isNot(doc.imageBlocks.single.id));
    expect(copy.imageBlocks.single.assetId, asset.id);
    await storage.deletePages(notebook.id, {doc.id, copy.id});
    expect(await storage.findImageAsset(asset.id), isNotNull);
  });
  test(
      'arquivo de áudio parcial fica fora do Drive e IDs rejeitam caminhos externos',
      () async {
    final id = WorkspaceRecord.newId('audio');
    await storage.saveResource(record(id, kind: 'audio')
        .copyWith(data: {'assetId': id, 'ready': false}));
    expect(await storage.referencedAudioAssetIds(), isEmpty);
    await storage.saveAudioAssetStream(id, Stream.value([1, 2, 3]));
    await storage.saveResource(record(id, kind: 'audio')
        .copyWith(data: {'assetId': id, 'ready': true}));
    expect(await storage.referencedAudioAssetIds(), {id});
    expect(await (await storage.findAudioAsset(id))!.readAsBytes(), [1, 2, 3]);
    await expectLater(
        storage.audioAssetFile('../outside'), throwsFormatException);
  });
  test('microfone exige permissão; gravação só sincroniza após parar',
      () async {
    final recorder = _Recorder()..permitted = false;
    final session = NoteAudioSession(
        storage: storage, onSaved: () {}, recorderFactory: () => recorder);
    await session.start('book', 'page', 'Aula');
    expect(recorder.starts, 0);
    expect(await storage.loadResources(), isEmpty);
    recorder.permitted = true;
    await session.start('book', 'page', 'Aula');
    expect(session.recording, isTrue);
    expect(await storage.referencedAudioAssetIds(), isEmpty);
    session.mark(notebookId: 'book', pageId: 'page', label: 'Questão');
    expect(await session.stop(), isTrue);
    expect(session.recording, isFalse);
    final record = (await storage.loadResources()).single;
    expect(record.data['ready'], isTrue);
    expect(record.data['markers'] as List, hasLength(1));
    expect(await storage.referencedAudioAssetIds(), hasLength(1));
    session.dispose();
  });
  test(
      'falha de salvamento mantém arquivo e permite repetir sem gravar novamente',
      () async {
    final failing = _FailingStorage(dir);
    final recorder = _Recorder();
    final session = NoteAudioSession(
        storage: failing, onSaved: () {}, recorderFactory: () => recorder);
    await session.start('book', 'page', 'Aula');
    failing.failFinal = true;
    expect(await session.stop(), isFalse);
    expect(session.pending, isTrue);
    expect(await File(recorder.path!).exists(), isTrue);
    failing.failFinal = false;
    expect(await session.stop(), isTrue);
    expect(recorder.stops, 1);
    session.dispose();
  });
  testWidgets('cartão cobre, revela e não altera os traços da página',
      (tester) async {
    final memory = _MemoryStorage();
    final ink = InkController();
    final controller = PageToolsController();
    final doc = InkDocument(
        id: 'page',
        title: 'Página',
        strokes: [],
        updatedAt: DateTime.utc(2026));
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: PageToolsHost(
                storage: memory,
                notebookId: 'book',
                document: doc,
                ink: ink,
                controller: controller,
                onSaved: () {},
                saveInk: () async => true,
                child: Builder(
                    builder: (context) => Stack(children: [
                          Positioned.fill(
                              child: Listener(
                                  onPointerDown: (e) {
                                    if (!PageToolsScope.blocksInk(
                                        context, 'page', e.localPosition)) {
                                      ink.begin(e);
                                    }
                                  },
                                  onPointerMove: ink.update,
                                  onPointerUp: ink.end,
                                  child:
                                      const ColoredBox(color: Colors.white))),
                          const PageToolsOverlay(
                              pageId: 'page', pageSize: Size(800, 600)),
                        ]))))));
    await tester.pumpAndSettle();
    final tools = tester.state<PageToolsState>(find.byType(PageToolsHost));
    tools.createReview();
    await tester.pump();
    await tester.dragFrom(const Offset(100, 120), const Offset(250, 100));
    await tester.pumpAndSettle();
    expect(memory.resources, hasLength(1));
    expect(memory.resources.single.kind, 'review');
    expect(ink.strokes, isEmpty);
    expect(find.text('Toque para revelar'), findsOneWidget);
    await tester.tap(find.text('Toque para revelar'));
    await tester.pump();
    expect(find.text('Toque para revelar'), findsNothing);
    tools.toggleReview();
    tools.toggleReview();
    await tester.pump();
    expect(find.text('Toque para revelar'), findsOneWidget);
    await memory
        .saveResource(record('audio-paging', kind: 'audio').copyWith(data: {
      'ready': true,
      'durationMs': 120000,
      'assetId': 'audio-paging',
      'markers': [
        for (int i = 0; i < 120; i++)
          {
            'ms': i * 1000,
            'label': 'Trecho $i',
            'notebookId': 'book',
            'pageId': 'page'
          }
      ],
    }));
    final library = tools.showLibrary(pageOnly: true);
    await tester.pumpAndSettle();
    expect(find.text('0:20 · Trecho 20'), findsNothing);
    for (int i = 0;
        i < 15 &&
            find.text('Mostrar mais trechos').hitTestable().evaluate().isEmpty;
        i++) {
      await tester.drag(find.byType(ListView).last, const Offset(0, -300));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('Mostrar mais trechos'));
    await tester.pumpAndSettle();
    expect(find.text('0:20 · Trecho 20'), findsOneWidget);
    await tester.tap(find.text('Fechar'));
    await tester.pumpAndSettle();
    await library;
    await tester.pumpWidget(const SizedBox());
    ink.dispose();
  });
  testWidgets(
      'abas preservam estado e bloqueiam troca quando o salvamento falha',
      (tester) async {
    final memory = _MemoryStorage();
    final saved = <String, int>{};
    final refresh = <String, int>{};
    bool fail = false;
    await tester.pumpWidget(MaterialApp(
        home: NotebookTabsScreen(
            storage: memory,
            initialTarget: const NotebookTarget('a', 'Caderno a'),
            onAutoSync: () async => null,
            builder: (target, sync) => _TabProbe(
                id: target.notebookId,
                save: () async {
                  saved.update(target.notebookId, (n) => n + 1,
                      ifAbsent: () => 1);
                  return !fail;
                },
                refresh: () async {
                  refresh.update(target.notebookId, (n) => n + 1,
                      ifAbsent: () => 1);
                }))));
    await tester.enterText(
        find.byKey(const ValueKey('input-a')), 'Texto mantido');
    await tester.tap(find.byTooltip('Nova aba'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Caderno b'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('input-b')).hitTestable(), findsOneWidget);
    expect(saved['a'], 1);
    fail = true;
    await tester.tap(find.text('Caderno a'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('input-b')).hitTestable(), findsOneWidget);
    fail = false;
    await tester.tap(find.text('Caderno a'));
    await tester.pumpAndSettle();
    expect(find.text('Texto mantido').hitTestable(), findsOneWidget);
    expect(refresh['a'], 1);
    await tester.pumpWidget(const SizedBox());
  });
}

class _TabProbe extends StatefulWidget {
  const _TabProbe(
      {required this.id, required this.save, required this.refresh});
  final String id;
  final Future<bool> Function() save;
  final Future<void> Function() refresh;
  @override
  State<_TabProbe> createState() => _TabProbeState();
}

class _TabProbeState extends State<_TabProbe> {
  final text = TextEditingController();
  WorkspaceTabSession? session;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    session = WorkspaceTabScope.of(context)!.session;
    session!.register(this, widget.save, refresh: widget.refresh);
  }

  @override
  void dispose() {
    session?.unregister(this);
    text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      body: TextField(key: ValueKey('input-${widget.id}'), controller: text));
}
