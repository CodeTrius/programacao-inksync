import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:pdfrx/pdfrx.dart';
import '../model/ink_document.dart';
import '../model/workspace_record.dart';
import '../storage/notebook_storage.dart';
import 'pdf_annotations.dart';
import 'pdf_study_tools.dart';
import '../editor/reading_tools.dart';

class PdfTextReader extends StatefulWidget {
  const PdfTextReader(
      {required this.storage,
      required this.notebookId,
      required this.background,
      required this.onSaved,
      super.key});
  final NotebookStorage storage;
  final String notebookId;
  final PdfPageBackground background;
  final VoidCallback onSaved;
  @override
  State<PdfTextReader> createState() => _PdfTextReaderState();
}

class _PdfTextReaderState extends State<PdfTextReader> {
  final controller = PdfViewerController();
  PdfTextSearcher? searcher;
  late final Future<File?> file =
      widget.storage.findPdfAsset(widget.background.assetId);
  List<WorkspaceRecord> records = [];
  bool selection = false, busy = false;
  bool showOutline = false;

  Future<void> _summary() async {
    if (busy) return;
    final marks = sortedPdfHighlights(records, widget.background.assetId);
    if (marks.isEmpty) {
      _message('Destaque algum texto antes de criar o resumo.');
      return;
    }
    final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
                title: const Text('Criar resumo dos destaques'),
                content: Text(
                    'Reunir ${marks.length} destaques em novas páginas deste caderno? O texto será copiado integralmente, com links para o PDF. Não usa IA.'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('Cancelar')),
                  FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('Criar resumo'))
                ]));
    if (confirmed != true || !mounted) return;
    setState(() => busy = true);
    try {
      final pages = await createHighlightSummary(widget.storage,
          notebookId: widget.notebookId,
          background: widget.background,
          highlights: marks);
      widget.onSaved();
      _message('Resumo criado: ${pages.length} página(s) na raiz do caderno.');
    } catch (_) {
      widget.onSaved();
      _message(
          'Não foi possível concluir o resumo. Confira as páginas já criadas antes de tentar novamente.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void initState() {
    super.initState();
    widget.storage.resourceChanges.addListener(_reload);
    _reload();
  }

  Future<void> _reload() async {
    try {
      final loaded = await widget.storage.loadResources();
      if (mounted) {
        setState(() => records = loaded);
        if (controller.isReady) controller.invalidate();
      }
    } catch (_) {
      _message('Não foi possível carregar as marcações.');
    }
  }

  void _searchChanged() {
    if (mounted) setState(() {});
  }

  void _message(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> _highlight() async {
    if (!controller.isReady || busy) return;
    final delegate = controller.textSelectionDelegate;
    if (!delegate.isCopyAllowed || !delegate.hasSelectedText) return;
    setState(() => busy = true);
    try {
      final ranges = await delegate.getSelectedTextRanges();
      if (ranges.length > 50 ||
          ranges.fold<int>(0, (n, r) => n + r.end - r.start) > 20000) {
        _message('Selecione um trecho menor (até 20 mil caracteres).');
        return;
      }
      final batch = <WorkspaceRecord>[];
      for (final range in ranges) {
        final page = controller.document.pages[range.pageNumber - 1];
        final rects = <List<double>>[];
        for (final fragment in range.enumerateFragmentBoundingRects()) {
          final rect = fragment.bounds.toRect(page: page);
          if (!rect.isEmpty) {
            rects.add([
              rect.left / page.width,
              rect.top / page.height,
              rect.width / page.width,
              rect.height / page.height
            ]);
          }
        }
        if (rects.isEmpty) continue;
        batch.add(WorkspaceRecord(
            id: WorkspaceRecord.newId('pdf-highlight'),
            kind: 'pdf-highlight',
            title: range.text,
            notebookId: widget.notebookId,
            updatedAt: DateTime.now().toUtc(),
            data: {
              'assetId': widget.background.assetId,
              'pageNumber': range.pageNumber,
              'rects': rects
            }));
      }
      for (final item in batch) {
        await widget.storage.saveResource(item);
      }
      widget.onSaved();
      await delegate.clearTextSelection();
      await _reload();
      _message(batch.isEmpty
          ? 'Este trecho não possui texto selecionável.'
          : 'Trecho destacado. O PDF original foi preservado.');
    } catch (_) {
      _message(
          'Não foi possível salvar o destaque. Confira as marcações antes de tentar novamente.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _marks() async {
    await showDialog<void>(
        context: context,
        builder: (ctx) => StatefulBuilder(
            builder: (ctx, update) => AlertDialog(
                    title: const Text('Destaques do PDF'),
                    content: SizedBox(
                        width: 540,
                        height: 360,
                        child: ListView(children: [
                          for (final r in records.where((r) =>
                              !r.deleted &&
                              r.kind == 'pdf-highlight' &&
                              r.data['assetId'] == widget.background.assetId))
                            ListTile(
                                title: Text(r.title,
                                    maxLines: 3,
                                    overflow: TextOverflow.ellipsis),
                                subtitle:
                                    Text('Página ${r.data["pageNumber"]}'),
                                onTap: () {
                                  Navigator.pop(ctx);
                                  controller.goToPage(
                                      pageNumber: r.data['pageNumber'] as int);
                                },
                                trailing: IconButton(
                                    tooltip: 'Remover destaque',
                                    icon: const Icon(Icons.delete_outline),
                                    onPressed: busy
                                        ? null
                                        : () async {
                                            update(() => busy = true);
                                            try {
                                              await widget.storage.saveResource(
                                                  r.copyWith(deleted: true));
                                              widget.onSaved();
                                              await _reload();
                                            } catch (_) {
                                              _message(
                                                  'Não foi possível remover o destaque.');
                                            } finally {
                                              busy = false;
                                              if (ctx.mounted) update(() {});
                                            }
                                          })),
                        ])),
                    actions: [
                      TextButton(
                          onPressed: busy ? null : () => Navigator.pop(ctx),
                          child: const Text('Fechar'))
                    ])));
  }

  void _paint(Canvas canvas, Rect pageRect, PdfPage page) {
    final paint = Paint()..color = const Color(0x65FFCC00);
    for (final record
        in pdfHighlights(records, widget.background.assetId, page.pageNumber)) {
      for (final r in highlightRects(record, pageRect.size)) {
        canvas.drawRect(r.shift(pageRect.topLeft), paint);
      }
    }
  }

  @override
  void dispose() {
    widget.storage.resourceChanges.removeListener(_reload);
    searcher?.removeListener(_searchChanged);
    searcher?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
      canPop: !busy,
      child: Scaffold(
          appBar: AppBar(title: Text(widget.background.sourceName), actions: [
            ReadingOptionsButton(storage: widget.storage, allowMinimap: false),
            PopupMenuButton<String>(
                tooltip: 'Ferramentas do PDF',
                onSelected: (value) {
                  if (value == 'outline') {
                    setState(() => showOutline = !showOutline);
                  }
                  if (value == 'summary') _summary();
                },
                itemBuilder: (_) => [
                      PopupMenuItem(
                          value: 'outline',
                          enabled: searcher != null && !busy,
                          child: Text(showOutline
                              ? 'Fechar sumário'
                              : 'Sumário do PDF')),
                      PopupMenuItem(
                          value: 'summary',
                          enabled: !busy,
                          child: const Text('Criar resumo dos destaques')),
                    ]),
            IconButton(
                tooltip: 'Copiar seleção',
                onPressed: selection && !busy
                    ? () async {
                        await controller.textSelectionDelegate
                            .copyTextSelection();
                      }
                    : null,
                icon: const Icon(Icons.copy)),
            IconButton(
                tooltip: 'Destacar seleção',
                onPressed: selection && !busy ? _highlight : null,
                icon: const Icon(Icons.highlight)),
            IconButton(
                tooltip: 'Destaques do PDF',
                onPressed: busy ? null : _marks,
                icon: const Icon(Icons.bookmarks_outlined)),
          ]),
          body: Column(children: [
            Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(children: [
                  Expanded(
                      child: TextField(
                          enabled: searcher != null,
                          decoration: const InputDecoration(
                              hintText: 'Buscar no PDF',
                              prefixIcon: Icon(Icons.search)),
                          onChanged: (v) {
                            searcher?.startTextSearch(v);
                          })),
                  Text(
                      '${searcher?.currentIndex == null ? 0 : searcher!.currentIndex! + 1}/${searcher?.matches.length ?? 0}'),
                  IconButton(
                      tooltip: 'Resultado anterior',
                      onPressed: searcher?.hasMatches == true
                          ? searcher!.goToPrevMatch
                          : null,
                      icon: const Icon(Icons.keyboard_arrow_up)),
                  IconButton(
                      tooltip: 'Próximo resultado',
                      onPressed: searcher?.hasMatches == true
                          ? searcher!.goToNextMatch
                          : null,
                      icon: const Icon(Icons.keyboard_arrow_down)),
                ])),
            const Padding(
                padding: EdgeInsets.all(6),
                child: Text(
                    'Selecione com o mouse ou pressione uma palavra no tablet. PDFs escaneados precisam de OCR.',
                    textAlign: TextAlign.center)),
            if (searcher?.isSearching == true || busy)
              const LinearProgressIndicator(),
            Expanded(
                child: FutureBuilder<File?>(
                    future: file,
                    builder: (_, snap) {
                      if (snap.connectionState != ConnectionState.done) {
                        return const Center(child: CircularProgressIndicator());
                      }
                      if (snap.hasError || snap.data == null) {
                        return const Center(
                            child: Text(
                                'Baixe o PDF neste aparelho antes de ler o texto.'));
                      }
                      final viewer = NightReadingSurface(
                          storage: widget.storage,
                          child: PdfViewer.file(snap.data!.path,
                              controller: controller,
                              initialPageNumber: widget.background.pageNumber,
                              params: PdfViewerParams(
                                onViewerReady: (document, readyController) {
                                  WidgetsBinding.instance
                                      .addPostFrameCallback((_) {
                                    if (!mounted || !readyController.isReady) {
                                      return;
                                    }
                                    searcher?.removeListener(_searchChanged);
                                    searcher?.dispose();
                                    setState(() => searcher =
                                        PdfTextSearcher(readyController)
                                          ..addListener(_searchChanged));
                                  });
                                },
                                textSelectionParams: PdfTextSelectionParams(
                                    onTextSelectionChange: (s) {
                                  if (mounted) {
                                    setState(() => selection =
                                        s.hasSelectedText && s.isCopyAllowed);
                                  }
                                }),
                                pagePaintCallbacks: [
                                  (canvas, pageRect, page) =>
                                      searcher?.pageTextMatchPaintCallback(
                                          canvas, pageRect, page),
                                  _paint
                                ],
                              )));
                      return LayoutBuilder(
                          builder: (_, constraints) => Stack(children: [
                                Positioned.fill(child: viewer),
                                if (showOutline && controller.isReady)
                                  Positioned(
                                      left: 0,
                                      top: 0,
                                      bottom: 0,
                                      width: constraints.maxWidth.clamp(0, 340),
                                      child: Material(
                                          elevation: 8,
                                          child: Column(children: [
                                            Align(
                                                alignment:
                                                    Alignment.centerRight,
                                                child: IconButton(
                                                    tooltip: 'Fechar sumário',
                                                    onPressed: () => setState(
                                                        () => showOutline =
                                                            false),
                                                    icon: const Icon(
                                                        Icons.close))),
                                            Expanded(
                                                child: PdfOutlinePanel(
                                                    document:
                                                        controller.document,
                                                    onSelected: (dest) async {
                                                      setState(() =>
                                                          showOutline = false);
                                                      if (!await controller
                                                          .goToDest(dest)) {
                                                        _message(
                                                            'Não foi possível abrir este capítulo.');
                                                      }
                                                    })),
                                          ]))),
                              ]));
                    })),
          ])));
}
