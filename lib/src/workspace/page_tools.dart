import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as image_lib;
import '../editor/ink_controller.dart';
import '../editor/handwriting_recognition_service.dart';
import '../editor/image_text_service.dart';
import '../search/handwriting_index.dart';
import '../model/ink_document.dart';
import '../model/workspace_record.dart';
import '../storage/notebook_storage.dart';
import 'note_audio.dart';
import 'notebook_tabs.dart';
import 'page_layers.dart';
import 'recognition_review_dialog.dart';
import 'review_schedule.dart';
import 'page_tags.dart';
import 'page_table.dart';
import 'page_checklist.dart';
import '../pdf/pdf_text_reader.dart';
import '../editor/input_options.dart';
import '../editor/input_settings_dialog.dart';
import '../editor/document_scanner.dart';
import '../editor/presentation_screen.dart';
import '../pdf/notebook_pdf_export_service.dart';
import 'notebook_index.dart';
import 'study_calendar.dart';
import 'annotation_dialogs.dart';
import 'study_access.dart';
import '../editor/formula_editor.dart';
import 'package:pdf/pdf.dart' as pdf;
import 'package:pdf/widgets.dart' as pw;

class PageToolsController {
  PageToolsState? _state;
  Future<bool> beforeLeave() async => await _state?.beforeLeave() ?? true;
  bool get isPlacing => _state?.placing != null;
}

class PageToolsScope extends InheritedWidget {
  const PageToolsScope(
      {required this.tools,
      required this.revision,
      required super.child,
      super.key});
  final PageToolsState tools;
  final int revision;
  static PageToolsScope? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PageToolsScope>();
  static bool blocksInk(BuildContext context, String pageId, Offset point,
      {Size? pageSize}) {
    final tools = of(context)?.tools;
    if (tools == null) return false;
    if (tools.placing != null) return true;
    return tools.records.any((r) =>
        !r.deleted &&
        r.pageId == pageId &&
        (r.kind == 'table' ||
            r.kind == 'checklist' ||
            r.kind == 'pdf-link' ||
            r.kind == 'link' ||
            r.kind == 'comment' ||
            (r.kind == 'review' && tools.reviewing)) &&
        (r.kind == 'checklist' && pageSize != null
                ? checklistRect(r, pageSize)
                : r.kind == 'table' && pageSize != null
                    ? _tableRect(r, pageSize)
                    : recordRect(r))
            .contains(point));
  }

  static Rect _tableRect(WorkspaceRecord record, Size pageSize) {
    final table = PageTableData.fromRecord(record).fit(pageSize);
    return Rect.fromLTWH(table.x, table.y, table.width, table.height);
  }

  @override
  bool updateShouldNotify(PageToolsScope oldWidget) =>
      revision != oldWidget.revision;
}

Rect recordRect(WorkspaceRecord record) {
  double value(String key, double fallback, double minimum) {
    final raw = record.data[key];
    return raw is num && raw.isFinite
        ? raw.toDouble().clamp(minimum, 100000)
        : fallback;
  }

  return Rect.fromLTWH(value('x', 72, 0), value('y', 72, 0),
      value('width', 350, 1), value('height', 80, 1));
}

class PageToolsHost extends StatefulWidget {
  const PageToolsHost(
      {required this.storage,
      required this.notebookId,
      required this.document,
      required this.ink,
      required this.controller,
      required this.onSaved,
      required this.saveInk,
      required this.child,
      super.key});
  final NotebookStorage storage;
  final String notebookId;
  final InkDocument? document;
  final InkController? ink;
  final PageToolsController controller;
  final VoidCallback onSaved;
  final Future<bool> Function() saveInk;
  final Widget child;
  @override
  State<PageToolsHost> createState() => PageToolsState();
}

