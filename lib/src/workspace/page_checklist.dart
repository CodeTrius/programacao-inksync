import 'package:flutter/material.dart';
import '../model/workspace_record.dart';
import '../storage/notebook_storage.dart';

List<WorkspaceRecord> checklistItems(
        List<WorkspaceRecord> records, String listId) =>
    records
        .where((r) =>
            !r.deleted && r.kind == 'check-item' && r.data['listId'] == listId)
        .toList()
      ..sort((a, b) {
        final order = checklistRank(a).compareTo(checklistRank(b));
        return order != 0 ? order : a.id.compareTo(b.id);
      });
double checklistRank(WorkspaceRecord item) {
  final value = item.data['rank'];
  return value is num && value.isFinite ? value.toDouble() : 0;
}

Rect checklistRect(WorkspaceRecord list, Size size) {
  double value(String key, double fallback) {
    final v = list.data[key];
    return v is num && v.isFinite ? v.toDouble() : fallback;
  }

  final width = value('width', 620)
      .clamp(100.0.clamp(0, size.width), size.width)
      .toDouble();
  final height = value('height', 420)
      .clamp(100.0.clamp(0, size.height), size.height)
      .toDouble();
  return Rect.fromLTWH(value('x', 80).clamp(0, size.width - width),
      value('y', 100).clamp(0, size.height - height), width, height);
}

class PageChecklistBlock extends StatelessWidget {
  const PageChecklistBlock(
      {required this.list,
      required this.items,
      required this.pageSize,
      required this.onEdit,
      required this.onToggle,
      super.key});
  final WorkspaceRecord list;
  final List<WorkspaceRecord> items;
  final Size pageSize;
  final VoidCallback onEdit;
  final ValueChanged<WorkspaceRecord> onToggle;
  @override
  Widget build(BuildContext context) => Positioned.fromRect(
      rect: checklistRect(list, pageSize),
      child: Material(
          color: const Color(0xFFFFF9DF),
          shape: RoundedRectangleBorder(
              side: const BorderSide(color: Color(0xFFD2BD62)),
              borderRadius: BorderRadius.circular(8)),
          clipBehavior: Clip.antiAlias,
          child: Column(children: [
            ListTile(
                dense: true,
                title: Text(list.title,
                    maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(
                    '${items.where((r) => r.data['done'] == true).length}/${items.length} concluídas'),
                trailing: IconButton(
                    tooltip: 'Editar lista de tarefas',
                    onPressed: onEdit,
                    icon: const Icon(Icons.edit_outlined))),
            Expanded(
                child: ListView(children: [
              for (final item in items)
                CheckboxListTile(
                  key: ValueKey('task-${item.id}'),
                  controlAffinity: ListTileControlAffinity.leading,
                  value: item.data['done'] == true,
                  onChanged: (_) => onToggle(item),
                  title: Text(item.title,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          decoration: item.data['done'] == true
                              ? TextDecoration.lineThrough
                              : null)),
                )
            ])),
          ])));
}

class ChecklistDialog extends StatefulWidget {
  const ChecklistDialog(
      {required this.storage,
      required this.list,
      required this.pageSize,
      required this.onSaved,
      super.key});
  final NotebookStorage storage;
  final WorkspaceRecord list;
  final Size pageSize;
  final VoidCallback onSaved;
  @override
  State<ChecklistDialog> createState() => _ChecklistDialogState();
}

class _ChecklistDialogState extends State<ChecklistDialog> {
  late WorkspaceRecord list = widget.list;
  List<WorkspaceRecord> items = [];
  final input = TextEditingController();
  bool busy = false;
  String? error;
  @override
  void initState() {
    super.initState();
    widget.storage.resourceChanges.addListener(_reload);
    _reload();
  }

  Future<void> _reload() async {
    try {
      final records = await widget.storage.loadResources();
      if (!mounted) return;
      setState(() {
        list = records.where((r) => r.id == list.id).firstOrNull ?? list;
        items = checklistItems(records, list.id);
      });
    } catch (_) {
      if (mounted) {
        setState(() => error = 'Não foi possível atualizar a lista.');
      }
    }
  }

