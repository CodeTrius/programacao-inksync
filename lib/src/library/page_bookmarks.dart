import 'dart:async';

import 'package:flutter/material.dart';

import '../model/notebook_library.dart';
import '../storage/notebook_storage.dart';
import '../sync/back4app_sync_service.dart';

class PageBookmarkButton extends StatefulWidget {
  const PageBookmarkButton({
    required this.storage,
    required this.notebookId,
    required this.pageId,
    required this.onChanged,
    super.key,
  });

  final NotebookStorage storage;
  final String notebookId;
  final String pageId;
  final VoidCallback onChanged;

  @override
  State<PageBookmarkButton> createState() => _PageBookmarkButtonState();
}

class _PageBookmarkButtonState extends State<PageBookmarkButton> {
  InkPageSummary? _page;
  bool _busy = false;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    widget.storage.bookmarkChanges.addListener(_reload);
    _reload();
  }

  @override
  void didUpdateWidget(covariant PageBookmarkButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.storage != widget.storage) {
      oldWidget.storage.bookmarkChanges.removeListener(_reload);
      widget.storage.bookmarkChanges.addListener(_reload);
    }
    if (oldWidget.storage != widget.storage ||
        oldWidget.notebookId != widget.notebookId ||
        oldWidget.pageId != widget.pageId) {
      _page = null;
      _reload();
    }
  }

  Future<void> _reload() async {
    final int request = ++_request;
    try {
      final InkLibrary library = await widget.storage.loadLibrary();
      InkPageSummary? page;
      for (final InkNotebook notebook in library.notebooks) {
        if (notebook.id != widget.notebookId) continue;
        for (final InkPageSummary candidate in notebook.pages) {
          if (candidate.id == widget.pageId) page = candidate;
        }
      }
      if (mounted && request == _request) setState(() => _page = page);
    } catch (_) {
      // A missing page cannot be bookmarked; never create it again here.
      if (mounted && request == _request) setState(() => _page = null);
    }
  }

  Future<void> _edit() async {
    final InkPageSummary? page = _page;
    if (page == null || _busy) return;
    // Capture the target before the continuous editor changes its active page.
    final NotebookStorage storage = widget.storage;
    final String notebookId = widget.notebookId;
    final VoidCallback onChanged = widget.onChanged;
    setState(() => _busy = true);
    try {
      final _BookmarkEdit? edit = await showDialog<_BookmarkEdit>(
        context: context,
        builder: (_) => _BookmarkDialog(page: page),
      );
      if (edit == null) return;
      await storage.setPageBookmark(
        notebookId,
        page.id,
        isFavorite: edit.isFavorite,
        label: edit.label,
      );
      onChanged();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Não foi possível salvar o favorito. Tente novamente.'),
        ));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    widget.storage.bookmarkChanges.removeListener(_reload);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bool favorite = _page?.isFavorite ?? false;
    final String label = _page?.bookmarkLabel ?? '';
    return IconButton(
      tooltip: favorite
          ? label.isEmpty
              ? 'Editar favorito'
              : 'Editar favorito: $label'
          : 'Adicionar aos favoritos',
      onPressed: _page == null || _busy ? null : _edit,
      icon: Icon(
        favorite ? Icons.star_rounded : Icons.star_outline_rounded,
        color: favorite ? Theme.of(context).colorScheme.primary : null,
      ),
    );
  }
}

class _BookmarkEdit {
  const _BookmarkEdit(this.isFavorite, this.label);
  final bool isFavorite;
  final String label;
}

class _BookmarkDialog extends StatefulWidget {
  const _BookmarkDialog({required this.page});
  final InkPageSummary page;

  @override
  State<_BookmarkDialog> createState() => _BookmarkDialogState();
}

class _BookmarkDialogState extends State<_BookmarkDialog> {
  late final TextEditingController _label =
      TextEditingController(text: widget.page.bookmarkLabel);

  void _save() => Navigator.of(context).pop(_BookmarkEdit(true, _label.text));

  @override
  void dispose() {
    _label.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(
            widget.page.isFavorite ? 'Editar favorito' : 'Adicionar favorito'),
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(widget.page.title),
              const SizedBox(height: 16),
              TextField(
                controller: _label,
                maxLength: 120,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Nome do marcador (opcional)',
                  hintText: 'Ex.: Revisar, Exercícios, Capítulo 3',
                  border: OutlineInputBorder(),
                ),
                onSubmitted: (_) => _save(),
              ),
              const Text('O nome do marcador não altera o título da página.'),
            ],
          ),
        ),
        actions: <Widget>[
          if (widget.page.isFavorite)
            TextButton(
              onPressed: () =>
                  Navigator.of(context).pop(const _BookmarkEdit(false, '')),
              child: const Text('Remover favorito'),
            ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancelar'),
          ),
          FilledButton(onPressed: _save, child: const Text('Salvar')),
        ],
      );
}