class PageToolsState extends State<PageToolsHost> {
  Future<void> showReminders() => _run(() async {
        if (!await widget.saveInk() || !mounted) return;
        await Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => ReviewRemindersScreen(
                storage: widget.storage,
                initial: widget.document == null
                    ? null
                    : NotebookTarget(widget.notebookId, widget.document!.title,
                        pageId: widget.document!.id))));
      });
  void beginPlacement(String kind) {
    if (busy || widget.ink?.isDrawing == true) return;
    if (kind == 'space' && widget.ink?.pdfBackground != null) {
      message('Inserir espaço está disponível em páginas sem fundo PDF.');
      return;
    }
    setState(() {
      placing = kind;
      revision++;
    });
  }

  Future<void> insertSpaceAt(double y) => _run(() async {
        final ink = widget.ink;
        final pageId = widget.document?.id;
        if (ink == null || pageId == null) return;
        final amount = await showDialog<double>(
            context: context, builder: (_) => InsertSpaceDialog(position: y));
        if (amount == null ||
            !mounted ||
            widget.ink != ink ||
            widget.document?.id != pageId) {
          return;
        }
        await _reload();
        // These independent objects have their own edit/history. Never detach them
        // from their ink anchors by moving only half of the page's contents.
        if (records.any((r) =>
            !r.deleted &&
            r.pageId == pageId &&
            [
              'table',
              'checklist',
              'link',
              'pdf-link',
              'review',
              'comment',
              'audio'
            ].contains(r.kind))) {
          message(
              'Esta página tem cartões, comentários, tabelas, links, listas ou áudio vinculado. Abra espaço em uma página apenas com escrita, texto e imagens.');
          return;
        }
        final error = ink.insertVerticalSpace(y, amount);
        message(error ?? 'Espaço inserido. Use Desfazer para voltar.');
      });

  Future<void> saveFragment() => _run(() async {
        final fragment = widget.ink?.selectionFragment();
        if (fragment == null) {
          widget.ink?.selectTool(EditorTool.lasso);
          message(
              'Selecione os traços, textos ou imagens com o laço primeiro.');
          return;
        }
        final name =
            await _name(context, 'Nome do trecho manuscrito', 'Meu trecho');
        if (name == null || !mounted) return;
        await save(WorkspaceRecord(
            id: WorkspaceRecord.newId('fragment'),
            kind: 'fragment',
            title: name,
            updatedAt: DateTime.now().toUtc(),
            data: {'document': fragment.toJson()}));
        message('Trecho guardado na biblioteca, com escrita editável.');
      });

  Future<void> editFormula() => _run(() async {
        final ink = widget.ink, pageId = widget.document?.id;
        if (ink == null || pageId == null) return;
        final original =
            ink.selectedImage?.formula == null ? null : ink.selectedImage;
        if (original == null && !ink.canCreateObjects) return;
        final result = await showDialog<FormulaResult>(
            context: context,
            builder: (_) => FormulaEditor(initial: original?.formula ?? ''));
        if (result == null ||
            !mounted ||
            widget.ink != ink ||
            widget.document?.id != pageId) {
          return;
        }
        if (original != null && !identical(ink.selectedImage, original)) {
          message('A seleção mudou. Selecione a fórmula novamente.');
          return;
        }
        if (original == null && !ink.canCreateObjects) return;
        final asset = await widget.storage
            .importImageBytes(bytes: result.png, sourceName: 'Fórmula.png');
        if (!mounted ||
            widget.ink != ink ||
            widget.document?.id != pageId ||
            (original != null && !identical(ink.selectedImage, original)) ||
            (original == null && !ink.canCreateObjects)) {
          await widget.storage.discardImageAsset(asset.id);
          return;
        }
        if (original != null) {
          ink.replaceSelectedImageAsset(
              assetId: asset.id,
              sourceName: 'Fórmula.png',
              pixelWidth: result.size.width,
              pixelHeight: result.size.height,
              formula: result.source);
        } else {
          final scale = math.min(
              1.0,
              math.min((ink.canvasSize.width - 48) / result.size.width,
                  (ink.canvasSize.height - 48) / result.size.height));
          ink.addImageBlock(
              assetId: asset.id,
              sourceName: 'Fórmula.png',
              width: result.size.width * scale,
              height: result.size.height * scale,
              position: const Offset(24, 24),
              formula: result.source);
        }
        message(
            'Fórmula inserida. Selecione como imagem para mover; use Inserir / editar fórmula para alterar.');
      });

  Future<void> editComment(WorkspaceRecord? original, {Offset? point}) =>
      _run(() async {
        final pageId = original?.pageId ?? widget.document?.id;
        if (pageId == null) return;
        final body = await showDialog<String>(
            context: context,
            builder: (_) => PageCommentDialog(
                initial: original?.data['body'] as String? ?? ''));
        if (body == null || !mounted) return;
        if (body.isEmpty && original != null) {
          await widget.storage
              .saveResourceChecked(original.copyWith(deleted: true), original);
          widget.onSaved();
          await _reload();
          return;
        }
        if (widget.document?.id != pageId && original == null) return;
        final record = original?.copyWith(
                title: body.split('\n').first,
                data: {...original.data, 'body': body}) ??
            WorkspaceRecord(
                id: WorkspaceRecord.newId('comment'),
                kind: 'comment',
                title: body.split('\n').first,
                updatedAt: DateTime.now().toUtc(),
                notebookId: widget.notebookId,
                pageId: pageId,
                data: {
                  'body': body,
                  'x': point!.dx,
                  'y': point.dy,
                  'width': 36,
                  'height': 36
                });
        await widget.storage.saveResourceChecked(record, original);
        widget.onSaved();
        await _reload();
      });

  Future<void> showNotebookIndex() => _run(() async {
        if (!await widget.saveInk() || !mounted) return;
        final target = await Navigator.of(context).push<NotebookTarget>(
            MaterialPageRoute(
                builder: (_) => NotebookIndexScreen(
                    storage: widget.storage,
                    notebookId: widget.notebookId,
                    onSaved: widget.onSaved)));
        if (target != null && mounted) {
          setState(() => busy = false);
          await openTarget(target);
        }
      });
  Future<void> showStudyCalendar() => _run(() async {
        if (!await widget.saveInk() || !mounted) return;
        final target = await Navigator.of(context).push<NotebookTarget>(
            MaterialPageRoute(
                builder: (_) => StudyCalendarScreen(storage: widget.storage)));
        if (target != null && mounted) {
          setState(() => busy = false);
          await openTarget(target);
          message(
              'Ative o modo de revisão na página para revelar e avaliar o cartão.');
        }
      });
  Future<void> present() => _run(() async {
        final page = widget.document;
        if (page == null || !await widget.saveInk()) return;
        final n = (await widget.storage.loadLibrary())
            .notebooks
            .where((n) => n.id == widget.notebookId)
            .firstOrNull;
        if (!mounted || n == null) return;
        final selected = await choosePresentationPages(context, n, page.id);
        if (selected == null || !mounted) return;
        message('Preparando as páginas da apresentação…');
        final bytes = await NotebookPdfExportService(widget.storage)
            .buildNotebook(n, pageIds: selected);
        if (!mounted) return;
        await Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => PresentationScreen(bytes: bytes, title: n.title)));
      });
  Future<void> scanDocument() => _run(() async {
        final doc = widget.document, ink = widget.ink;
        if (doc == null ||
            ink == null ||
            !ink.canCreateObjects ||
            !await widget.saveInk()) {
          return;
        }
        if (!mounted) return;
        final scan = await showDialog<DocumentScan>(
            context: context, builder: (_) => const DocumentScannerDialog());
        if (scan == null ||
            !mounted ||
            widget.document?.id != doc.id ||
            widget.ink != ink) {
          return;
        }
        if (!scan.asPdf) {
          if (!ink.canCreateObjects) throw StateError('Camada indisponível.');
          final asset = await widget.storage.importImageBytes(
              bytes: scan.bytes, sourceName: 'Digitalização.jpg');
          bool attached = false;
          try {
            if (!mounted ||
                widget.document?.id != doc.id ||
                widget.ink != ink ||
                !ink.canCreateObjects) {
              return;
            }
            final factor = math.min(ink.canvasSize.width * .8 / scan.width,
                ink.canvasSize.height * .8 / scan.height);
            ink.addImageBlock(
                assetId: asset.id,
                sourceName: asset.sourceName,
                width: scan.width * factor,
                height: scan.height * factor,
                position: Offset(
                    (ink.canvasSize.width - scan.width * factor) / 2,
                    (ink.canvasSize.height - scan.height * factor) / 2));
            attached = true;
            if (!await widget.saveInk()) {
              message(
                  'Imagem inserida, mas a gravação falhou. Tente salvar novamente sem importar outra vez.');
            }
            widget.onSaved();
          } finally {
            if (!attached) await widget.storage.discardImageAsset(asset.id);
          }
        } else {
          final library = await widget.storage.loadLibrary();
          final n = library.notebooks
              .where((n) => n.id == widget.notebookId)
              .firstOrNull;
          final original = n?.pages.where((p) => p.id == doc.id).firstOrNull;
          if (n == null || original == null) {
            throw StateError('Destino indisponível.');
          }
          final width = 595.0, height = 595 * scan.height / scan.width;
          final output = pw.Document()
            ..addPage(pw.Page(
                pageFormat: pdf.PdfPageFormat(width, height, marginAll: 0),
                build: (_) =>
                    pw.Image(pw.MemoryImage(scan.bytes), fit: pw.BoxFit.fill)));
          final assetId = WorkspaceRecord.newId('scan');
          await widget.storage
              .savePdfAssetStream(assetId, Stream.value(await output.save()));
          try {
            final template = InkDocument(
                id: 'scan-draft',
                title: 'Digitalização',
                strokes: const [],
                updatedAt: DateTime.now().toUtc(),
                paperStyle: PaperStyle.blank,
                pdfBackground: PdfPageBackground(
                    assetId: assetId,
                    pageNumber: 1,
                    pageWidth: width,
                    pageHeight: height,
                    sourceName: 'Digitalização.pdf'));
            final page = await widget.storage.createPageFromTemplate(
                n.id,
                WorkspaceRecord(
                    id: 'scan-template',
                    kind: 'template',
                    title: 'Digitalização',
                    updatedAt: DateTime.now().toUtc(),
                    data: {'document': template.toJson()}),
                folderId: original.folderId);
            widget.onSaved();
            if (mounted) {
              setState(() => busy = false);
              await openTarget(
                  NotebookTarget(n.id, page.title, pageId: page.id));
            }
          } catch (_) {
            if (!(await widget.storage.referencedPdfAssetIds())
                .contains(assetId)) {
              await widget.storage.discardPdfAsset(assetId);
            }
            rethrow;
          }
        }
      });
  Future<void> inputSettings({bool calibration = true}) => _run(() async {
        final options = InputOptions.of(widget.storage);
        await options.load();
        if (!mounted) return;
        await showDialog<void>(
            context: context,
            builder: (_) => InputSettingsDialog(
                options: options, calibration: calibration));
      });
  List<WorkspaceRecord> records = [];
  bool reviewing = false, busy = false;
  String? placing;
  String? loadError;
  NotebookTarget? _linkTarget;
  int revision = 0, _loadGeneration = 0;
  late final NoteAudioSession audio;
  final NoteAudioPlayer player = NoteAudioPlayer();
  Set<String> _knownStrokes = {};
  final Set<String> revealed = {};

  @override
  void initState() {
    super.initState();
    widget.controller._state = this;
    audio = NoteAudioSession(storage: widget.storage, onSaved: widget.onSaved)
      ..addListener(_audioChanged);
    widget.storage.resourceChanges.addListener(_reload);
    widget.ink?.addListener(_inkChanged);
    _knownStrokes = widget.ink?.strokes.map((s) => s.id).toSet() ?? {};
    _reload();
  }

  @override
  void didUpdateWidget(PageToolsHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.ink != widget.ink) {
      oldWidget.ink?.removeListener(_inkChanged);
      widget.ink?.addListener(_inkChanged);
      _knownStrokes = widget.ink?.strokes.map((s) => s.id).toSet() ?? {};
    }
    if (oldWidget.document?.id != widget.document?.id) {
      placing = null;
      revealed.clear();
      revision++;
    }
  }

  void _audioChanged() {
    if (mounted) setState(() => revision++);
  }

  void _inkChanged() {
    final ink = widget.ink;
    if (ink == null || ink.isDrawing) return;
    for (final stroke in ink.strokes) {
      if (!_knownStrokes.contains(stroke.id) &&
          stroke.points.isNotEmpty &&
          widget.document != null) {
        audio.mark(
            notebookId: widget.notebookId,
            pageId: widget.document!.id,
            label: widget.document!.title,
            strokeId: stroke.id,
            x: stroke.points.first.dx,
            y: stroke.points.first.dy);
      }
    }
    _knownStrokes = ink.strokes.map((s) => s.id).toSet();
  }

  Future<void> _reload() async {
    final generation = ++_loadGeneration;
    try {
      final loaded = await widget.storage.loadResources();
      if (mounted && generation == _loadGeneration) {
        setState(() {
          records = loaded;
          loadError = null;
          revision++;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          loadError = 'Não foi possível carregar os recursos.';
          revision++;
        });
      }
    }
  }

  void message(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    if (busy || widget.ink?.isDrawing == true) return;
    setState(() => busy = true);
    try {
      await action();
    } catch (_) {
      message(
          'Não foi possível concluir. Seus dados foram mantidos; tente novamente.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> save(WorkspaceRecord record) async {
    await widget.storage.saveResource(record);
    widget.onSaved();
    await _reload();
  }

  Future<bool> beforeLeave() async {
    if (busy || audio.busy) return false;
    if (!await audio.stop()) return false;
    await player.stop();
    return true;
  }

  InkDocument _snapshot() {
    final ink = widget.ink!, doc = widget.document!;
    return InkDocument(
        id: doc.id,
        title: doc.title,
        strokes: ink.strokes,
        updatedAt: DateTime.now().toUtc(),
        paperStyle: ink.paperStyle,
        paperColorValue: ink.paperColorValue,
        paper: ink.paper,
        pdfBackground: ink.pdfBackground,
        pageWidth: ink.canvasSize.width,
        pageHeight: ink.canvasSize.height,
        textBlocks: ink.textBlocks,
        imageBlocks: ink.imageBlocks);
  }

  Future<void> saveTemplate() => _run(() async {
        if (widget.ink == null || widget.document == null) return;
        final name =
            await _name(context, 'Nome do modelo', widget.document!.title);
        if (name == null || !mounted) return;
        await save(WorkspaceRecord(
            id: WorkspaceRecord.newId('template'),
            kind: 'template',
            title: name,
            updatedAt: DateTime.now().toUtc(),
            data: {
              'document': _snapshot().toJson(),
              'extras': records
                  .where((r) =>
                      !r.deleted &&
                      r.pageId == widget.document!.id &&
                      ['checklist', 'check-item', 'pdf-link'].contains(r.kind))
                  .map((r) => r.toJson())
                  .toList(),
              'tables': records
                  .where((r) =>
                      !r.deleted &&
                      r.kind == 'table' &&
                      r.pageId == widget.document!.id)
                  .map((r) => r.toJson())
                  .toList(),
              'layers': pageLayers(records, widget.document!.id)
                  .map((r) => r.toJson())
                  .toList()
            }));
        message('Modelo salvo na biblioteca.');
      });
  Future<void> saveSticker() => _run(() async {
        final image = widget.ink?.selectedImage;
        if (image == null) {
          widget.ink?.selectTool(EditorTool.image);
          message('Selecione uma imagem ou recorte na página primeiro.');
          return;
        }
        final name = await _name(context, 'Nome do recorte', image.sourceName);
        if (name == null || !mounted) return;
        await save(WorkspaceRecord(
            id: WorkspaceRecord.newId('sticker'),
            kind: 'sticker',
            title: name,
            updatedAt: DateTime.now().toUtc(),
            data: {
              'assetId': image.assetId,
              'width': image.width,
              'height': image.height
            }));
        message('Recorte guardado para reutilizar.');
      });
  Future<void> importSticker() => _run(() async {
        final selected = await FilePicker.pickFiles(type: FileType.image);
        final path = selected?.files.single.path;
        if (path == null) return;
        final source = File(path);
        final decoded = image_lib.decodeImage(await source.readAsBytes());
        if (decoded == null) throw const FormatException('Imagem inválida.');
        final asset = await widget.storage.importImageAsset(
            source: source, sourceName: selected!.files.single.name);
        await save(WorkspaceRecord(
            id: WorkspaceRecord.newId('sticker'),
            kind: 'sticker',
            title: asset.sourceName,
            updatedAt: DateTime.now().toUtc(),
            data: {
              'assetId': asset.id,
              'width': decoded.width,
              'height': decoded.height
            }));
      });
  Future<void> useResource(WorkspaceRecord record) => _run(() async {
        if (record.kind == 'fragment') {
          final ink = widget.ink;
          if (ink == null || !ink.canCreateObjects) return;
          final fragment =
              InkDocument.decode(jsonEncode(record.data['document']));
          for (final id in fragment.imageBlocks.map((b) => b.assetId).toSet()) {
            if (await widget.storage.findImageAsset(id) == null) {
              message(
                  'Sincronize o Google Drive para baixar as imagens deste trecho.');
              return;
            }
          }
          if (!mounted || widget.ink != ink) return;
          if (ink.insertFragment(fragment)) {
            message(
                'Trecho inserido e selecionado. Arraste com o laço para mover.');
          } else {
            message(
                'O trecho não cabe nesta folha ou a camada está bloqueada. Aumente a página ou libere a camada.');
          }
        } else if (record.kind == 'sticker') {
          final ink = widget.ink;
          if (ink == null) return;
          final file = await widget.storage
              .findImageAsset(record.data['assetId'] as String);
          if (file == null) {
            message(
                'A imagem ainda não está neste aparelho. Sincronize o Google Drive.');
            return;
          }
          final width = (record.data['width'] as num).toDouble(),
              height = (record.data['height'] as num).toDouble();
          final scale = math.min(
              1.0,
              math.min(ink.canvasSize.width * .6 / width,
                  ink.canvasSize.height * .6 / height));
          ink.addImageBlock(
              assetId: record.data['assetId'] as String,
              sourceName: record.title,
              width: width * scale,
              height: height * scale,
              position: const Offset(72, 72));
          message('Recorte inserido. Use a ferramenta de imagem para mover.');
        } else if (record.kind == 'template') {
          final destination = await chooseNotebookTarget(
              context, widget.storage,
              notebooksOnly: true, title: 'Caderno de destino do modelo');
          if (destination == null || !mounted) return;
          if (!await widget.saveInk()) {
            message('Salve a página atual antes de continuar.');
            return;
          }
          final page = await widget.storage
              .createPageFromTemplate(destination.notebookId, record);
          widget.onSaved();
          // Leave the resource operation before the tab guard runs.
          if (mounted) setState(() => busy = false);
          await openTarget(NotebookTarget(destination.notebookId, page.title,
              pageId: page.id));
        }
      });
  Future<void> openTarget(NotebookTarget target) async {
    final library = await widget.storage.loadLibrary();
    final notebook =
        library.notebooks.where((n) => n.id == target.notebookId).firstOrNull;
    if (notebook == null ||
        (target.pageId != null &&
            !notebook.pages.any((p) => p.id == target.pageId))) {
      message('A página de destino foi removida ou ainda não sincronizou.');
      return;
    }
    if (!mounted) return;
    final scope = WorkspaceTabScope.of(context);
    if (scope == null) {
      message('Abra o caderno pela biblioteca para usar as abas.');
      return;
    }
    await scope.open(target);
  }

  Future<void> createLink() => _run(() async {
        final target = await chooseNotebookTarget(context, widget.storage,
            pagesOnly: true, title: 'Destino do link');
        if (target != null && mounted) {
          setState(() {
            _linkTarget = target;
            placing = 'link';
            revision++;
          });
        }
      });
  void createReview() {
    if (widget.ink?.isDrawing == true || busy) return;
    setState(() {
      placing = 'review';
      revision++;
    });
  }

  void toggleReview() => setState(() {
        reviewing = !reviewing;
        revealed.clear();
        revision++;
      });
  void toggleCard(String id) => setState(() {
        if (!revealed.add(id)) revealed.remove(id);
        revision++;
      });
  Future<void> place(Rect rect, String pageId) async {
    final kind = placing;
    if ((kind == 'space' || kind == 'comment') &&
        widget.document?.id == pageId) {
      setState(() {
        placing = null;
        revision++;
      });
      if (kind == 'space') {
        await insertSpaceAt(rect.top);
      } else {
        final size = widget.ink!.canvasSize;
        await editComment(null,
            point: Offset(rect.left.clamp(0, math.max(0, size.width - 36)),
                rect.top.clamp(0, math.max(0, size.height - 36))));
      }
      return;
    }
    if (kind == null || rect.width < 24 || rect.height < 24) return;
    final target = _linkTarget;
    setState(() {
      placing = null;
      revision++;
    });
    await _run(() async {
      await save(WorkspaceRecord(
          id: WorkspaceRecord.newId(kind),
          kind: kind,
          title: kind == 'review' ? 'Toque para revelar' : target!.title,
          notebookId: widget.notebookId,
          pageId: pageId,
          updatedAt: DateTime.now().toUtc(),
          data: {
            'x': rect.left,
            'y': rect.top,
            'width': rect.width,
            'height': rect.height,
            if (target != null && kind == 'link')
              'targetNotebookId': target.notebookId,
            if (target != null && kind == 'link') 'targetPageId': target.pageId
          }));
      if (mounted && kind == 'review') {
        setState(() {
          reviewing = true;
          revision++;
        });
      }
    });
  }

  Future<void> deleteRecord(WorkspaceRecord record) async {
    if (record.kind == 'audio' && audio.pending) {
      message('Finalize a gravação antes de remover áudios.');
      return;
    }
    final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
                title: const Text('Remover este item?'),
                content: Text(record.title),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(dialogContext, false),
                      child: const Text('Cancelar')),
                  FilledButton(
                      onPressed: () => Navigator.pop(dialogContext, true),
                      child: const Text('Remover')),
                ]));
    if (confirmed == true) {
      await _run(() => save(record.copyWith(deleted: true)));
    }
  }

  Future<void> audioAction() async {
    if (audio.pending) {
      await audio.stop();
      return;
    }
    final name = await _name(context, 'Gravar áudio nesta página',
        'Áudio · ${widget.document?.title ?? "Anotações"}',
        help:
            'O microfone só será ligado após confirmar. Ao sair da aba ou deixar o aplicativo, a gravação será encerrada.');
    if (name != null && mounted && widget.document != null) {
      await audio.start(widget.notebookId, widget.document!.id, name);
    }
  }

  Future<void> markAudio() async {
    final label = await _name(
        context, 'Marcar trecho do áudio', widget.document?.title ?? 'Trecho');
    if (label != null && mounted && widget.document != null) {
      audio.mark(
          notebookId: widget.notebookId,
          pageId: widget.document!.id,
          label: label);
    }
  }

  Future<void> playAudio(WorkspaceRecord record, {int milliseconds = 0}) =>
      _run(() async {
        if (audio.pending) {
          message('Finalize a gravação antes de reproduzir.');
          return;
        }
        final file = await widget.storage
            .findAudioAsset(record.data['assetId'] as String);
        if (file == null) {
          message('Áudio ausente neste aparelho. Sincronize o Google Drive.');
          return;
        }
        await player.play(file, position: Duration(milliseconds: milliseconds));
      });
  Future<void> recoverAudio(WorkspaceRecord record) => _run(() async {
        if (audio.pending) {
          message('Finalize a gravação antes de recuperar outro áudio.');
          return;
        }
        final file = await widget.storage
            .findAudioAsset(record.data['assetId'] as String);
        if (file == null || await file.length() == 0) {
          message('Nenhum áudio recuperável neste aparelho.');
          return;
        }
        final duration = await player.inspect(file);
        if (duration == null || duration <= Duration.zero) {
          message(
              'Este arquivo não pôde ser lido. Ele foi mantido no aparelho.');
          return;
        }
        await save(record.copyWith(data: {
          ...record.data,
          'ready': true,
          'durationMs': duration.inMilliseconds
        }));
        message('Arquivo recuperado e disponível para sincronizar.');
      });
  Future<void> showLibrary({bool pageOnly = false}) async {
    await _reload();
    if (!mounted) return;
    await showDialog<void>(
        context: context,
        builder: (_) => _ResourceDialog(tools: this, pageOnly: pageOnly));
  }

  Future<void> showActions() async {
    final actions = <(String, IconData, VoidCallback)>[
      (
        'Inserir espaço entre anotações',
        Icons.unfold_more,
        () => beginPlacement('space')
      ),
      (
        'Guardar seleção como trecho',
        Icons.bookmark_add_outlined,
        saveFragment
      ),
      (
        'Biblioteca de trechos',
        Icons.collections_bookmark_outlined,
        () => showLibrary()
      ),
      ('Inserir / editar fórmula', Icons.functions, editFormula),
      (
        'Comentários da página',
        Icons.comment_outlined,
        () => showLibrary(pageOnly: true)
      ),
      (
        'Adicionar comentário',
        Icons.add_comment_outlined,
        () => beginPlacement('comment')
      ),
      if (StudyAccess.supported) ...[
        (
          'Lembretes de revisão',
          Icons.notifications_active_outlined,
          showReminders
        ),
        (
          'Widget da tela inicial',
          Icons.widgets_outlined,
          () => _run(() => configureStudyWidget(context, widget.storage))
        ),
      ],
      ('Calibrar S Pen', Icons.draw_outlined, inputSettings),
      (
        'Guias de alinhamento',
        Icons.align_horizontal_center,
        () => inputSettings(calibration: false)
      ),
      ('Scanner de documentos', Icons.document_scanner_outlined, scanDocument),
      ('Índice do caderno', Icons.format_list_numbered, showNotebookIndex),
      (
        'Calendário de estudos',
        Icons.calendar_month_outlined,
        showStudyCalendar
      ),
      ('Modo apresentação', Icons.slideshow_outlined, present),
      ('Etiquetas da página', Icons.sell_outlined, showTags),
      ('Inserir tabela', Icons.table_chart_outlined, createTable),
      ('Inserir lista de tarefas', Icons.checklist, createChecklist),
      if (widget.document?.pdfBackground != null)
        (
          'Ler e pesquisar texto do PDF',
          Icons.find_in_page_outlined,
          readPdfText
        ),
      ('Camadas da página', Icons.layers_outlined, showLayers),
      ('Tornar manuscrito pesquisável', Icons.manage_search, indexHandwriting),
      (
        'Extrair texto da imagem selecionada',
        Icons.document_scanner_outlined,
        extractImageText
      ),
      ('Revisões programadas', Icons.event_repeat, showScheduledReviews),
      (
        'Modelos e recortes',
        Icons.collections_bookmark_outlined,
        () => showLibrary()
      ),
      (
        'Salvar página como modelo',
        Icons.dashboard_customize_outlined,
        saveTemplate
      ),
      (
        'Guardar imagem nos recortes',
        Icons.add_photo_alternate_outlined,
        saveSticker
      ),
      ('Adicionar link para página', Icons.link, createLink),
      ('Cobrir resposta com cartão', Icons.crop_free, createReview),
      (
        reviewing ? 'Sair do modo de revisão' : 'Modo de revisão',
        Icons.quiz_outlined,
        toggleReview
      ),
      (
        audio.pending ? 'Parar e salvar áudio' : 'Gravar áudio',
        Icons.mic_none,
        audioAction
      ),
      (
        'Links, cartões e áudios',
        Icons.inventory_2_outlined,
        () => showLibrary(pageOnly: true)
      ),
    ];
    final selected = await showModalBottomSheet<int>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (context) => SafeArea(
            child: SizedBox(
                height: math.min(MediaQuery.sizeOf(context).height * .75, 540),
                child: ListView(children: [
                  const ListTile(
                      title: Text('Estudo e organização',
                          style: TextStyle(fontWeight: FontWeight.bold))),
                  for (int i = 0; i < actions.length; i++)
                    ListTile(
                        leading: Icon(actions[i].$2),
                        title: Text(actions[i].$1),
                        onTap: () => Navigator.pop(context, i)),
                ]))));
    if (selected != null && mounted && !busy) actions[selected].$3();
  }

  Future<void> showTags() => _run(() async {
        final page = widget.document;
        if (page == null) return;
        await editPageTags(context, widget.storage, widget.notebookId, page.id,
            widget.onSaved);
      });
  Future<void> readPdfText() => _run(() async {
        final background = widget.document?.pdfBackground;
        if (background == null || !await widget.saveInk() || !mounted) return;
        await Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => PdfTextReader(
                storage: widget.storage,
                notebookId: widget.notebookId,
                background: background,
                onSaved: widget.onSaved)));
      });
  Future<void> createTable() async {
    final page = widget.document;
    if (page == null || busy) return;
    final record = WorkspaceRecord(
        id: WorkspaceRecord.newId('table'),
        kind: 'table',
        title: 'Tabela',
        notebookId: widget.notebookId,
        pageId: page.id,
        updatedAt: DateTime.now().toUtc(),
        data: PageTableData(
                cells: List.generate(3, (_) => List.filled(3, '')),
                width: 600,
                rowHeight: 72)
            .fit(page.canvasSize())
            .toJson());
    await editTable(record, page.canvasSize(), 0, 0, creating: true);
  }

  Future<void> createChecklist() => _run(() async {
        final page = widget.document;
        if (page == null) return;
        final title = await _name(context, 'Nome da lista', 'Tarefas');
        if (title == null || !mounted) return;
        final list = WorkspaceRecord(
            id: WorkspaceRecord.newId('checklist'),
            kind: 'checklist',
            title: title,
            notebookId: widget.notebookId,
            pageId: page.id,
            updatedAt: DateTime.now().toUtc(),
            data: const {
              'x': 80.0,
              'y': 100.0,
              'width': 620.0,
              'height': 420.0
            });
        await save(list);
        if (mounted) await _checklistDialog(list, page.canvasSize());
      });
  Future<void> _checklistDialog(WorkspaceRecord list, Size size) =>
      showDialog<void>(
          context: context,
          builder: (_) => ChecklistDialog(
              storage: widget.storage,
              list: list,
              pageSize: size,
              onSaved: widget.onSaved));
  Future<void> editChecklist(WorkspaceRecord list, Size size) =>
      _run(() => _checklistDialog(list, size));
  Future<void> toggleTask(WorkspaceRecord item) => _run(() async {
        final latest = await widget.storage.loadResources();
        if (!latest.any((r) => r.id == item.data['listId'] && !r.deleted)) {
          return;
        }
        await widget.storage.saveResourceChecked(
            item.copyWith(
                data: {...item.data, 'done': item.data['done'] != true}),
            item);
        widget.onSaved();
        await _reload();
      });
  Future<void> openPdfSource(WorkspaceRecord record) => _run(() async {
        if (!await widget.saveInk() || !mounted) return;
        await Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => PdfTextReader(
                storage: widget.storage,
                notebookId: widget.notebookId,
                background: PdfPageBackground.fromJson(record.data),
                onSaved: widget.onSaved)));
      });

  Future<void> editTable(
          WorkspaceRecord record, Size pageSize, int row, int column,
          {bool creating = false}) =>
      _run(() async {
        await showDialog<void>(
            context: context,
            builder: (_) => PageTableDialog(
                record: record,
                pageSize: pageSize,
                row: row,
                column: column,
                onSave: (next) async {
                  if (creating && next.deleted) return;
                  await widget.storage
                      .saveResourceChecked(next, creating ? null : record);
                  widget.onSaved();
                  await _reload();
                }));
      });
  Future<void> moveTable(WorkspaceRecord record, PageTableData data) =>
      _run(() async {
        await widget.storage
            .saveResourceChecked(record.copyWith(data: data.toJson()), record);
        widget.onSaved();
        await _reload();
      });

  Future<void> showLayers() async {
    if (busy ||
        widget.ink == null ||
        widget.document == null ||
        widget.ink!.isDrawing) {
      return;
    }
    await showDialog<void>(
        context: context,
        builder: (_) => PageLayersDialog(
            storage: widget.storage,
            ink: widget.ink!,
            notebookId: widget.notebookId,
            pageId: widget.document!.id,
            onSaved: widget.onSaved));
  }

  Future<void> indexHandwriting() => _run(() async {
        if (!Platform.isAndroid) {
          message(
              'Reconheça a escrita no Android. Após sincronizar, a pesquisa também funciona no Windows.');
          return;
        }
        final ink = widget.ink;
        final doc = widget.document;
        if (ink == null || doc == null) return;
        final strokes = searchableStrokes(ink.strokes);
        if (strokes.isEmpty) {
          message('Esta página não contém escrita à mão.');
          return;
        }
        final fingerprint = handwritingFingerprint(strokes);
        const service = HandwritingRecognitionService();
        final text = await showDialog<String>(
            context: context,
            builder: (_) => RecognitionReviewDialog(
                title: 'Pesquisar escrita à mão',
                confirmLabel: 'Salvar para pesquisa',
                handwriting: service,
                recognize: () => recognizeHandwritingPage(service, strokes)));
        if (text == null || !mounted) return;
        if (widget.document?.id != doc.id ||
            handwritingFingerprint(ink.strokes) != fingerprint) {
          message(
              'A escrita mudou. Reconheça a página novamente para atualizar a pesquisa.');
          return;
        }
        if (!await widget.saveInk()) return;
        await save(WorkspaceRecord(
            id: 'handwriting-index-${doc.id}',
            kind: 'handwriting-index',
            title: doc.title,
            notebookId: widget.notebookId,
            pageId: doc.id,
            updatedAt: DateTime.now().toUtc(),
            data: {'text': text, 'fingerprint': fingerprint}));
        message(
            'Escrita pesquisável. Os traços originais foram mantidos. Atualize o reconhecimento após alterar a escrita.');
      });

  Future<void> extractImageText() => _run(() async {
        final ink = widget.ink;
        final selected = ink?.selectedImage;
        if (ink == null || selected == null) {
          ink?.selectTool(EditorTool.image);
          message('Selecione uma imagem ou recorte na página primeiro.');
          return;
        }
        final pageId = widget.document?.id;
        final file = await widget.storage.findImageAsset(selected.assetId);
        if (file == null) {
          message('Baixe esta imagem pelo Google Drive antes de reconhecer.');
          return;
        }
        if (!mounted) return;
        final text = await showDialog<String>(
            context: context,
            builder: (_) => RecognitionReviewDialog(
                title: 'Texto da imagem',
                confirmLabel: 'Inserir texto editável',
                recognize: () =>
                    const ImageTextService().recognize(file.path)));
        if (text == null || !mounted) return;
        if (widget.document?.id != pageId ||
            !ink.imageBlocks.any(
                (b) => b.id == selected.id && b.assetId == selected.assetId)) {
          message('A página ou imagem mudou. Repita a extração.');
          return;
        }
        if (!ink.insertExtractedText(text)) {
          await Clipboard.setData(ClipboardData(text: text));
          message(
              'Sem espaço livre ou camada bloqueada. O texto foi copiado para você colar em outra página.');
          return;
        }
        await widget.saveInk();
        message(
            'Texto inserido em uma área livre. A imagem original foi mantida.');
      });

  Future<void> rateCard(WorkspaceRecord card) => _run(() async {
        final rating = await showDialog<ReviewRating>(
            context: context,
            builder: (ctx) => AlertDialog(
                    title: const Text('Como foi sua resposta?'),
                    content: const Text(
                        'Errei: repetir em 10 minutos. Difícil: intervalo curto. Fácil: aumentar o intervalo.'),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(ctx),
                          child: const Text('Cancelar')),
                      TextButton(
                          onPressed: () =>
                              Navigator.pop(ctx, ReviewRating.again),
                          child: const Text('Errei')),
                      TextButton(
                          onPressed: () =>
                              Navigator.pop(ctx, ReviewRating.hard),
                          child: const Text('Difícil')),
                      FilledButton(
                          onPressed: () =>
                              Navigator.pop(ctx, ReviewRating.easy),
                          child: const Text('Fácil'))
                    ]));
        if (rating == null || !mounted) return;
        await _reload();
        if (!records.any((r) => r.id == card.id && !r.deleted)) return;
        final next = ReviewSchedule.rate(
            card,
            ReviewSchedule.progressFor(card, records),
            rating,
            DateTime.now().toUtc());
        await widget.storage.saveReviewProgress(
            next,
            WorkspaceRecord(
                id: WorkspaceRecord.newId('review-event'),
                kind: 'review-event',
                title: card.title,
                notebookId: card.notebookId,
                pageId: card.pageId,
                updatedAt: next.updatedAt,
                data: {
                  'cardId': card.id,
                  'reviewedAt': next.data['reviewedAt'],
                  'rating': rating.name
                }));
        widget.onSaved();
        await _reload();
        if (mounted) {
          setState(() {
            revealed.remove(card.id);
            revision++;
          });
        }
        final due = ReviewSchedule.dueAt(next).toLocal();
        message(
            'Próxima revisão: ${due.day}/${due.month}/${due.year} às ${due.hour}:${due.minute.toString().padLeft(2, '0')}.');
      });

  Future<void> showScheduledReviews() => _run(() async {
        await _reload();
        final library = await widget.storage.loadLibrary();
        final pages = {
          for (final n in library.notebooks)
            for (final p in n.pages) p.id: '${n.title} · ${p.title}'
        };
        final cards = records
            .where((r) =>
                !r.deleted && r.kind == 'review' && pages.containsKey(r.pageId))
            .toList()
          ..sort((a, b) =>
              ReviewSchedule.dueAt(ReviewSchedule.progressFor(a, records))
                  .compareTo(ReviewSchedule.dueAt(
                      ReviewSchedule.progressFor(b, records))));
        final now = DateTime.now().toUtc();
        final dueCount = ReviewSchedule.dueCards(records, now,
                existingPageIds: pages.keys.toSet())
            .length;
        if (!mounted) return;
        final selected = await showDialog<WorkspaceRecord>(
            context: context,
            builder: (ctx) => AlertDialog(
                    title: Text('Revisões · $dueCount pendente(s)'),
                    content: SizedBox(
                        width: 520,
                        height: 380,
                        child: cards.isEmpty
                            ? const Center(
                                child: Text(
                                    'Crie cartões cobrindo respostas para começar.'))
                            : ListView.builder(
                                itemCount: cards.length,
                                itemBuilder: (_, i) {
                                  final card = cards[i],
                                      progress = ReviewSchedule.progressFor(
                                          cards[i], records);
                                  final due = ReviewSchedule.dueAt(progress);
                                  final local = due.toLocal();
                                  return ListTile(
                                      leading: Icon(due.isAfter(now)
                                          ? Icons.schedule
                                          : Icons.quiz_outlined),
                                      title: Text(pages[card.pageId]!),
                                      subtitle: Text(progress == null
                                          ? 'Novo · pronto para revisar'
                                          : due.isAfter(now)
                                              ? 'Próxima: ${local.day}/${local.month} ${local.hour}:${local.minute.toString().padLeft(2, '0')}'
                                              : 'Revisar agora'),
                                      trailing: const Icon(Icons.open_in_new),
                                      onTap: () => Navigator.pop(ctx, card));
                                })),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(ctx),
                          child: const Text('Fechar'))
                    ]));
        if (selected != null && mounted) {
          setState(() {
            busy = false;
            reviewing = true;
            revealed.clear();
            revision++;
          });
          await openTarget(NotebookTarget(
              selected.notebookId!, pages[selected.pageId]!,
              pageId: selected.pageId));
          message(
              'Ative o modo de revisão, revele a resposta e toque em Avaliar cartão.');
        }
      });

  @override
  void dispose() {
    if (identical(widget.controller._state, this)) {
      widget.controller._state = null;
    }
    widget.storage.resourceChanges.removeListener(_reload);
    widget.ink?.removeListener(_inkChanged);
    audio.removeListener(_audioChanged);
    audio.dispose();
    unawaited(player.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.ink == null || widget.document == null) return widget.child;
    return PageToolsScope(
        tools: this,
        revision: revision,
        child: Column(children: [
          if (!widget.ink!.canCreateObjects)
            Material(
                child: ListTile(
                    dense: true,
                    leading: const Icon(Icons.lock_outline),
                    title: const Text('Camada ativa oculta ou bloqueada'),
                    trailing: TextButton(
                        onPressed: showLayers,
                        child: const Text('Escolher camada')))),
          if (reviewing && revealed.isNotEmpty)
            Material(
                child: Wrap(children: [
              for (final card in records.where((r) =>
                  !r.deleted && r.kind == 'review' && revealed.contains(r.id)))
                TextButton.icon(
                    onPressed: busy ? null : () => rateCard(card),
                    icon: const Icon(Icons.rate_review_outlined),
                    label: const Text('Avaliar cartão revelado'))
            ])),
          if (placing != null)
            Material(
                color: Colors.blue.shade50,
                child: Row(children: [
                  const SizedBox(width: 8),
                  Expanded(
                      child: Text(placing == 'space'
                          ? 'Toque no intervalo onde deseja abrir espaço.'
                          : placing == 'comment'
                              ? 'Toque no ponto do comentário.'
                              : 'Arraste na folha para definir a área.')),
                  TextButton(
                      onPressed: () => setState(() {
                            placing = null;
                            revision++;
                          }),
                      child: const Text('Cancelar')),
                ])),
          if (audio.pending || audio.busy || audio.error != null)
            Material(
                color: Colors.red.shade50,
                child: Row(children: [
                  const Padding(
                      padding: EdgeInsets.all(8),
                      child: Icon(Icons.mic, color: Colors.red)),
                  Expanded(
                      child: Text(audio.error ??
                          '${audio.recording ? "Gravando" : "Salvando áudio"} · ${audioTime(audio.elapsed.inMilliseconds)}')),
                  IconButton(
                      tooltip: 'Marcar trecho do áudio',
                      onPressed: audio.recording ? markAudio : null,
                      icon: const Icon(Icons.bookmark_add_outlined)),
                  TextButton(
                      onPressed: audio.busy
                          ? null
                          : audio.pending
                              ? audio.stop
                              : audio.clearError,
                      child: Text(audio.pending ? 'Parar e salvar' : 'Fechar')),
                ])),
          Expanded(child: widget.child),
        ]));
  }
}

