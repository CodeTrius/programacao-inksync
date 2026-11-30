import 'package:flutter/material.dart';
import '../editor/ink_controller.dart';
import '../model/ink_document.dart';
import '../model/workspace_record.dart';
import '../storage/notebook_storage.dart';

List<WorkspaceRecord> pageLayers(
        List<WorkspaceRecord> records, String pageId) =>
    records
        .where((r) => !r.deleted && r.kind == 'layer' && r.pageId == pageId)
        .toList();

void applyPageLayers(
    InkController ink, List<WorkspaceRecord> records, String pageId) {
  if (ink.isDrawing) return;
  final layers = pageLayers(records, pageId);
  ink.configureLayers(
      hidden: layers
          .where((r) => r.data['visible'] == false)
          .map((r) => r.data['layerId'] as String)
          .toSet(),
      locked: layers
          .where((r) => r.data['locked'] == true)
          .map((r) => r.data['layerId'] as String)
          .toSet());
}

InkDocument visibleDocument(InkDocument doc, List<WorkspaceRecord> records) {
  final hidden = pageLayers(records, doc.id)
      .where((r) => r.data['visible'] == false)
      .map((r) => r.data['layerId'])
      .toSet();
  return InkDocument(
      id: doc.id,
      title: doc.title,
      updatedAt: doc.updatedAt,
      strokes: doc.strokes.where((s) => !hidden.contains(s.layerId)).toList(),
      textBlocks:
          doc.textBlocks.where((s) => !hidden.contains(s.layerId)).toList(),
      imageBlocks:
          doc.imageBlocks.where((s) => !hidden.contains(s.layerId)).toList(),
      paperStyle: doc.paperStyle,
      paperColorValue: doc.paperColorValue,
      paper: doc.paper,
      pageWidth: doc.pageWidth,
      pageHeight: doc.pageHeight,
      pdfBackground: doc.pdfBackground);
}

class PageLayersDialog extends StatefulWidget {
  const PageLayersDialog(
      {required this.storage,
      required this.ink,
      required this.notebookId,
      required this.pageId,
      required this.onSaved,
      super.key});
  final NotebookStorage storage;
  final InkController ink;
  final String notebookId, pageId;
  final VoidCallback onSaved;
  @override
  State<PageLayersDialog> createState() => _PageLayersDialogState();
}

