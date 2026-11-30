import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import '../model/workspace_record.dart';
import '../model/notebook_library.dart';
import '../storage/notebook_storage.dart';
import 'notebook_tabs.dart';

String normalizeTag(String value) =>
    value.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
List<String> tagsForPage(Iterable<WorkspaceRecord> records, String pageId) =>
    records
        .where((r) => !r.deleted && r.kind == 'tag' && r.pageId == pageId)
        .map((r) => r.title)
        .toSet()
        .toList()
      ..sort();
WorkspaceRecord pageTag(String notebookId, String pageId, String text,
    {bool deleted = false}) {
  final tag = normalizeTag(text);
  if (tag.isEmpty || tag.length > 40) {
    throw const FormatException('Use de 1 a 40 caracteres.');
  }
  return WorkspaceRecord(
      id: 'tag-$pageId-${sha256.convert(utf8.encode(tag)).toString().substring(0, 20)}',
      kind: 'tag',
      title: tag,
      notebookId: notebookId,
      pageId: pageId,
      updatedAt: DateTime.now().toUtc(),
      deleted: deleted);
}

Future<void> editPageTags(BuildContext context, NotebookStorage storage,
    String notebookId, String pageId, VoidCallback onSaved) async {
  await showDialog<void>(
      context: context,
      builder: (_) => _PageTagDialog(
          storage: storage,
          notebookId: notebookId,
          pageId: pageId,
          onSaved: onSaved));
}

class _PageTagDialog extends StatefulWidget {
  const _PageTagDialog(
      {required this.storage,
      required this.notebookId,
      required this.pageId,
      required this.onSaved});
  final NotebookStorage storage;
  final String notebookId, pageId;
  final VoidCallback onSaved;
  @override
  State<_PageTagDialog> createState() => _PageTagDialogState();
}

class _PageTagDialogState extends State<_PageTagDialog> {
  final input = TextEditingController();
  late Future<List<WorkspaceRecord>> records = widget.storage.loadResources();
  bool busy = false;
  String? error;
  Future<void> _save(String name, bool deleted) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.storage.saveResource(
          pageTag(widget.notebookId, widget.pageId, name, deleted: deleted));
      widget.onSaved();
      if (mounted) {
        setState(() {
          records = widget.storage.loadResources();
          input.clear();
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => error =
            'Não foi possível salvar. Use uma etiqueta de até 40 caracteres.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
      canPop: !busy,
      child: AlertDialog(
        title: const Text('Etiquetas da página'),
        content: SizedBox(
            width: 440,
            height: 270,
            child: Column(children: [
              TextField(
                  controller: input,
                  maxLength: 40,
                  enabled: !busy,
                  decoration: const InputDecoration(labelText: 'Nova etiqueta'),
                  onSubmitted: (v) => _save(v, false)),
              if (error != null) Text(error!),
              Expanded(
                  child: FutureBuilder<List<WorkspaceRecord>>(
                      future: records,
                      builder: (_, snap) {
                        if (snap.hasError) {
                          return const Text(
                              'Não foi possível carregar as etiquetas.');
                        }
                        return SingleChildScrollView(
                            child: Wrap(spacing: 8, children: [
                          for (final tag
                              in tagsForPage(snap.data ?? [], widget.pageId))
                            InputChip(
                                label: Text(tag),
                                onDeleted:
                                    busy ? null : () => _save(tag, true)),
                        ]));
                      })),
            ])),
        actions: [
          TextButton(
              onPressed: busy ? null : () => Navigator.pop(context),
              child: const Text('Concluir')),
          FilledButton(
              onPressed: busy ? null : () => _save(input.text, false),
              child: const Text('Adicionar'))
        ],
      ));
}

class TagBrowserScreen extends StatefulWidget {
  const TagBrowserScreen({required this.storage, super.key});
  final NotebookStorage storage;
  @override
  State<TagBrowserScreen> createState() => _TagBrowserScreenState();
}

class _TagBrowserScreenState extends State<TagBrowserScreen> {
  late Future<(InkLibrary, List<WorkspaceRecord>)> data = _load();
  final selected = <String>{};
  String query = '';
  Future<(InkLibrary, List<WorkspaceRecord>)> _load() async => (
        await widget.storage.loadLibrary(),
        await widget.storage.loadResources()
      );
  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('Páginas por etiqueta')),
      body: FutureBuilder<(InkLibrary, List<WorkspaceRecord>)>(
          future: data,
          builder: (_, snap) {
            if (snap.hasError) {
              return Center(
                  child: TextButton(
                      onPressed: () => setState(() => data = _load()),
                      child: const Text('Tentar novamente')));
            }
            if (!snap.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final (library, records) = snap.data!;
            final pages = [
              for (final n in library.notebooks)
                for (final p in n.pages)
                  (n: n, p: p, tags: tagsForPage(records, p.id))
            ];
            final tags = pages.expand((p) => p.tags).toSet().toList()..sort();
            final found = pages
                .where((p) =>
                    p.tags.isNotEmpty &&
                    selected.every(p.tags.contains) &&
                    normalizeTag(
                            '${p.n.title} ${p.p.title} ${p.tags.join(" ")}')
                        .contains(normalizeTag(query)))
                .toList();
            return Column(children: [
              Padding(
                  padding: const EdgeInsets.all(12),
                  child: TextField(
                      decoration: const InputDecoration(
                          labelText: 'Buscar etiquetas ou páginas',
                          prefixIcon: Icon(Icons.search)),
                      onChanged: (v) => setState(() => query = v))),
              SizedBox(
                  height: 58,
                  child: ListView(scrollDirection: Axis.horizontal, children: [
                    for (final tag in tags)
                      Padding(
                          padding: const EdgeInsets.all(5),
                          child: FilterChip(
                              label: Text(tag),
                              selected: selected.contains(tag),
                              onSelected: (yes) => setState(() {
                                    if (yes) {
                                      selected.add(tag);
                                    } else {
                                      selected.remove(tag);
                                    }
                                  }))),
                  ])),
              if (selected.length > 1)
                const Text('Páginas com todas as etiquetas selecionadas'),
              Expanded(
                  child: found.isEmpty
                      ? const Center(
                          child: Text(
                              'Nenhuma página. Adicione etiquetas no editor.'))
                      : ListView.builder(
                          itemCount: found.length,
                          itemBuilder: (_, i) {
                            final item = found[i];
                            return ListTile(
                                leading: const Icon(Icons.sell_outlined),
                                title:
                                    Text('${item.n.title} / ${item.p.title}'),
                                subtitle: Text(item.tags.join(' · ')),
                                onTap: () => Navigator.pop(
                                    context,
                                    NotebookTarget(item.n.id, item.p.title,
                                        pageId: item.p.id)));
                          })),
            ]);
          }));
}