class PageToolsOverlay extends StatefulWidget {
  const PageToolsOverlay(
      {required this.pageId, required this.pageSize, this.ink, super.key});
  final InkController? ink;
  final String pageId;
  final Size pageSize;
  @override
  State<PageToolsOverlay> createState() => _PageToolsOverlayState();
}

class _PageToolsOverlayState extends State<PageToolsOverlay> {
  List<WorkspaceRecord> _layers = [];
  bool _scheduled = false;
  @override
  void initState() {
    super.initState();
    widget.ink?.addListener(_scheduleLayers);
  }

  @override
  void didUpdateWidget(PageToolsOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.ink != widget.ink) {
      oldWidget.ink?.removeListener(_scheduleLayers);
      widget.ink?.addListener(_scheduleLayers);
    }
  }

  void _scheduleLayers() {
    if (_scheduled || widget.ink == null || widget.ink!.isDrawing) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (mounted && widget.ink != null) {
        applyPageLayers(widget.ink!, _layers, widget.pageId);
      }
    });
  }

  @override
  void dispose() {
    widget.ink?.removeListener(_scheduleLayers);
    super.dispose();
  }

  Offset? start, end;
  int? pointer;
  Offset clamp(Offset p) => Offset(p.dx.clamp(0, widget.pageSize.width),
      p.dy.clamp(0, widget.pageSize.height));
  @override
  Widget build(BuildContext context) {
    final tools = PageToolsScope.of(context)?.tools;
    if (tools == null) return const SizedBox.shrink();
    widget.ink?.inputOptions = InputOptions.of(tools.widget.storage);
    _layers = tools.records;
    _scheduleLayers();
    return Positioned.fill(
        child: Stack(children: [
      if (widget.ink != null)
        Positioned.fill(
            child: IgnorePointer(
                child: ListenableBuilder(
                    listenable: widget.ink!,
                    builder: (_, child) => CustomPaint(
                        painter: AlignmentGuidePainter(
                            widget.ink!.alignmentGuides))))),
      for (final list in tools.records.where((r) =>
          !r.deleted && r.kind == 'checklist' && r.pageId == widget.pageId))
        PageChecklistBlock(
            list: list,
            items: checklistItems(tools.records, list.id),
            pageSize: widget.pageSize,
            onEdit: () => tools.editChecklist(list, widget.pageSize),
            onToggle: tools.toggleTask),
      for (final comment in tools.records.where((r) =>
          !r.deleted && r.kind == 'comment' && r.pageId == widget.pageId))
        Positioned.fromRect(
            rect: recordRect(comment),
            child: Material(
                color: Colors.amber.shade100,
                shape: const CircleBorder(),
                child: IconButton(
                    padding: EdgeInsets.zero,
                    tooltip: comment.title,
                    iconSize: 23,
                    icon: const Icon(Icons.comment_outlined),
                    onPressed:
                        tools.busy ? null : () => tools.editComment(comment)))),
      for (final link in tools.records.where((r) =>
          !r.deleted && r.kind == 'pdf-link' && r.pageId == widget.pageId))
        Positioned.fromRect(
            rect: recordRect(link),
            child: Material(
                color: Colors.indigo.shade50,
                child: InkWell(
                    onTap: () => tools.openPdfSource(link),
                    child: Center(child: Text('↗ ${link.title}'))))),
      for (final record in tools.records.where(
          (r) => !r.deleted && r.kind == 'table' && r.pageId == widget.pageId))
        PageTableBlock(
            key: ValueKey(record.id),
            record: record,
            pageSize: widget.pageSize,
            onEdit: (row, col) =>
                tools.editTable(record, widget.pageSize, row, col),
            onMove: (data) => tools.moveTable(record, data)),
      for (final record in tools.records.where((r) =>
          !r.deleted &&
          r.pageId == widget.pageId &&
          (r.kind == 'review' || r.kind == 'link')))
        Positioned.fromRect(
          rect: recordRect(record),
          child: record.kind == 'link'
              ? Material(
                  color: Colors.indigo.shade50,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                      side: const BorderSide(color: Colors.indigo)),
                  child: InkWell(
                      onTap: () => tools.openTarget(NotebookTarget(
                          record.data['targetNotebookId'] as String, record.title,
                          pageId: record.data['targetPageId'] as String?)),
                      child: Center(
                          child: Padding(
                              padding: const EdgeInsets.all(5),
                              child: Text('↗ ${record.title}',
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis)))))
              : !tools.reviewing
                  ? IgnorePointer(
                      child: DecoratedBox(
                          decoration:
                              BoxDecoration(border: Border.all(color: Colors.orange))))
                  : GestureDetector(onTap: () => tools.toggleCard(record.id), child: Container(key: ValueKey('review-card-${record.id}'), decoration: BoxDecoration(color: tools.revealed.contains(record.id) ? Colors.transparent : const Color(0xFF6750A4), border: Border.all(color: Colors.deepPurple, width: 2)), child: tools.revealed.contains(record.id) ? null : const Center(child: Text('Toque para revelar', style: TextStyle(color: Colors.white))))),
        ),
      if (tools.placing != null && tools.widget.document?.id == widget.pageId)
        Positioned.fill(
            child: Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: (e) {
                  if (pointer != null) return;
                  setState(() {
                    pointer = e.pointer;
                    start = end = clamp(e.localPosition);
                  });
                },
                onPointerMove: (e) {
                  if (e.pointer == pointer) {
                    setState(() => end = clamp(e.localPosition));
                  }
                },
                onPointerCancel: (e) {
                  if (e.pointer == pointer) {
                    setState(() {
                      pointer = null;
                      start = end = null;
                    });
                  }
                },
                onPointerUp: (e) {
                  if (e.pointer != pointer) return;
                  final rect = Rect.fromPoints(start!, clamp(e.localPosition));
                  setState(() {
                    pointer = null;
                    start = end = null;
                  });
                  unawaited(tools.place(rect, widget.pageId));
                },
                child: ColoredBox(
                    color: Colors.blue.withAlpha(12),
                    child: Stack(children: [
                      if (start != null && end != null)
                        Positioned.fromRect(
                            rect: tools.placing == 'space'
                                ? Rect.fromLTWH(
                                    0, start!.dy, widget.pageSize.width, 3)
                                : Rect.fromPoints(start!, end!),
                            child: DecoratedBox(
                                decoration: BoxDecoration(
                                    color: Colors.blue.withAlpha(35),
                                    border: Border.all(
                                        color: Colors.blue, width: 2)))),
                    ])))),
    ]));
  }
}

