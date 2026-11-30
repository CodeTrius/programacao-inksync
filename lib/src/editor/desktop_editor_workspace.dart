import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../interface/interface_settings.dart';
import '../model/notebook_library.dart';
import '../storage/notebook_storage.dart';
import '../storage/favorite_pen_store.dart';
import '../workspace/notebook_tabs.dart';
import 'ink_controller.dart';
import 'paper_picker_sheet.dart';
import 'pen_settings_sheet.dart';

class DesktopEditorWorkspace extends StatefulWidget {
  const DesktopEditorWorkspace(
      {required this.storage,
      required this.ink,
      required this.pageId,
      required this.child,
      super.key});
  final NotebookStorage storage;
  final InkController ink;
  final String? pageId;
  final Widget child;
  @override
  State<DesktopEditorWorkspace> createState() => _DesktopEditorWorkspaceState();
}

class _DesktopEditorWorkspaceState extends State<DesktopEditorWorkspace> {
  InkNotebook? notebook;
  bool navigation = true, properties = true;
  int generation = 0;
  String? error;
  @override
  void initState() {
    super.initState();
    widget.storage.snapshotImports.addListener(reload);
    widget.storage.libraryStructureChanges.addListener(reload);
    reload();
  }

  @override
  void didUpdateWidget(DesktopEditorWorkspace old) {
    super.didUpdateWidget(old);
    if (old.storage != widget.storage) {
      old.storage.snapshotImports.removeListener(reload);
      old.storage.libraryStructureChanges.removeListener(reload);
      widget.storage.snapshotImports.addListener(reload);
      widget.storage.libraryStructureChanges.addListener(reload);
    }
    if (old.pageId != widget.pageId || old.storage != widget.storage) reload();
  }

  @override
  void dispose() {
    widget.storage.snapshotImports.removeListener(reload);
    widget.storage.libraryStructureChanges.removeListener(reload);
    super.dispose();
  }

  void reload() {
    unawaited(_reload());
  }

  Future<void> _reload() async {
    final request = ++generation;
    try {
      final library = await widget.storage.loadLibrary();
      if (!mounted || request != generation) return;
      final matches = library.notebooks
          .where((n) => n.pages.any((p) => p.id == widget.pageId));
      setState(() {
        notebook = matches.isEmpty ? null : matches.first;
        error = null;
      });
    } catch (_) {
      if (mounted && request == generation) {
        setState(() => error = 'Não foi possível carregar as páginas.');
      }
    }
  }

