import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as images;
import 'package:pdfrx/pdfrx.dart';
import '../model/ink_document.dart';
import '../model/notebook_library.dart';
import '../model/workspace_record.dart';
import '../storage/notebook_storage.dart';

class SharedInboxItem {
  SharedInboxItem(Map<Object?, Object?> data)
      : id = data['id'] as String,
        name = data['name'] as String,
        kind = data['kind'] as String?,
        path = data['path'] as String?,
        error = data['error'] as String?;
  final String id, name;
  final String? kind, path, error;
}

class SharedInboxService {
  static const channel = MethodChannel('inksync/shared_inbox');
  static final changes = ValueNotifier<int>(0);
  static bool _listening = false;
  static void listen() {
    if (_listening || !Platform.isAndroid) return;
    _listening = true;
    channel.setMethodCallHandler((call) async {
      if (call.method == 'changed') changes.value++;
    });
  }

  static Future<List<SharedInboxItem>> pending() async {
    if (!Platform.isAndroid) return [];
    final raw = await channel.invokeListMethod<Object?>('pending') ?? [];
    return raw.map((r) => SharedInboxItem(r as Map<Object?, Object?>)).toList();
  }

  static Future<void> dismiss(SharedInboxItem item) =>
      channel.invokeMethod<void>('dismiss', {'id': item.id});
}

List<int> parseSharedPdfPages(String input, int count) {
  if (input.trim().isEmpty) return List.generate(count, (i) => i + 1);
  final result = <int>{};
  for (final piece in input.split(',')) {
    final match = RegExp(r'^\s*(\d+)\s*(?:-\s*(\d+)\s*)?$').firstMatch(piece);
    if (match == null) throw const FormatException('Use páginas como 1, 3-5.');
    final first = int.parse(match[1]!), last = int.parse(match[2] ?? match[1]!);
    if (first < 1 || last > count || first > last) {
      throw FormatException('Escolha páginas entre 1 e $count.');
    }
    result.addAll(List.generate(last - first + 1, (i) => first + i));
  }
  return result.toList()..sort();
}

Future<List<int>> _imageSize(String path) async {
  final file = File(path);
  if (await file.length() > 150 * 1024 * 1024) {
    throw const FormatException('Imagem muito grande.');
  }
  final bytes = await file.readAsBytes();
  final decoder = images.findDecoderForData(bytes);
  final info = decoder?.startDecode(bytes);
  if (info == null ||
      info.width < 1 ||
      info.height < 1 ||
      info.width * info.height > 40000000) {
    throw const FormatException('Imagem inválida ou muito grande.');
  }
  return [info.width, info.height];
}

