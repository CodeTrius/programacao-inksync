import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../model/ink_document.dart';
import '../model/notebook_library.dart';
import '../pdf/pdf_clip_service.dart';
import '../storage/notebook_storage.dart';
import '../sync/back4app_sync_service.dart';
import 'notebook_ink_editor_screen.dart';
import 'pdf_region_selector.dart';

class StudyModeScreen extends StatefulWidget {
  const StudyModeScreen({
    required this.storage,
    required this.notebookId,
    required this.onLocalChanged,
    required this.onAutoSync,
    this.initialPdfAssetId,
    this.initialNotePageId,
    this.pdfClipService,
    super.key,
  });

  final NotebookStorage storage;
  final String notebookId;
  final String? initialPdfAssetId;
  final String? initialNotePageId;
  final PdfClipService? pdfClipService;
  final VoidCallback onLocalChanged;
  final Future<SyncOutcome?> Function() onAutoSync;

  @override
  State<StudyModeScreen> createState() => _StudyModeScreenState();
}

class _StudyModeScreenState extends State<StudyModeScreen>
    with WidgetsBindingObserver {
  final NotebookEditorController _notesController = NotebookEditorController();
  final NotebookEditorController _readerController = NotebookEditorController();
  final PdfRegionSelectionController _pdfSelection =
      PdfRegionSelectionController();
  InkNotebook? _notebook;
  List<InkPageSummary> _notes = [];
  Map<String, List<({InkPageSummary summary, PdfPageBackground background})>>
      _pdfs = {};
  String? _assetId;
  String? _pdfPageId;
  String? _noteId;
  bool _loading = true;
  bool _failed = false;
  bool _busy = false;
  bool _sendingClip = false;
  bool _syncing = false;
  Completer<void>? _syncFinished;
  bool _allowPop = false;
  double _split = 0.5;
  Axis? _axisOverride;
  Axis _currentAxis = Axis.horizontal;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _assetId = widget.initialPdfAssetId;
    _noteId = widget.initialNotePageId;
    _loadCatalog();
    // When a note is open its editor owns the save/sync cycle. Without a
    // note, keep the PDF and library synchronized using this timer instead.
    _timer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (_noteId == null && !_loading && !_busy) _syncFromEditor();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _noteId == null && !_busy) {
      _syncFromEditor();
    }
  }

  Future<void> _loadCatalog() async {
    try {
      final InkLibrary library = await widget.storage.loadLibrary();
      final InkNotebook notebook = library.notebooks.firstWhere(
        (InkNotebook notebook) => notebook.id == widget.notebookId,
      );
      final List<InkPageSummary> notes = [];
      final Map<String,
              List<({InkPageSummary summary, PdfPageBackground background})>>
          pdfs = {};
      for (final InkPageSummary page in notebook.pages) {
        try {
          final InkDocument document = await widget.storage.loadPage(page.id);
          final PdfPageBackground? background = document.pdfBackground;
          if (background == null) {
            notes.add(page);
          } else {
            (pdfs[background.assetId] ??= [])
                .add((summary: page, background: background));
          }
        } catch (_) {
          // A page whose content has not arrived is not a usable study target.
        }
      }
      for (final pages in pdfs.values) {
        pages.sort((a, b) {
          final int result =
              a.background.pageNumber.compareTo(b.background.pageNumber);
          return result != 0 ? result : a.summary.id.compareTo(b.summary.id);
        });
      }
      if (!mounted) return;
      setState(() {
        _notebook = notebook;
        _notes = notes;
        _pdfs = pdfs;
        if (!pdfs.containsKey(_assetId)) _assetId = pdfs.keys.firstOrNull;
        final pages = pdfs[_assetId];
        if (pages == null ||
            !pages.any((page) => page.summary.id == _pdfPageId)) {
          _pdfPageId = pages?.first.summary.id;
          _pdfSelection.setEnabled(false);
        }
        // Only validate the initial choice. An active editor is saved before
        // a later catalogue refresh replaces its page.
        if (_loading && !notes.any((page) => page.id == _noteId)) {
          _noteId = null;
        }
        _loading = false;
        _failed = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _failed = true;
        });
      }
    }
  }

  Future<SyncOutcome?> _syncFromEditor() async {
    if (_syncing || _busy || !mounted) return null;
    _syncing = true;
    final Completer<void> finished = Completer<void>();
    _syncFinished = finished;
    try {
      final SyncOutcome? result = await widget.onAutoSync();
      if (mounted &&
          (result == SyncOutcome.downloaded || result == SyncOutcome.merged)) {
        await _readerController.refreshReadOnly();
        if (_noteId == null) await _loadCatalog();
      }
      return result;
    } catch (_) {
      // Keep both panes usable offline. The regular sync cycle will retry.
      return null;
    } finally {
      _syncing = false;
      finished.complete();
      if (identical(_syncFinished, finished)) _syncFinished = null;
    }
  }

  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<bool> _saveNotes() async {
    await _syncFinished?.future;
    if (!mounted) return false;
    if (_noteId == null) return true;
    if (await _notesController.saveBeforeLeaving()) return true;
    _showError('Não foi possível salvar. Termine o traço e tente novamente.');
    return false;
  }

  Future<void> _close() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (!await _saveNotes() || !mounted) return;
      setState(() => _allowPop = true);
      Navigator.of(context).pop();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _pick(String title,
          List<({String id, String title, String? subtitle})> options) =>
      showDialog<String>(
        context: context,
        builder: (BuildContext context) => AlertDialog(
          title: Text(title),
          content: SizedBox(
            width: 460,
            height: math.min(380, MediaQuery.sizeOf(context).height * 0.55),
            child: options.isEmpty
                ? const Center(
                    child:
                        Text('Nenhuma página disponível. Use “Nova página”.'))
                : ListView.builder(
                    itemCount: options.length,
                    itemBuilder: (_, int index) {
                      final item = options[index];
                      return ListTile(
                        key: ValueKey<String>('study-choice-${item.id}'),
                        title: Text(item.title),
                        subtitle:
                            item.subtitle == null ? null : Text(item.subtitle!),
                        onTap: () => Navigator.of(context).pop(item.id),
                      );
                    },
                  ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Cancelar'))
          ],
        ),
      );

  String _folderTitle(InkPageSummary page) {
    for (final folder in _notebook?.folders ?? <InkPageFolder>[]) {
      if (folder.id == page.folderId) return folder.title;
    }
    return 'Páginas sem pasta';
  }

  Future<void> _chooseNote({bool create = false}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (!await _saveNotes() || !mounted) return;
      await _loadCatalog();
      if (!mounted || _failed) return;
      String? noteId;
      if (create) {
        final String? folder = await _pick('Criar anotações em', [
          (id: '', title: 'Páginas sem pasta', subtitle: null),
          for (final folder in _notebook!.folders)
            (id: folder.id, title: folder.title, subtitle: null),
        ]);
        if (folder == null || !mounted) return;
        final InkPageSummary page = await widget.storage.createPage(
          widget.notebookId,
          folderId: folder.isEmpty ? null : folder,
        );
        widget.onLocalChanged();
        noteId = page.id;
        await _loadCatalog();
      } else {
        noteId = await _pick('Escolher página de anotações', [
          for (final page in _notes)
            (id: page.id, title: page.title, subtitle: _folderTitle(page)),
        ]);
      }
      if (noteId != null && mounted && await _saveNotes() && mounted) {
        setState(() => _noteId = noteId);
      }
    } catch (_) {
      _showError('Não foi possível abrir a página de anotações.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _choosePdf() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (!await _saveNotes() || !mounted) return;
      await _loadCatalog();
      if (!mounted || _failed) return;
      final String? assetId = await _pick('Escolher PDF', [
        for (final entry in _pdfs.entries)
          (
            id: entry.key,
            title: entry.value.first.background.sourceName,
            subtitle: '${entry.value.length} página(s) importada(s)'
          ),
      ]);
      if (assetId == null || !mounted || assetId == _assetId) return;
      setState(() {
        _assetId = assetId;
        _pdfPageId = _pdfs[assetId]!.first.summary.id;
        _pdfSelection.setEnabled(false);
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _selectPdfPage(String id) {
    if (id == _pdfPageId) return;
    _pdfSelection.setEnabled(false);
    setState(() => _pdfPageId = id);
  }

  Future<void> _sendPdfClip() async {
    if (_busy || !_pdfSelection.canSend) return;
    if (_noteId == null) {
      _showError(
          'Escolha ou crie uma página de anotações para receber o recorte.');
      return;
    }
    final Rect region = _pdfSelection.region!;
    final background = _pdfs[_assetId]!
        .firstWhere((page) => page.summary.id == _pdfPageId)
        .background;
    setState(() {
      _busy = true;
      _sendingClip = true;
    });
    try {
      if (!await _saveNotes() || !mounted) return;
      final bytes =
          await (widget.pdfClipService ?? PdfClipService(widget.storage))
              .capture(background, region);
      if (!mounted) return;
      final bool saved = await _notesController.insertImageBytes(bytes,
          '${background.sourceName} - página ${background.pageNumber} - recorte.png');
      if (!mounted) return;
      _pdfSelection.setEnabled(false);
      _showError(saved
          ? 'Trecho inserido nas anotações.'
          : 'O recorte foi inserido, mas ainda não foi salvo. Tente salvar novamente antes de sair.');
    } on PdfClipFailure catch (error) {
      _showError(error.message);
    } catch (_) {
      _showError(
          'Não foi possível inserir o recorte. Sua seleção foi mantida para tentar novamente.');
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _sendingClip = false;
        });
      }
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _pdfSelection.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope<Object?>(
        canPop: _allowPop,
        onPopInvokedWithResult: (bool didPop, Object? result) {
          if (!didPop) _close();
        },
        child: Scaffold(
          resizeToAvoidBottomInset: false,
          appBar: AppBar(
            leading: IconButton(
                tooltip: 'Sair do modo de estudo',
                onPressed: _busy ? null : _close,
                icon: const Icon(Icons.arrow_back)),
            title: const Text('Modo de estudo',
                maxLines: 1, overflow: TextOverflow.ellipsis),
            actions: [
              IconButton(
                tooltip: 'Alternar disposição dos painéis',
                onPressed: _busy
                    ? null
                    : () => setState(() {
                          _axisOverride = _currentAxis == Axis.horizontal
                              ? Axis.vertical
                              : Axis.horizontal;
                          _split = 0.5;
                        }),
                icon: const Icon(Icons.splitscreen_outlined),
              ),
              IconButton(
                  tooltip: 'Dividir ao meio',
                  onPressed: () => setState(() => _split = 0.5),
                  icon: const Icon(Icons.align_horizontal_center)),
            ],
          ),
          body: AbsorbPointer(
            absorbing: _busy,
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _failed
                    ? Center(
                        child: TextButton(
                            onPressed: _loadCatalog,
                            child: const Text(
                                'Não foi possível abrir. Tentar novamente')))
                    : _pdfs.isEmpty
                        ? const Center(
                            child: Padding(
                            padding: EdgeInsets.all(32),
                            child: Text(
                                'Importe um PDF neste caderno para usar o modo de estudo.',
                                textAlign: TextAlign.center),
                          ))
                        : LayoutBuilder(builder:
                            (BuildContext context, BoxConstraints constraints) {
                            final Axis axis = _axisOverride ??
                                (constraints.maxWidth >= 800
                                    ? Axis.horizontal
                                    : Axis.vertical);
                            _currentAxis = axis;
                            final bool horizontal = axis == Axis.horizontal;
                            final double extent = math.max(
                                0,
                                (horizontal
                                        ? constraints.maxWidth
                                        : constraints.maxHeight) -
                                    18);
                            final double minimum =
                                math.min(horizontal ? 300 : 200, extent * 0.4);
                            final double first = (_split * extent)
                                .clamp(minimum,
                                    math.max(minimum, extent - minimum))
                                .toDouble();
                            return Flex(
                              direction: axis,
                              children: [
                                SizedBox(
                                    width: horizontal ? first : null,
                                    height: horizontal ? null : first,
                                    child: _pdfPane()),
                                Semantics(
                                  label:
                                      'Divisória ajustável. Arraste para redimensionar os painéis.',
                                  child: MouseRegion(
                                    cursor: horizontal
                                        ? SystemMouseCursors.resizeColumn
                                        : SystemMouseCursors.resizeRow,
                                    child: GestureDetector(
                                      key: const ValueKey<String>(
                                          'study-divider'),
                                      behavior: HitTestBehavior.opaque,
                                      onDoubleTap: () =>
                                          setState(() => _split = 0.5),
                                      onPanUpdate: (DragUpdateDetails details) {
                                        if (extent <= 0) return;
                                        setState(() => _split = ((_split *
                                                        extent +
                                                    (horizontal
                                                        ? details.delta.dx
                                                        : details.delta.dy)) /
                                                extent)
                                            .clamp(minimum / extent,
                                                1 - minimum / extent));
                                      },
                                      child: ColoredBox(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .surfaceContainerHighest,
                                        child: SizedBox(
                                            width: horizontal ? 18 : null,
                                            height: horizontal ? null : 18,
                                            child: Center(
                                                child: Icon(
                                                    horizontal
                                                        ? Icons.drag_indicator
                                                        : Icons.drag_handle,
                                                    size: 16))),
                                      ),
                                    ),
                                  ),
                                ),
                                Expanded(child: _notesPane()),
                              ],
                            );
                          }),
          ),
        ),
      );

  Widget _pdfPane() {
    final pages = _pdfs[_assetId]!;
    final int index = pages.indexWhere((page) => page.summary.id == _pdfPageId);
    final int selected = index < 0 ? 0 : index;
    return ClipRect(
      key: const ValueKey<String>('study-pdf-pane'),
      child: Column(children: [
        Material(
          color: Theme.of(context).colorScheme.surfaceContainerLow,
          child: Row(children: [
            IconButton(
                tooltip: 'Escolher PDF',
                onPressed: _choosePdf,
                icon: const Icon(Icons.picture_as_pdf_outlined)),
            IconButton(
                tooltip: 'Página anterior do PDF',
                onPressed: selected == 0
                    ? null
                    : () => _selectPdfPage(pages[selected - 1].summary.id),
                icon: const Icon(Icons.chevron_left)),
            Expanded(
                child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
              key: const ValueKey<String>('study-pdf-page-picker'),
              isExpanded: true,
              value: pages[selected].summary.id,
              items: [
                for (final page in pages)
                  DropdownMenuItem(
                      value: page.summary.id,
                      child: Text('Página ${page.background.pageNumber}',
                          overflow: TextOverflow.ellipsis))
              ],
              onChanged: (String? id) {
                if (id != null) _selectPdfPage(id);
              },
            ))),
            IconButton(
                tooltip: 'Próxima página do PDF',
                onPressed: selected == pages.length - 1
                    ? null
                    : () => _selectPdfPage(pages[selected + 1].summary.id),
                icon: const Icon(Icons.chevron_right)),
            ListenableBuilder(
                listenable: _pdfSelection,
                builder: (context, _) => IconButton(
                      tooltip: 'Recortar trecho do PDF',
                      isSelected: _pdfSelection.enabled,
                      onPressed: () =>
                          _pdfSelection.setEnabled(!_pdfSelection.enabled),
                      icon: const Icon(Icons.content_cut),
                    )),
          ]),
        ),
        ListenableBuilder(
            listenable: _pdfSelection,
            builder: (context, _) {
              if (!_pdfSelection.enabled) return const SizedBox.shrink();
              return Material(
                color: Theme.of(context).colorScheme.surfaceContainerLow,
                child: Padding(
                    padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
                    child: Column(children: [
                      const Text(
                          'Selecione no PDF original com a caneta ou o mouse. Use os dedos para mover e ampliar.',
                          style: TextStyle(fontSize: 12),
                          textAlign: TextAlign.center),
                      const SizedBox(height: 4),
                      Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            IconButton(
                                tooltip: 'Cancelar recorte',
                                onPressed: _busy
                                    ? null
                                    : () => _pdfSelection.setEnabled(false),
                                icon: const Icon(Icons.close)),
                            FilledButton.icon(
                              onPressed: _busy || !_pdfSelection.canSend
                                  ? null
                                  : _sendPdfClip,
                              icon: _sendingClip
                                  ? const SizedBox.square(
                                      dimension: 16,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2))
                                  : const Icon(
                                      Icons.add_photo_alternate_outlined),
                              label: Text(_sendingClip
                                  ? 'Inserindo…'
                                  : 'Enviar para anotações'),
                            ),
                          ]),
                    ])),
              );
            }),
        Expanded(
            child: NotebookInkEditorScreen(
          key: ValueKey<String>('study-reader-${pages[selected].summary.id}'),
          storage: widget.storage,
          notebookId: widget.notebookId,
          notebookTitle: _notebook!.title,
          pageId: pages[selected].summary.id,
          embedded: true,
          readOnly: true,
          editorController: _readerController,
          pdfSelectionController: _pdfSelection,
          onSaved: widget.onLocalChanged,
          onAutoSync: () async => null,
        )),
      ]),
    );
  }

  Widget _notesPane() => ClipRect(
        key: const ValueKey<String>('study-notes-pane'),
        child: Column(children: [
          Material(
            color: Theme.of(context).colorScheme.surfaceContainerLow,
            child: Row(children: [
              const SizedBox(width: 12),
              const Expanded(
                  child: Text('Anotações',
                      maxLines: 1, overflow: TextOverflow.ellipsis)),
              IconButton(
                  tooltip: 'Escolher página de anotações',
                  onPressed: _chooseNote,
                  icon: const Icon(Icons.folder_open_outlined)),
              IconButton(
                  tooltip: 'Nova página de anotações',
                  onPressed: () => _chooseNote(create: true),
                  icon: const Icon(Icons.note_add_outlined)),
            ]),
          ),
          Expanded(
              child: _noteId == null
                  ? Center(
                      child: SingleChildScrollView(
                          child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        const Icon(Icons.edit_note, size: 42),
                        const SizedBox(height: 12),
                        const Text('Escolha onde fazer suas anotações.',
                            textAlign: TextAlign.center),
                        const SizedBox(height: 12),
                        FilledButton(
                            onPressed: _chooseNote,
                            child: const Text('Escolher página')),
                        TextButton(
                            onPressed: () => _chooseNote(create: true),
                            child: const Text('Nova página')),
                      ]),
                    )))
                  : NotebookInkEditorScreen(
                      key: ValueKey<String>('study-note-$_noteId'),
                      storage: widget.storage,
                      notebookId: widget.notebookId,
                      notebookTitle: _notebook!.title,
                      pageId: _noteId!,
                      embedded: true,
                      editorController: _notesController,
                      onSaved: widget.onLocalChanged,
                      onAutoSync: _syncFromEditor,
                    )),
        ]),
      );
}