  Future<void> open(InkPageSummary? page) async {
    final n = notebook, scope = WorkspaceTabScope.of(context);
    if (n == null || scope == null || page?.id == widget.pageId) return;
    try {
      await scope.open(NotebookTarget(
          n.id, page == null ? n.title : '${n.title} / ${page.title}',
          pageId: page?.id));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Não foi possível abrir a página.')));
      }
    }
  }

  Widget pageTile(InkPageSummary page) => ListTile(
      dense: true,
      selected: page.id == widget.pageId,
      leading: const Icon(Icons.description_outlined, size: 18),
      title: Text(page.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      onTap: () => open(page));
  @override
  Widget build(BuildContext context) {
    if (defaultTargetPlatform != TargetPlatform.windows &&
        defaultTargetPlatform != TargetPlatform.macOS &&
        defaultTargetPlatform != TargetPlatform.linux) {
      return widget.child;
    }
    return LayoutBuilder(builder: (context, box) {
      if (box.maxWidth < 1180 || WorkspaceTabScope.of(context) == null) {
        return widget.child;
      }
      final n = notebook, colors = Theme.of(context).colorScheme;
      return Row(children: [
        Material(
            color: colors.surface,
            child: SizedBox(
                width: navigation ? 210 : 48,
                child: Column(children: [
                  Row(children: [
                    IconButton(
                        tooltip: navigation
                            ? 'Recolher navegação'
                            : 'Mostrar navegação',
                        icon: const Icon(Icons.menu_open),
                        onPressed: () =>
                            setState(() => navigation = !navigation)),
                    if (navigation)
                      const Expanded(
                          child: Text('Páginas',
                              style: TextStyle(fontWeight: FontWeight.w600)))
                  ]),
                  if (navigation)
                    Expanded(
                        child: ListView(children: [
                      if (error != null)
                        ListTile(
                            title: Text(error!),
                            trailing: IconButton(
                                icon: const Icon(Icons.refresh),
                                onPressed: reload)),
                      if (n != null) ...[
                        ListTile(
                            leading: Icon(Icons.menu_book,
                                color: Color(n.colorValue)),
                            title: Text(n.title, maxLines: 2),
                            onTap: () => open(null)),
                        for (final p
                            in n.pages.where((p) => p.folderId == null))
                          pageTile(p),
                        for (final folder in n.folders)
                          ExpansionTile(
                              key: PageStorageKey('sidebar-${folder.id}'),
                              leading: const Icon(Icons.folder_outlined),
                              title: Text(folder.title),
                              initiallyExpanded: n.pages.any((p) =>
                                  p.id == widget.pageId &&
                                  p.folderId == folder.id),
                              children: [
                                for (final p in n.pages
                                    .where((p) => p.folderId == folder.id))
                                  pageTile(p)
                              ]),
                      ],
                    ])),
                  if (!navigation) const Spacer(),
                  const InterfaceThemeButton(),
                ]))),
        const VerticalDivider(width: 1),
        Expanded(child: widget.child),
        const VerticalDivider(width: 1),
        Material(
            color: colors.surface,
            child: SizedBox(
                width: properties ? 236 : 48,
                child: Column(children: [
                  Row(children: [
                    IconButton(
                        tooltip: properties
                            ? 'Recolher propriedades'
                            : 'Mostrar propriedades',
                        icon: const Icon(Icons.tune),
                        onPressed: () =>
                            setState(() => properties = !properties)),
                    if (properties)
                      const Expanded(
                          child: Text('Propriedades',
                              style: TextStyle(fontWeight: FontWeight.w600)))
                  ]),
                  if (properties)
                    Expanded(
                        child: ListenableBuilder(
                            listenable: widget.ink,
                            builder: (context, _) {
                              final ink = widget.ink,
                                  selected = ink.selectedImage;
                              return ListView(
                                  padding: const EdgeInsets.all(12),
                                  children: [
                                    if (selected != null) ...[
                                      const Text('Imagem selecionada',
                                          style: TextStyle(
                                              fontWeight: FontWeight.w600)),
                                      Text(selected.sourceName,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis),
                                      Text(
                                          '${selected.width.round()} × ${selected.height.round()}'),
                                      const SizedBox(height: 8),
                                      const Text(
                                          'Arraste a imagem para mover. Use os cantos para redimensionar.'),
                                      Wrap(children: [
                                        IconButton(
                                            tooltip: 'Diminuir imagem',
                                            icon: const Icon(Icons.remove),
                                            onPressed: () =>
                                                ink.scaleSelectedImage(.9)),
                                        IconButton(
                                            tooltip: 'Ampliar imagem',
                                            icon: const Icon(Icons.add),
                                            onPressed: () =>
                                                ink.scaleSelectedImage(1.1)),
                                        IconButton(
                                            tooltip: 'Girar imagem',
                                            icon:
                                                const Icon(Icons.rotate_right),
                                            onPressed: () =>
                                                ink.rotateSelectedImage(15))
                                      ]),
                                      OutlinedButton.icon(
                                          onPressed: ink.duplicateSelectedImage,
                                          icon: const Icon(Icons.copy),
                                          label: const Text('Duplicar imagem')),
                                      TextButton.icon(
                                          onPressed: ink.deleteSelectedImage,
                                          icon:
                                              const Icon(Icons.delete_outline),
                                          label: const Text('Excluir imagem')),
                                    ] else if (ink.hasSelection) ...[
                                      const Text('Objetos selecionados',
                                          style: TextStyle(
                                              fontWeight: FontWeight.w600)),
                                      Text(
                                          '${ink.selectedStrokeIds.length} traços · ${ink.selectedTextBlockIds.length} textos'),
                                      OutlinedButton.icon(
                                          onPressed: ink.duplicateSelection,
                                          icon: const Icon(Icons.copy),
                                          label:
                                              const Text('Duplicar seleção')),
                                      TextButton.icon(
                                          onPressed: ink.deleteSelection,
                                          icon:
                                              const Icon(Icons.delete_outline),
                                          label: const Text('Excluir seleção')),
                                    ] else
                                      const Text(
                                          'Selecione uma imagem ou use o laço para ver suas propriedades.'),
                                    const Divider(height: 28),
                                    ListTile(
                                        contentPadding: EdgeInsets.zero,
                                        leading:
                                            const Icon(Icons.draw_outlined),
                                        title: const Text('Canetas e pontas'),
                                        onTap: () => showPenSettingsSheet(
                                            context, ink,
                                            favorites:
                                                FavoritePenStore.shared)),
                                    if (ink.pdfBackground == null)
                                      ListTile(
                                          contentPadding: EdgeInsets.zero,
                                          leading: const Icon(
                                              Icons.description_outlined),
                                          title:
                                              const Text('Aparência da folha'),
                                          onTap: () => showPaperPickerSheet(
                                              context, ink)),
                                    const Divider(height: 28),
                                    const Text(
                                        'Duplo clique para digitar\nArraste o fundo para mover\nCtrl + rodinha para ampliar',
                                        style: TextStyle(fontSize: 12)),
                                  ]);
                            })),
                ]))),
      ]);
    });
  }
}