  Future<void> save(WorkspaceRecord next, WorkspaceRecord? expected) async {
    if (busy || list.deleted) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.storage.saveResourceChecked(next, expected);
      widget.onSaved();
      await _reload();
    } catch (_) {
      if (mounted) {
        setState(() => error =
            'O item mudou ou não pôde ser salvo. Confira a lista e tente novamente.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> add() async {
    final title = input.text.trim();
    if (title.isEmpty || items.length >= 40) return;
    await save(
        WorkspaceRecord(
            id: WorkspaceRecord.newId('task'),
            kind: 'check-item',
            title: title,
            notebookId: list.notebookId,
            pageId: list.pageId,
            updatedAt: DateTime.now().toUtc(),
            data: {
              'listId': list.id,
              'done': false,
              'rank': items.isEmpty ? 0.0 : checklistRank(items.last) + 1
            }),
        null);
    if (error == null) input.clear();
  }

  Future<void> edit(WorkspaceRecord item) async {
    final text = TextEditingController(text: item.title);
    final title = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
                title: const Text('Editar tarefa'),
                content:
                    TextField(controller: text, maxLength: 500, maxLines: 4),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Cancelar')),
                  FilledButton(
                      onPressed: () {
                        if (text.text.trim().isNotEmpty) {
                          Navigator.pop(ctx, text.text.trim());
                        }
                      },
                      child: const Text('Salvar'))
                ]));
    // Keep the controller alive until the route has completed its closing animation.
    Future<void>.delayed(const Duration(seconds: 1), text.dispose);
    if (title != null && mounted) await save(item.copyWith(title: title), item);
  }

  Future<void> move(int oldIndex, int newIndex) async {
    if (newIndex < 0 || newIndex >= items.length) return;
    final order = List<WorkspaceRecord>.of(items);
    final item = order.removeAt(oldIndex);
    order.insert(newIndex, item);
    final before = newIndex == 0 ? null : checklistRank(order[newIndex - 1]);
    final after = newIndex == order.length - 1
        ? null
        : checklistRank(order[newIndex + 1]);
    final rank = before == null
        ? after! - 1
        : after == null
            ? before + 1
            : (before + after) / 2;
    await save(item.copyWith(data: {...item.data, 'rank': rank}), item);
  }

  @override
  void dispose() {
    widget.storage.resourceChanges.removeListener(_reload);
    input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
      canPop: !busy,
      child: AlertDialog(
        title: const Text('Lista de tarefas'),
        content: SizedBox(
            width: 600,
            height: 510,
            child: Column(children: [
              if (error != null)
                Text(error!, style: const TextStyle(color: Colors.red)),
              if (list.deleted)
                const Text('Esta lista foi removida em outro aparelho.'),
              const Text(
                  'Alterações são salvas imediatamente. Até 40 tarefas por lista.'),
              Row(children: [
                Expanded(
                    child: TextField(
                        controller: input,
                        enabled: !busy && !list.deleted,
                        maxLength: 500,
                        decoration:
                            const InputDecoration(labelText: 'Nova tarefa'),
                        onSubmitted: (_) => add())),
                IconButton(
                    tooltip: 'Adicionar tarefa',
                    onPressed: busy || list.deleted ? null : add,
                    icon: const Icon(Icons.add))
              ]),
              Expanded(
                  child: ListView.builder(
                      itemCount: items.length,
                      itemBuilder: (_, i) {
                        final item = items[i];
                        return ListTile(
                            title: Text(item.title,
                                maxLines: 2, overflow: TextOverflow.ellipsis),
                            onTap:
                                busy || list.deleted ? null : () => edit(item),
                            leading: Checkbox(
                                value: item.data['done'] == true,
                                onChanged: busy || list.deleted
                                    ? null
                                    : (_) => save(
                                        item.copyWith(data: {
                                          ...item.data,
                                          'done': item.data['done'] != true
                                        }),
                                        item)),
                            trailing:
                                Row(mainAxisSize: MainAxisSize.min, children: [
                              IconButton(
                                  tooltip: 'Subir tarefa',
                                  onPressed: busy || list.deleted || i == 0
                                      ? null
                                      : () => move(i, i - 1),
                                  icon: const Icon(Icons.arrow_upward)),
                              IconButton(
                                  tooltip: 'Descer tarefa',
                                  onPressed: busy ||
                                          list.deleted ||
                                          i == items.length - 1
                                      ? null
                                      : () => move(i, i + 1),
                                  icon: const Icon(Icons.arrow_downward)),
                              IconButton(
                                  tooltip: 'Excluir tarefa',
                                  onPressed: busy || list.deleted
                                      ? null
                                      : () => save(
                                          item.copyWith(deleted: true), item),
                                  icon: const Icon(Icons.delete_outline)),
                            ]));
                      })),
              if (!list.deleted)
                Wrap(spacing: 8, children: [
                  TextButton(
                      onPressed: busy ? null : () => edit(list),
                      child: const Text('Renomear lista')),
                  TextButton(
                      onPressed: busy
                          ? null
                          : () async {
                              final rect = checklistRect(list, widget.pageSize);
                              await save(
                                  list.copyWith(data: {
                                    ...list.data,
                                    'x': (rect.left + 80) >
                                            widget.pageSize.width - rect.width
                                        ? 0.0
                                        : rect.left + 80,
                                    'y': (rect.top + 80) >
                                            widget.pageSize.height - rect.height
                                        ? 0.0
                                        : rect.top + 80
                                  }),
                                  list);
                            },
                      child: const Text('Deslocar lista ↘')),
                ]),
            ])),
        actions: [
          TextButton(
              onPressed: busy || list.deleted
                  ? null
                  : () async {
                      final yes = await showDialog<bool>(
                          context: context,
                          builder: (ctx) => AlertDialog(
                                  title: const Text('Excluir esta lista?'),
                                  content: const Text(
                                      'Ela e suas tarefas deixarão de aparecer nos aparelhos sincronizados.'),
                                  actions: [
                                    TextButton(
                                        onPressed: () =>
                                            Navigator.pop(ctx, false),
                                        child: const Text('Cancelar')),
                                    TextButton(
                                        onPressed: () =>
                                            Navigator.pop(ctx, true),
                                        child: const Text('Excluir'))
                                  ]));
                      if (yes == true && mounted) {
                        await save(list.copyWith(deleted: true), list);
                        if (context.mounted && error == null) {
                          Navigator.pop(context);
                        }
                      }
                    },
              child: const Text('Excluir lista')),
          FilledButton(
              onPressed: busy ? null : () => Navigator.pop(context),
              child: const Text('Fechar')),
        ],
      ));
}
