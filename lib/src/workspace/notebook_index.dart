import 'package:flutter/material.dart';
import '../model/notebook_library.dart';
import '../model/workspace_record.dart';
import '../storage/notebook_storage.dart';
import 'notebook_tabs.dart';

List<WorkspaceRecord> notebookIndexEntries(
        List<WorkspaceRecord> records, String notebookId) =>
    records
        .where((r) =>
            !r.deleted && r.kind == 'index-entry' && r.notebookId == notebookId)
        .toList()
      ..sort((a, b) {
        final rank = indexRank(a).compareTo(indexRank(b));
        return rank == 0 ? a.id.compareTo(b.id) : rank;
      });
double indexRank(WorkspaceRecord r) {
  final rank = r.data['rank'];
  return rank is num && rank.isFinite ? rank.toDouble() : 0;
}

class NotebookIndexScreen extends StatefulWidget {
  const NotebookIndexScreen(
      {required this.storage,
      required this.notebookId,
      required this.onSaved,
      super.key});
  final NotebookStorage storage;
  final String notebookId;
  final VoidCallback onSaved;
  @override
  State<NotebookIndexScreen> createState() => _NotebookIndexScreenState();
}

class _NotebookIndexScreenState extends State<NotebookIndexScreen> {
  InkNotebook? notebook;
  List<WorkspaceRecord> entries = [];
  bool loading = true, busy = false;
  int generation = 0;
  String? error;
  @override
  void initState() {
    super.initState();
    widget.storage.resourceChanges.addListener(load);
    load();
  }

  @override
  void dispose() {
    widget.storage.resourceChanges.removeListener(load);
    super.dispose();
  }

  Future<void> load() async {
    final current = ++generation;
    try {
      final library = await widget.storage.loadLibrary();
      final records = await widget.storage.loadResources();
      if (!mounted || current != generation) return;
      setState(() {
        notebook = library.notebooks
            .where((n) => n.id == widget.notebookId)
            .firstOrNull;
        entries = notebookIndexEntries(records, widget.notebookId);
        loading = false;
        error = null;
      });
    } catch (_) {
      if (mounted && current == generation) {
        setState(() {
          loading = false;
          error = 'Não foi possível carregar o índice.';
        });
      }
    }
  }

  Future<void> write(WorkspaceRecord next, WorkspaceRecord? before) async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final current = (await widget.storage.loadLibrary())
          .notebooks
          .where((n) => n.id == widget.notebookId)
          .firstOrNull;
      if (current == null) throw StateError('Caderno indisponível.');
      if (!next.deleted &&
          !current.pages.any((p) => p.id == next.data['targetPageId'])) {
        throw StateError('A página de destino não está mais disponível.');
      }
      await widget.storage.saveResourceChecked(next, before);
      widget.onSaved();
      await load();
    } catch (_) {
      if (mounted) {
        setState(() => error =
            'Não foi possível salvar. O destino ou o índice pode ter mudado; atualize e tente novamente.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> edit([WorkspaceRecord? entry]) async {
    if (busy) return;
    await load();
    final n = notebook;
    if (!mounted || n == null) return;
    final result = await showDialog<({String title, String pageId, int level})>(
        context: context,
        builder: (_) => _IndexEntryDialog(notebook: n, entry: entry));
    if (result == null || !mounted) return;
    await write(
        WorkspaceRecord(
            id: entry?.id ?? WorkspaceRecord.newId('index'),
            kind: 'index-entry',
            title: result.title,
            notebookId: n.id,
            updatedAt: DateTime.now().toUtc(),
            data: {
              'targetPageId': result.pageId,
              'level': result.level,
              'rank': entry == null
                  ? (entries.isEmpty ? 0 : indexRank(entries.last) + 1)
                  : indexRank(entry),
            }),
        entry);
  }

  Future<void> remove(WorkspaceRecord entry) async {
    final yes = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
                title: const Text('Remover assunto do índice?'),
                content:
                    const Text('A página e suas anotações serão mantidas.'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('Cancelar')),
                  FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('Remover'))
                ]));
    if (yes == true && mounted) {
      await write(entry.copyWith(deleted: true), entry);
    }
  }

  Future<void> move(int i, int delta) async {
    final destination = i + delta;
    if (destination < 0 || destination >= entries.length || busy) return;
    final other = entries[destination];
    final outside = destination + delta;
    final rank = outside < 0 || outside >= entries.length
        ? indexRank(other) + delta
        : (indexRank(other) + indexRank(entries[outside])) / 2;
    final entry = entries[i];
    await write(entry.copyWith(data: {...entry.data, 'rank': rank}), entry);
  }

  @override
  Widget build(BuildContext context) => PopScope(
      canPop: !busy,
      child: Scaffold(
          appBar: AppBar(title: const Text('Índice do caderno'), actions: [
            IconButton(
                tooltip: 'Atualizar índice',
                onPressed: busy ? null : load,
                icon: const Icon(Icons.refresh))
          ]),
          floatingActionButton: notebook == null
              ? null
              : FloatingActionButton.extended(
                  onPressed: busy ? null : edit,
                  icon: const Icon(Icons.add),
                  label: const Text('Novo assunto')),
          body: Column(children: [
            if (loading || busy) const LinearProgressIndicator(),
            if (error != null)
              Padding(padding: const EdgeInsets.all(12), child: Text(error!)),
            const Padding(
                padding: EdgeInsets.all(12),
                child: Text(
                    'Organize assuntos e subassuntos. Cada entrada abre uma página deste caderno.')),
            Expanded(
                child: notebook == null && !loading
                    ? const Center(child: Text('Caderno indisponível.'))
                    : entries.isEmpty
                        ? const Center(
                            child: Text('Adicione o primeiro assunto.'))
                        : ListView.builder(
                            padding: const EdgeInsets.only(bottom: 90),
                            itemCount: entries.length,
                            itemBuilder: (_, i) {
                              final e = entries[i];
                              final page = notebook?.pages
                                  .where((p) => p.id == e.data['targetPageId'])
                                  .firstOrNull;
                              final level = (e.data['level'] as num? ?? 0)
                                  .toInt()
                                  .clamp(0, 3);
                              return Padding(
                                  padding: EdgeInsets.only(left: 16.0 * level),
                                  child: ListTile(
                                      title: Text(e.title),
                                      subtitle: Text(page?.title ??
                                          'Página removida ou indisponível'),
                                      leading: const Icon(Icons.segment),
                                      onTap: busy || page == null
                                          ? null
                                          : () => Navigator.pop(
                                              context,
                                              NotebookTarget(
                                                  widget.notebookId, e.title,
                                                  pageId: page.id)),
                                      trailing: PopupMenuButton<String>(
                                          enabled: !busy,
                                          tooltip: 'Opções de ${e.title}',
                                          onSelected: (value) {
                                            switch (value) {
                                              case 'edit':
                                                edit(e);
                                              case 'up':
                                                move(i, -1);
                                              case 'down':
                                                move(i, 1);
                                              case 'delete':
                                                remove(e);
                                            }
                                          },
                                          itemBuilder: (_) => [
                                                const PopupMenuItem(
                                                    value: 'edit',
                                                    child:
                                                        Text('Editar assunto')),
                                                PopupMenuItem(
                                                    value: 'up',
                                                    enabled: i > 0,
                                                    child: const Text('Subir')),
                                                PopupMenuItem(
                                                    value: 'down',
                                                    enabled:
                                                        i < entries.length - 1,
                                                    child:
                                                        const Text('Descer')),
                                                const PopupMenuItem(
                                                    value: 'delete',
                                                    child: Text(
                                                        'Remover do índice')),
                                              ])));
                            })),
          ])));
}