class _ResourceDialog extends StatefulWidget {
  const _ResourceDialog({required this.tools, required this.pageOnly});
  final PageToolsState tools;
  final bool pageOnly;
  @override
  State<_ResourceDialog> createState() => _ResourceDialogState();
}

class _ResourceDialogState extends State<_ResourceDialog> {
  final Map<String, int> _visibleMarkers = {};
  late Future<List<WorkspaceRecord>> future =
      widget.tools.widget.storage.loadResources();
  String filter = '';
  void refresh() {
    if (mounted) {
      setState(() => future = widget.tools.widget.storage.loadResources());
    }
  }

  @override
  void initState() {
    super.initState();
    widget.tools.widget.storage.resourceChanges.addListener(refresh);
  }

  @override
  void dispose() {
    widget.tools.widget.storage.resourceChanges.removeListener(refresh);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
          title: Text(widget.pageOnly
              ? 'Links, cartões e áudios'
              : 'Modelos e recortes'),
          content: SizedBox(
              width: 620,
              height: 430,
              child: Column(children: [
                TextField(
                    decoration: const InputDecoration(labelText: 'Buscar'),
                    onChanged: (v) => setState(() => filter = v)),
                Expanded(
                    child: FutureBuilder<List<WorkspaceRecord>>(
                        future: future,
                        builder: (_, snapshot) {
                          if (snapshot.hasError) {
                            return const Center(
                                child: Text(
                                    'Não foi possível carregar. Feche e tente novamente.'));
                          }
                          if (!snapshot.hasData) {
                            return const Center(
                                child: CircularProgressIndicator());
                          }
                          final items = snapshot.data!
                              .where((r) =>
                                  !r.deleted &&
                                  r.title
                                      .toLowerCase()
                                      .contains(filter.toLowerCase()) &&
                                  (widget.pageOnly
                                      ? r.pageId ==
                                              widget
                                                  .tools.widget.document?.id &&
                                          ['audio', 'link', 'review', 'comment']
                                              .contains(r.kind)
                                      : ['template', 'sticker', 'fragment']
                                          .contains(r.kind)))
                              .toList();
                          if (items.isEmpty) {
                            return const Center(
                                child: Text('Nenhum item salvo ainda.'));
                          }
                          return ListView.builder(
                              itemCount: items.length,
                              itemBuilder: (_, index) {
                                final r = items[index];
                                return Column(children: [
                                  ListTile(
                                      title: Text(r.title),
                                      subtitle: Text(switch (r.kind) {
                                        'fragment' =>
                                          'Trecho editável • inserir nesta página',
                                        'comment' => 'Comentário da página',
                                        'template' =>
                                          'Modelo • cria uma nova página',
                                        'sticker' =>
                                          'Recorte • inserir nesta página',
                                        'link' => 'Link para outra página',
                                        'review' => 'Cartão de revisão',
                                        _ => r.data['ready'] == true
                                            ? 'Áudio • ${audioTime((r.data['durationMs'] as num?)?.toInt() ?? 0)}'
                                            : 'Áudio não finalizado • arquivo preservado',
                                      }),
                                      leading: Icon(switch (r.kind) {
                                        'fragment' => Icons.draw_outlined,
                                        'comment' => Icons.comment_outlined,
                                        'template' =>
                                          Icons.auto_awesome_mosaic_outlined,
                                        'sticker' => Icons.image_outlined,
                                        'link' => Icons.link,
                                        'review' =>
                                          Icons.visibility_off_outlined,
                                        _ => Icons.headphones
                                      }),
                                      onTap: () async {
                                        if (r.kind == 'comment') {
                                          Navigator.pop(context);
                                          await widget.tools.editComment(r);
                                          return;
                                        }
                                        if (r.kind == 'audio') {
                                          await widget.tools.playAudio(r);
                                          return;
                                        }
                                        if (r.kind == 'link') {
                                          Navigator.pop(context);
                                          await widget.tools.openTarget(
                                              NotebookTarget(
                                                  r.data['targetNotebookId']
                                                      as String,
                                                  r.title,
                                                  pageId: r.data['targetPageId']
                                                      as String?));
                                          return;
                                        }
                                        if (r.kind == 'review') {
                                          Navigator.pop(context);
                                          if (!widget.tools.reviewing) {
                                            widget.tools.toggleReview();
                                          }
                                          widget.tools.toggleCard(r.id);
                                          return;
                                        }
                                        Navigator.pop(context);
                                        await widget.tools.useResource(r);
                                      },
                                      trailing: IconButton(
                                          tooltip: 'Remover item',
                                          onPressed: () =>
                                              widget.tools.deleteRecord(r),
                                          icon: const Icon(
                                              Icons.delete_outline))),
                                  if (r.kind == 'audio') ...[
                                    if (r.data['ready'] != true)
                                      TextButton(
                                          onPressed: () =>
                                              widget.tools.recoverAudio(r),
                                          child: const Text(
                                              'Recuperar arquivo local para sincronizar')),
                                    for (final marker
                                        in (r.data['markers'] as List? ?? [])
                                            .take(_visibleMarkers[r.id] ?? 20))
                                      ListTile(
                                          dense: true,
                                          title: Text(
                                              '${audioTime((marker['ms'] as num).toInt())} · ${marker['label']}'),
                                          leading: const Icon(Icons.play_arrow),
                                          onTap: () => widget.tools.playAudio(r,
                                              milliseconds:
                                                  (marker['ms'] as num)
                                                      .toInt()),
                                          trailing: IconButton(
                                              tooltip:
                                                  'Abrir anotação deste trecho',
                                              icon:
                                                  const Icon(Icons.open_in_new),
                                              onPressed: () async {
                                                Navigator.pop(context);
                                                await widget.tools.openTarget(
                                                    NotebookTarget(
                                                        marker['notebookId']
                                                            as String,
                                                        marker['label']
                                                            as String,
                                                        pageId: marker['pageId']
                                                            as String));
                                              })),
                                    if ((r.data['markers'] as List? ?? [])
                                            .length >
                                        (_visibleMarkers[r.id] ?? 20))
                                      TextButton(
                                          onPressed: () => setState(() {
                                                _visibleMarkers[r.id] =
                                                    (_visibleMarkers[r.id] ??
                                                            20) +
                                                        20;
                                              }),
                                          child: const Text(
                                              'Mostrar mais trechos')),
                                  ],
                                ]);
                              });
                        })),
              ])),
          actions: [
            if (!widget.pageOnly)
              TextButton(
                  onPressed: () async {
                    await widget.tools.importSticker();
                    refresh();
                  },
                  child: const Text('Importar imagem')),
            if (widget.pageOnly)
              TextButton(
                  onPressed: widget.tools.player.stop,
                  child: const Text('Parar áudio')),
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Fechar')),
          ]);
}

Future<String?> _name(BuildContext context, String title, String initial,
        {String? help}) =>
    showDialog<String>(
        context: context,
        builder: (_) =>
            _NameDialog(title: title, initial: initial, help: help));

class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.title, required this.initial, this.help});
  final String title, initial;
  final String? help;
  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final controller = TextEditingController(text: widget.initial);
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  void confirm() {
    if (controller.text.trim().isNotEmpty) {
      Navigator.pop(context, controller.text.trim());
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
          title: Text(widget.title),
          content: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (widget.help != null) Text(widget.help!),
            TextField(
                controller: controller,
                maxLength: 120,
                onSubmitted: (_) => confirm(),
                decoration: const InputDecoration(labelText: 'Nome')),
          ])),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancelar')),
            FilledButton(onPressed: confirm, child: const Text('Confirmar'))
          ]);
}