class FavoritePageLocation {
  const FavoritePageLocation({required this.notebookId, required this.pageId});
  final String notebookId;
  final String pageId;
}

class PageFavoritesScreen extends StatefulWidget {
  const PageFavoritesScreen({
    required this.storage,
    required this.onLocalChanged,
    required this.onAutoSync,
    this.notebookId,
    super.key,
  });

  final NotebookStorage storage;
  final VoidCallback onLocalChanged;
  final Future<SyncOutcome?> Function() onAutoSync;
  final String? notebookId;

  @override
  State<PageFavoritesScreen> createState() => _PageFavoritesScreenState();
}

class _PageFavoritesScreenState extends State<PageFavoritesScreen>
    with WidgetsBindingObserver {
  InkLibrary? _library;
  bool _failed = false;
  bool _syncing = false;
  int _request = 0;
  Timer? _timer;
  String _query = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.storage.bookmarkChanges.addListener(_reload);
    _timer = Timer.periodic(const Duration(seconds: 10), (_) => _sync());
    _reload();
  }

  Future<void> _reload() async {
    final int request = ++_request;
    try {
      final InkLibrary library = await widget.storage.loadLibrary();
      if (!mounted || request != _request) return;
      setState(() {
        _library = library;
        _failed = false;
      });
    } catch (_) {
      if (mounted && request == _request) setState(() => _failed = true);
    }
  }

  Future<void> _sync() async {
    if (_syncing || !mounted) return;
    _syncing = true;
    try {
      await widget.onAutoSync();
    } catch (_) {
      // Favorites remain available offline, without sync notifications.
    } finally {
      _syncing = false;
      if (mounted) await _reload();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _sync();
  }

  @override
  void dispose() {
    _timer?.cancel();
    widget.storage.bookmarkChanges.removeListener(_reload);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final List<({InkNotebook notebook, InkPageSummary page, String path})>
        favorites = [
      for (final InkNotebook notebook in _library?.notebooks ?? <InkNotebook>[])
        if (widget.notebookId == null || widget.notebookId == notebook.id)
          for (final InkPageSummary page in notebook.pages)
            if (page.isFavorite)
              (
                notebook: notebook,
                page: page,
                path: <String>[
                  notebook.title,
                  for (final InkPageFolder folder in notebook.folders)
                    if (folder.id == page.folderId) folder.title,
                  page.title,
                ].join(' › ')
              ),
    ];
    final visible = favorites
        .where((entry) => '${entry.path} ${entry.page.bookmarkLabel}'
            .toLowerCase()
            .contains(_query.trim().toLowerCase()))
        .toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Favoritos')),
      body: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.all(16),
            child: TextField(
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Buscar marcador, página ou caderno',
                border: OutlineInputBorder(),
              ),
              onChanged: (String value) => setState(() => _query = value),
            ),
          ),
          Expanded(
              child: _failed
                  ? Center(
                      child: TextButton(
                          onPressed: _reload,
                          child: const Text(
                              'Não foi possível carregar. Tentar novamente')))
                  : _library == null
                      ? const Center(child: CircularProgressIndicator())
                      : RefreshIndicator(
                          onRefresh: _sync,
                          child: ListView.builder(
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
                            itemCount: visible.isEmpty ? 1 : visible.length,
                            itemBuilder: (BuildContext context, int index) {
                              if (visible.isEmpty) {
                                return Padding(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 64),
                                  child: Column(children: <Widget>[
                                    const Icon(Icons.star_outline_rounded,
                                        size: 48),
                                    const SizedBox(height: 16),
                                    Text(favorites.isEmpty
                                        ? 'Nenhuma página favorita'
                                        : 'Nenhum favorito encontrado'),
                                    if (favorites.isEmpty)
                                      const Padding(
                                        padding: EdgeInsets.all(12),
                                        child: Text(
                                            'Use a estrela nas páginas ou no editor para marcar seus trechos importantes.',
                                            textAlign: TextAlign.center),
                                      ),
                                  ]),
                                );
                              }
                              final entry = visible[index];
                              return Card(
                                key: ValueKey<String>(
                                    'favorite-${entry.page.id}'),
                                child: ListTile(
                                  title: Text(entry.page.bookmarkLabel.isEmpty
                                      ? entry.page.title
                                      : entry.page.bookmarkLabel),
                                  subtitle: Text(entry.path),
                                  trailing: PageBookmarkButton(
                                    storage: widget.storage,
                                    notebookId: entry.notebook.id,
                                    pageId: entry.page.id,
                                    onChanged: () {
                                      widget.onLocalChanged();
                                      _sync();
                                    },
                                  ),
                                  onTap: () => Navigator.of(context)
                                      .pop(FavoritePageLocation(
                                    notebookId: entry.notebook.id,
                                    pageId: entry.page.id,
                                  )),
                                ),
                              );
                            },
                          ),
                        )),
        ],
      ),
    );
  }
}