class _IndexEntryDialog extends StatefulWidget {
  const _IndexEntryDialog({required this.notebook, this.entry});
  final InkNotebook notebook;
  final WorkspaceRecord? entry;
  @override
  State<_IndexEntryDialog> createState() => _IndexEntryDialogState();
}

class _IndexEntryDialogState extends State<_IndexEntryDialog> {
  late final title = TextEditingController(text: widget.entry?.title ?? '');
  late String? pageId = widget.notebook.pages
          .any((p) => p.id == widget.entry?.data['targetPageId'])
      ? widget.entry!.data['targetPageId'] as String
      : widget.notebook.pages.firstOrNull?.id;
  late int level =
      (widget.entry?.data['level'] as num? ?? 0).toInt().clamp(0, 3);
  @override
  void dispose() {
    title.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
          title: const Text('Assunto do índice'),
          content: SizedBox(
              width: 470,
              child: SingleChildScrollView(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                TextField(
                    controller: title,
                    maxLength: 120,
                    decoration:
                        const InputDecoration(labelText: 'Título do assunto')),
                DropdownButtonFormField<String>(
                    initialValue: pageId,
                    isExpanded: true,
                    decoration:
                        const InputDecoration(labelText: 'Página de destino'),
                    items: widget.notebook.pages
                        .map((p) => DropdownMenuItem(
                            value: p.id,
                            child:
                                Text(p.title, overflow: TextOverflow.ellipsis)))
                        .toList(),
                    onChanged: (v) => setState(() => pageId = v)),
                DropdownButton<int>(
                    value: level,
                    isExpanded: true,
                    items: [
                      for (var i = 0; i < 4; i++)
                        DropdownMenuItem(
                            value: i,
                            child: Text(i == 0
                                ? 'Assunto principal'
                                : 'Subassunto · nível $i'))
                    ],
                    onChanged: (v) => setState(() => level = v!)),
              ]))),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancelar')),
            FilledButton(
                onPressed: pageId == null
                    ? null
                    : () {
                        final name = title.text.trim();
                        Navigator.pop(context, (
                          title: name.isEmpty
                              ? widget.notebook.pages
                                  .firstWhere((p) => p.id == pageId)
                                  .title
                              : name,
                          pageId: pageId!,
                          level: level
                        ));
                      },
                child: const Text('Salvar'))
          ]);
}