class _PageLayersDialogState extends State<PageLayersDialog> {
  List<WorkspaceRecord> layers = [];
  bool busy = true;
  String? error;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final records = await widget.storage.loadResources();
      if (!mounted) return;
      final saved = pageLayers(records, widget.pageId);
      final ids = {
        'default',
        widget.ink.activeLayerId,
        ...widget.ink.strokes.map((s) => s.layerId),
        ...widget.ink.textBlocks.map((s) => s.layerId),
        ...widget.ink.imageBlocks.map((s) => s.layerId),
        ...saved.map((r) => r.data['layerId'] as String)
      };
      setState(() {
        layers = ids
            .map((id) =>
                saved.where((r) => r.data['layerId'] == id).firstOrNull ??
                WorkspaceRecord(
                    id: 'layer-${widget.pageId}-$id',
                    kind: 'layer',
                    title: id == 'default'
                        ? 'Conteúdo principal'
                        : 'Camada importada',
                    pageId: widget.pageId,
                    notebookId: widget.notebookId,
                    updatedAt: DateTime.now().toUtc(),
                    data: {'layerId': id, 'visible': true, 'locked': false}))
            .toList();
        busy = false;
      });
      applyPageLayers(widget.ink, records, widget.pageId);
    } catch (_) {
      if (mounted) {
        setState(() {
          busy = false;
          error = 'Não foi possível carregar as camadas.';
        });
      }
    }
  }

  Future<void> _save(WorkspaceRecord record) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.storage.saveResource(record);
      widget.onSaved();
      await _load();
    } catch (_) {
      if (mounted) {
        setState(() {
          busy = false;
          error = 'Não foi possível salvar. Tente novamente.';
        });
      }
    }
  }

  Future<void> _name([WorkspaceRecord? existing]) async {
    final name = await showDialog<String>(
        context: context,
        builder: (_) =>
            _LayerNameDialog(initial: existing?.title ?? 'Nova camada'));
    if (name == null || !mounted) return;
    final id = WorkspaceRecord.newId('layer');
    await _save(existing?.copyWith(title: name) ??
        WorkspaceRecord(
            id: id,
            kind: 'layer',
            title: name,
            notebookId: widget.notebookId,
            pageId: widget.pageId,
            updatedAt: DateTime.now().toUtc(),
            data: {'layerId': id, 'visible': true, 'locked': false}));
    if (mounted && error == null && existing == null) {
      setState(() => widget.ink.chooseLayer(id));
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
          title: const Text('Camadas desta página'),
          content: SizedBox(
              width: 540,
              height: 380,
              child: Column(children: [
                const Text(
                    'Toque no nome para desenhar nesta camada. Ocultar não apaga conteúdo. Camadas bloqueadas não podem ser editadas.'),
                if (error != null)
                  Text(error!, style: const TextStyle(color: Colors.red)),
                if (busy) const LinearProgressIndicator(),
                Expanded(
                    child: ListView(children: [
                  for (final layer in layers)
                    ListTile(
                        selected:
                            widget.ink.activeLayerId == layer.data['layerId'],
                        title: Text(layer.title),
                        leading: Icon(
                            widget.ink.activeLayerId == layer.data['layerId']
                                ? Icons.radio_button_checked
                                : Icons.radio_button_off),
                        onTap: busy
                            ? null
                            : () => setState(() => widget.ink
                                .chooseLayer(layer.data['layerId'] as String)),
                        trailing: Wrap(children: [
                          IconButton(
                              tooltip: 'Renomear camada',
                              onPressed: busy ? null : () => _name(layer),
                              icon: const Icon(Icons.edit_outlined)),
                          IconButton(
                              tooltip: layer.data['visible'] == false
                                  ? 'Mostrar camada'
                                  : 'Ocultar camada',
                              onPressed: busy
                                  ? null
                                  : () => _save(layer.copyWith(data: {
                                        ...layer.data,
                                        'visible':
                                            layer.data['visible'] == false
                                      })),
                              icon: Icon(layer.data['visible'] == false
                                  ? Icons.visibility_off
                                  : Icons.visibility)),
                          IconButton(
                              tooltip: layer.data['locked'] == true
                                  ? 'Desbloquear camada'
                                  : 'Bloquear camada',
                              onPressed: busy
                                  ? null
                                  : () => _save(layer.copyWith(data: {
                                        ...layer.data,
                                        'locked': layer.data['locked'] != true
                                      })),
                              icon: Icon(layer.data['locked'] == true
                                  ? Icons.lock
                                  : Icons.lock_open)),
                        ])),
                ])),
                if (!widget.ink.canCreateObjects)
                  const Text(
                      'A camada ativa está oculta ou bloqueada. Selecione outra para escrever.'),
                if (widget.ink.hasSelection)
                  TextButton.icon(
                      onPressed: busy || !widget.ink.canCreateObjects
                          ? null
                          : () => setState(() => widget.ink
                              .moveSelectionToLayer(widget.ink.activeLayerId)),
                      icon: const Icon(Icons.drive_file_move_outline),
                      label: const Text('Mover seleção para a camada ativa')),
              ])),
          actions: [
            TextButton.icon(
                onPressed: busy ? null : _name,
                icon: const Icon(Icons.add),
                label: const Text('Criar camada')),
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Fechar'))
          ]);
}

class _LayerNameDialog extends StatefulWidget {
  const _LayerNameDialog({required this.initial});
  final String initial;
  @override
  State<_LayerNameDialog> createState() => _LayerNameDialogState();
}

class _LayerNameDialogState extends State<_LayerNameDialog> {
  late final text = TextEditingController(text: widget.initial);
  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
          title: const Text('Nome da camada'),
          content: TextField(controller: text, autofocus: true, maxLength: 80),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancelar')),
            FilledButton(
                onPressed: () {
                  if (text.text.trim().isNotEmpty) {
                    Navigator.pop(context, text.text.trim());
                  }
                },
                child: const Text('Salvar'))
          ]);
}