class SharedImportService {
  const SharedImportService(this.storage);
  final NotebookStorage storage;
  Future<List<String>> import(
      SharedInboxItem item, String notebookId, String? folderId,
      {Future<List<int>?> Function(int count)? selectPages}) async {
    if (!RegExp(r'^[a-f0-9-]{36}$').hasMatch(item.id) ||
        item.path == null ||
        !['pdf', 'image'].contains(item.kind)) {
      throw const FormatException('Entrada inválida.');
    }
    final key = 'share-import:${item.id}';
    var plan = await storage.loadDeviceState(key);
    if (plan['done'] == true) return (plan['created'] as List).cast<String>();
    if (plan.isNotEmpty &&
        (plan['notebookId'] != notebookId || plan['folderId'] != folderId)) {
      throw StateError(
          'Retome esta importação no caderno e pasta escolhidos anteriormente.');
    }
    final library = await storage.loadLibrary();
    final notebook =
        library.notebooks.where((n) => n.id == notebookId).firstOrNull;
    if (notebook == null ||
        (folderId != null && !notebook.folders.any((f) => f.id == folderId))) {
      throw StateError('Destino indisponível.');
    }
    final file = File(item.path!);
    final created = (plan['created'] as List? ?? []).cast<String>().toList();
    final assetId = '${item.kind}-share-${item.id}';
    final newPdfAsset =
        item.kind == 'pdf' && !await storage.hasPdfAsset(assetId);
    PdfDocument? pdf;
    try {
      if (item.kind == 'pdf') {
        await storage.savePdfAssetStream(assetId, file.openRead());
        pdf = await PdfDocument.openFile(
            (await storage.findPdfAsset(assetId))!.path);
      }
      final dimensions =
          item.kind == 'image' ? await compute(_imageSize, item.path!) : null;
      if (plan.isEmpty) {
        final pages = pdf == null
            ? [1]
            : (selectPages == null
                ? List.generate(pdf.pages.length, (i) => i + 1)
                : await selectPages(pdf.pages.length));
        if (pages == null || pages.isEmpty) return [];
        if (pdf != null && pages.any((p) => p < 1 || p > pdf!.pages.length)) {
          throw const FormatException('Páginas inválidas.');
        }
        plan = {
          'notebookId': notebookId,
          'folderId': folderId,
          'pages': pages,
          'created': created
        };
        await storage.saveDeviceState(key, plan);
      }
      if (item.kind == 'image') {
        await storage.saveImageAssetStream(assetId, file.openRead());
      }
      for (final number in (plan['pages'] as List).cast<int>()) {
        final id = 'share-${item.id}-$number';
        if (created.contains(id)) continue;
        final pdfPage = pdf?.pages[number - 1];
        final factor = dimensions == null
            ? 1.0
            : math.min(1240 / dimensions[0], 1740 / dimensions[1]);
        final document = InkDocument(
            id: id,
            title: pdf == null ? item.name : '${item.name} · $number',
            strokes: const [],
            updatedAt: DateTime.now().toUtc(),
            paperStyle: PaperStyle.blank,
            pdfBackground: pdfPage == null
                ? null
                : PdfPageBackground(
                    assetId: assetId,
                    pageNumber: number,
                    pageWidth: pdfPage.width,
                    pageHeight: pdfPage.height,
                    sourceName: item.name),
            imageBlocks: dimensions == null
                ? const []
                : [
                    InkImageBlock(
                        id: 'shared-image-${item.id}',
                        assetId: assetId,
                        sourceName: item.name,
                        dx: 80,
                        dy: 80,
                        width: dimensions[0] * factor,
                        height: dimensions[1] * factor)
                  ]);
        await storage.createPageFromTemplate(
            notebookId,
            WorkspaceRecord(
                id: 'shared-template',
                kind: 'template',
                title: document.title,
                updatedAt: DateTime.now().toUtc(),
                data: {'document': document.toJson()}),
            folderId: folderId,
            importedPageId: id);
        created.add(id);
        plan = {...plan, 'created': List<String>.of(created)};
        await storage.saveDeviceState(key, plan);
      }
      await storage.saveDeviceState(key, {...plan, 'done': true});
      return created;
    } finally {
      await pdf?.dispose();
      if (newPdfAsset &&
          plan.isEmpty &&
          !(await storage.referencedPdfAssetIds()).contains(assetId)) {
        await storage.discardPdfAsset(assetId);
      }
    }
  }
}

class SharedInboxScreen extends StatefulWidget {
  const SharedInboxScreen(
      {required this.storage, required this.onSaved, super.key});
  final NotebookStorage storage;
  final VoidCallback onSaved;
  @override
  State<SharedInboxScreen> createState() => _SharedInboxScreenState();
}

class _SharedInboxScreenState extends State<SharedInboxScreen> {
  List<SharedInboxItem> items = [];
  InkLibrary? library;
  String? notebookId, folderId, error;
  bool busy = false;
  @override
  void initState() {
    super.initState();
    SharedInboxService.changes.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    SharedInboxService.changes.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final next = await SharedInboxService.pending(),
          books = await widget.storage.loadLibrary();
      if (mounted) {
        setState(() {
          items = next;
          library = books;
          if (!books.notebooks.any((n) => n.id == notebookId)) {
            notebookId = books.notebooks.firstOrNull?.id;
            folderId = null;
          }
          final notebook =
              books.notebooks.where((n) => n.id == notebookId).firstOrNull;
          if (folderId != null &&
              !(notebook?.folders.any((f) => f.id == folderId) ?? false)) {
            folderId = null;
          }
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
            () => error = 'Não foi possível carregar os arquivos recebidos.');
      }
    }
  }

