import 'dart:async';

import 'package:flutter/material.dart';

import '../model/ink_document.dart';
import '../storage/document_storage.dart';
import 'editor_toolbar.dart';
import 'ruler_widget.dart';
import 'ink_canvas.dart';
import 'ink_controller.dart';

enum SaveState { loading, saved, saving, error }

class InkEditorScreen extends StatefulWidget {
  const InkEditorScreen({super.key});

  @override
  State<InkEditorScreen> createState() => _InkEditorScreenState();
}

class _InkEditorScreenState extends State<InkEditorScreen> {
  final InkController _controller = InkController();
  final DocumentStorage _storage = DocumentStorage();
  final TransformationController _transformation = TransformationController();

  InkDocument _document = InkDocument.empty();
  SaveState _saveState = SaveState.loading;
  Timer? _saveDebounce;
  bool _loaded = false;
  int _handledContentRevision = 0;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onDocumentChanged);
    _load();
  }

  Future<void> _load() async {
    try {
      final InkDocument document = await _storage.load();
      if (!mounted) return;
      _document = document;
      _controller.load(
        document.strokes,
        paperStyle: document.paperStyle,
        paperColorValue: document.paperColorValue,
        paper: document.paper,
        pdfBackground: document.pdfBackground,
        textBlocks: document.textBlocks,
        imageBlocks: document.imageBlocks,
        canvasSize: document.canvasSize(),
      );
      setState(() {
        _loaded = true;
        _saveState = SaveState.saved;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loaded = true;
        _saveState = SaveState.error;
      });
    }
  }

  void _onDocumentChanged() {
    if (!_loaded) return;
    if (mounted) setState(() {});
    if (_controller.isDrawing ||
        _handledContentRevision == _controller.contentRevision) {
      return;
    }
    _handledContentRevision = _controller.contentRevision;
    _saveDebounce?.cancel();
    _saveDebounce = Timer(const Duration(milliseconds: 500), _save);
  }

  Future<void> _save() async {
    if (!_loaded) return;
    if (mounted) setState(() => _saveState = SaveState.saving);
    final InkDocument next = InkDocument(
      id: _document.id,
      title: _document.title,
      strokes: _controller.strokes,
      paperStyle: _controller.paperStyle,
      paperColorValue: _controller.paperColorValue,
      paper: _controller.paper,
      pageWidth: _document.pageWidth,
      pageHeight: _document.pageHeight,
      pdfBackground: _controller.pdfBackground,
      textBlocks: _controller.textBlocks,
      imageBlocks: _controller.imageBlocks,
      updatedAt: DateTime.now().toUtc(),
    );
    try {
      await _storage.save(next);
      _document = next;
      if (mounted) setState(() => _saveState = SaveState.saved);
    } catch (_) {
      if (mounted) setState(() => _saveState = SaveState.error);
    }
  }

  Future<void> _confirmClear() async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('Limpar esta página?'),
        content: const Text(
          'Todos os traços serão removidos. Você ainda poderá usar Desfazer.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Limpar'),
          ),
        ],
      ),
    );
    if (confirmed ?? false) _controller.clear();
  }

  @override
  void dispose() {
    _saveDebounce?.cancel();
    _controller.removeListener(_onDocumentChanged);
    _controller.dispose();
    _transformation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Size pageSize = _document.canvasSize();
    return Scaffold(
      appBar: AppBar(
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text('InkSync'),
            Text(
              'Minha primeira página',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.normal),
            ),
          ],
        ),
        actions: <Widget>[
          _SaveIndicator(state: _saveState),
          const SizedBox(width: 12),
        ],
      ),
      body: Stack(
        children: <Widget>[
          Positioned.fill(
            child: _loaded
                ? InteractiveViewer(
                    transformationController: _transformation,
                    constrained: false,
                    boundaryMargin: const EdgeInsets.all(500),
                    minScale: 0.25,
                    maxScale: 5,
                    panEnabled: _controller.tool == EditorTool.hand,
                    scaleEnabled: _controller.tool == EditorTool.hand,
                    child: Padding(
                      padding: const EdgeInsets.all(48),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: _controller.paperColor,
                          borderRadius: BorderRadius.circular(4),
                          boxShadow: const <BoxShadow>[
                            BoxShadow(
                              color: Color(0x24000000),
                              blurRadius: 22,
                              offset: Offset(0, 8),
                            ),
                          ],
                        ),
                        child: SizedBox.fromSize(
                          size: pageSize,
                          child: Listener(
                            behavior: HitTestBehavior.opaque,
                            onPointerDown: _controller.begin,
                            onPointerMove: _controller.update,
                            onPointerUp: _controller.end,
                            onPointerCancel: (_) => _controller.cancel(),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                CustomPaint(
                                  painter: InkCanvasPainter(
                                    strokes: _controller.strokes,
                                    laserStrokes: _controller.laserStrokes,
                                    draftPoints: _controller.draftPoints,
                                    paperStyle: _controller.paperStyle,
                                    paperColor: _controller.paperColor,
                                    paper: _controller.paper,
                                    draftColor: _controller.drawingColor,
                                    draftBrush: _controller.effectivePenResponse.brush,
                                    draftWidth: _controller.tool ==
                                            EditorTool.highlighter
                                        ? _controller.penWidth * 4.5
                                        : _controller.penWidth,
                                    draftStyle: _controller.tool ==
                                            EditorTool.highlighter
                                        ? InkStrokeStyle.highlighter
                                        : _controller.penStyle,
                                    selectedStrokeIds:
                                        _controller.selectedStrokeIds,
                                    lassoPoints: _controller.lassoPoints,
                                    selectionBounds:
                                        _controller.selectionBounds,
                                  ),
                                  size: pageSize,
                                ),
                                VirtualRulerWidget(controller: _controller),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  )
                : const Center(child: CircularProgressIndicator()),
          ),
          Positioned(
            left: 12,
            right: 12,
            bottom: 14,
            child: SafeArea(
              top: false,
              child: Center(
                child: EditorToolbar(
                  controller: _controller,
                  onClear: _confirmClear,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SaveIndicator extends StatelessWidget {
  const _SaveIndicator({required this.state});

  final SaveState state;

  @override
  Widget build(BuildContext context) {
    final (IconData, String, Color) display = switch (state) {
      SaveState.loading => (
          Icons.hourglass_empty,
          'Carregando',
          Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      SaveState.saving => (
          Icons.sync,
          'Salvando',
          Theme.of(context).colorScheme.primary,
        ),
      SaveState.saved => (
          Icons.cloud_done_outlined,
          'Salvo localmente',
          const Color(0xFF188038),
        ),
      SaveState.error => (
          Icons.error_outline,
          'Erro ao salvar',
          Theme.of(context).colorScheme.error,
        ),
    };

    return Semantics(
      label: display.$2,
      child: Row(
        children: <Widget>[
          Icon(display.$1, size: 18, color: display.$3),
          const SizedBox(width: 6),
          Text(display.$2, style: TextStyle(color: display.$3, fontSize: 12)),
        ],
      ),
    );
  }
}