  Future<List<int>?> _pages(int count) => showDialog<List<int>>(
      context: context, builder: (_) => _SharedPagesDialog(count: count));
  Future<void> _import(SharedInboxItem item) async {
    if (busy || notebookId == null) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final pages = await SharedImportService(widget.storage)
          .import(item, notebookId!, folderId, selectPages: _pages);
      if (pages.isEmpty) return;
      widget.onSaved();
      await SharedInboxService.dismiss(item);
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('${pages.length} página(s) importada(s).')));
      }
    } catch (e) {
      widget.onSaved();
      if (mounted) {
        setState(() => error = e is StateError
            ? e.message.toString()
            : 'Não foi possível concluir. O arquivo continua na caixa; tentar novamente retoma a importação sem duplicar páginas.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _discard(SharedInboxItem item) async {
    final yes = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
                title: const Text('Descartar da caixa de entrada?'),
                content: Text(item.name),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('Cancelar')),
                  TextButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('Descartar'))
                ]));
    if (yes != true || !mounted) return;
    setState(() => busy = true);
    try {
      await SharedInboxService.dismiss(item);
      await _load();
    } catch (_) {
      if (mounted) {
        setState(() => error = 'Não foi possível descartar esta cópia.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final notebook =
        library?.notebooks.where((n) => n.id == notebookId).firstOrNull;
    return PopScope(
        canPop: !busy,
        child: Scaffold(
            appBar: AppBar(title: const Text('Arquivos recebidos'), actions: [
              IconButton(
                  tooltip: 'Atualizar recebidos',
                  onPressed: busy ? null : _load,
                  icon: const Icon(Icons.refresh))
            ]),
            body: Column(children: [
              if (busy) const LinearProgressIndicator(),
              if (error != null)
                Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(error!,
                        style: const TextStyle(color: Colors.red))),
              Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(children: [
                    DropdownButtonFormField<String>(
                        key: ValueKey('notebook-$notebookId'),
                        initialValue: notebook?.id,
                        isExpanded: true,
                        decoration: const InputDecoration(
                            labelText: 'Caderno de destino'),
                        items: [
                          for (final n in library?.notebooks ?? <InkNotebook>[])
                            DropdownMenuItem(value: n.id, child: Text(n.title))
                        ],
                        onChanged: busy
                            ? null
                            : (id) => setState(() {
                                  notebookId = id;
                                  folderId = null;
                                })),
                    DropdownButtonFormField<String>(
                        key: ValueKey('folder-$notebookId-$folderId'),
                        initialValue: folderId ?? '',
                        isExpanded: true,
                        decoration: const InputDecoration(
                            labelText: 'Pasta de destino'),
                        items: [
                          const DropdownMenuItem(
                              value: '', child: Text('Raiz do caderno')),
                          for (final folder
                              in notebook?.folders ?? <InkPageFolder>[])
                            DropdownMenuItem(
                                value: folder.id, child: Text(folder.title))
                        ],
                        onChanged: busy
                            ? null
                            : (id) => setState(
                                () => folderId = id == '' ? null : id)),
                  ])),
              const Padding(
                  padding: EdgeInsets.all(8),
                  child: Text(
                      'PDFs e imagens recebidos pelo Compartilhar do Android. Nada é inserido sem sua confirmação.')),
              Expanded(
                  child: items.isEmpty
                      ? const Center(child: Text('Nenhum arquivo pendente.'))
                      : ListView(children: [
                          for (final item in items)
                            ListTile(
                                title: Text(item.name),
                                subtitle: Text(item.error ??
                                    (item.kind == 'pdf'
                                        ? 'PDF — escolher páginas ao importar'
                                        : 'Imagem — criar página com imagem editável')),
                                leading: Icon(item.kind == 'pdf'
                                    ? Icons.picture_as_pdf
                                    : Icons.image_outlined),
                                trailing: Wrap(children: [
                                  IconButton(
                                      tooltip: 'Importar arquivo',
                                      onPressed: busy ||
                                              item.error != null ||
                                              notebook == null
                                          ? null
                                          : () => _import(item),
                                      icon: const Icon(Icons.download)),
                                  IconButton(
                                      tooltip: 'Descartar arquivo recebido',
                                      onPressed:
                                          busy ? null : () => _discard(item),
                                      icon: const Icon(Icons.close))
                                ])),
                        ])),
            ])));
  }
}

class _SharedPagesDialog extends StatefulWidget {
  const _SharedPagesDialog({required this.count});
  final int count;
  @override
  State<_SharedPagesDialog> createState() => _SharedPagesDialogState();
}

class _SharedPagesDialogState extends State<_SharedPagesDialog> {
  final input = TextEditingController();
  String? error;
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
          title: Text('PDF com ${widget.count} páginas'),
          content: TextField(
              controller: input,
              decoration: InputDecoration(
                  labelText: 'Páginas: 1, 3-5',
                  helperText: 'Deixe vazio para importar todas.',
                  errorText: error)),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancelar')),
            FilledButton(
                onPressed: () {
                  try {
                    Navigator.pop(
                        context, parseSharedPdfPages(input.text, widget.count));
                  } on FormatException catch (e) {
                    setState(() => error = e.message);
                  }
                },
                child: const Text('Importar'))
          ]);
}
