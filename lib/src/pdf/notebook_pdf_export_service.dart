import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:image/image.dart' as im;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart' as rx;

import '../model/ink_document.dart';
import '../editor/ink_canvas.dart';
import '../model/notebook_library.dart';
import '../storage/notebook_storage.dart';
import '../workspace/page_layers.dart';
import '../workspace/page_table.dart';
import '../workspace/page_checklist.dart';
import '../model/workspace_record.dart';
import 'pdf_annotations.dart';

class PdfExportProgress {
  const PdfExportProgress({
    required this.currentPage,
    required this.totalPages,
    required this.pageTitle,
  });

  final int currentPage;
  final int totalPages;
  final String pageTitle;
}

class PdfExportFailure implements Exception {
  const PdfExportFailure(this.message);

  final String message;

  @override
  String toString() => message;
}

typedef PdfExportProgressCallback = void Function(PdfExportProgress progress);

class NotebookPdfExportService {
  const NotebookPdfExportService(this.storage);

  static const double _plainPageWidth = 595.28;
  static const double _renderDpiScale = 2;
  static const double _maximumBackgroundPixels = 2200;

  final NotebookStorage storage;

  Future<String?> exportNotebookById(
    String notebookId, {
    required Set<String> pageIds,
    PdfExportProgressCallback? onProgress,
  }) async {
    final InkNotebook notebook = await _loadNotebook(notebookId);
    return exportNotebook(
      notebook,
      pageIds: pageIds,
      onProgress: onProgress,
    );
  }

  Future<Uint8List> buildNotebookById(
    String notebookId, {
    required Set<String> pageIds,
    PdfExportProgressCallback? onProgress,
  }) async {
    final InkNotebook notebook = await _loadNotebook(notebookId);
    return buildNotebook(
      notebook,
      pageIds: pageIds,
      onProgress: onProgress,
    );
  }

  Future<String?> exportNotebook(
    InkNotebook notebook, {
    Set<String>? pageIds,
    PdfExportProgressCallback? onProgress,
  }) async {
    final List<InkPageSummary> selectedPages = _pagesForExport(
      notebook,
      pageIds,
    );
    final Uint8List bytes = await buildNotebook(
      notebook,
      pageIds: pageIds,
      onProgress: onProgress,
    );
    final String fileTitle = selectedPages.length == 1
        ? '${notebook.title} - ${selectedPages.single.title}'
        : notebook.title;
    return FilePicker.saveFile(
      dialogTitle: 'Salvar caderno como PDF',
      fileName: '${_safeFileName(fileTitle)}.pdf',
      type: FileType.custom,
      allowedExtensions: const <String>['pdf'],
      bytes: bytes,
      lockParentWindow: true,
    );
  }

  Future<Uint8List> buildNotebook(
    InkNotebook notebook, {
    Set<String>? pageIds,
    PdfExportProgressCallback? onProgress,
  }) async {
    final List<InkPageSummary> selectedPages = _pagesForExport(
      notebook,
      pageIds,
    );

    final ByteData fontData =
        await rootBundle.load('assets/fonts/Roboto-Regular.ttf');
    final pw.Font font = pw.Font.ttf(fontData);
    final pw.Document output = pw.Document(
      title: notebook.title,
      author: 'InkSync',
      creator: 'InkSync',
      producer: 'InkSync',
    );
    final Map<String, rx.PdfDocument> sourceDocuments =
        <String, rx.PdfDocument>{};
    final Map<String, pw.ImageProvider> imageAssets =
        <String, pw.ImageProvider>{};

    try {
      final resources = await storage.loadResources();
      for (int index = 0; index < selectedPages.length; index++) {
        final InkPageSummary summary = selectedPages[index];
        final InkDocument document;
        try {
          document =
              visibleDocument(await storage.loadPage(summary.id), resources);
        } on FileSystemException {
          throw PdfExportFailure(
            'A página “${summary.title}” ainda não está disponível neste aparelho.',
          );
        }

        final _ExportPage exportPage = await _preparePage(
          document,
          sourceDocuments,
        );
        await _prepareImageAssets(document, imageAssets);
        final customInk = await _renderCustomInk(document);
        output.addPage(
          pw.Page(
            pageFormat: exportPage.pageFormat,
            clip: true,
            build: (pw.Context context) => _buildPage(
              document,
              exportPage,
              font,
              imageAssets,
              resources,
              customInk,
            ),
          ),
        );
        onProgress?.call(
          PdfExportProgress(
            currentPage: index + 1,
            totalPages: selectedPages.length,
            pageTitle: summary.title,
          ),
        );
      }
      return await output.save();
    } on PdfExportFailure {
      rethrow;
    } catch (_) {
      throw const PdfExportFailure(
        'Não foi possível gerar o PDF deste caderno.',
      );
    } finally {
      for (final rx.PdfDocument source in sourceDocuments.values) {
        await source.dispose();
      }
    }
  }

  Future<void> _prepareImageAssets(
    InkDocument document,
    Map<String, pw.ImageProvider> cache,
  ) async {
    for (final InkImageBlock block in document.imageBlocks) {
      if (cache.containsKey(block.assetId)) continue;
      final File? file = await storage.findImageAsset(block.assetId);
      if (file == null) {
        throw PdfExportFailure(
          'A imagem “${block.sourceName}” ainda não foi baixada neste aparelho.',
        );
      }
      final im.Image? decoded = im.decodeImage(await file.readAsBytes());
      if (decoded == null) {
        throw PdfExportFailure(
          'A imagem “${block.sourceName}” não pôde ser aberta.',
        );
      }
      cache[block.assetId] = pw.MemoryImage(im.encodePng(decoded));
    }
  }

  Future<InkNotebook> _loadNotebook(String notebookId) async {
    final InkLibrary library = await storage.loadLibrary();
    for (final InkNotebook notebook in library.notebooks) {
      if (notebook.id == notebookId) return notebook;
    }
    throw const PdfExportFailure(
      'O caderno selecionado não foi encontrado neste aparelho.',
    );
  }

  List<InkPageSummary> _pagesForExport(
    InkNotebook notebook,
    Set<String>? pageIds,
  ) {
    if (notebook.pages.isEmpty) {
      throw const PdfExportFailure('Este caderno não possui páginas.');
    }
    if (pageIds == null) return notebook.pages;
    if (pageIds.isEmpty) {
      throw const PdfExportFailure(
        'Selecione pelo menos uma página para exportar.',
      );
    }
    final List<InkPageSummary> selected = notebook.pages
        .where((InkPageSummary page) => pageIds.contains(page.id))
        .toList(growable: false);
    if (selected.isEmpty) {
      throw const PdfExportFailure(
        'As páginas selecionadas não foram encontradas neste caderno.',
      );
    }
    return selected;
  }

  Future<_ExportPage> _preparePage(
    InkDocument document,
    Map<String, rx.PdfDocument> sourceDocuments,
  ) async {
    final PdfPageBackground? background = document.pdfBackground;
    if (background == null) {
      final double height =
          _plainPageWidth * document.pageHeight / document.pageWidth;
      return _ExportPage(
        pageFormat: PdfPageFormat(_plainPageWidth, height),
        canvasWidth: document.pageWidth,
        canvasHeight: document.pageHeight,
      );
    }

    final File? sourceFile = await storage.findPdfAsset(background.assetId);
    if (sourceFile == null) {
      throw PdfExportFailure(
        'O PDF “${background.sourceName}” ainda não foi baixado neste aparelho.',
      );
    }
    final rx.PdfDocument source = sourceDocuments[background.assetId] ??=
        await rx.PdfDocument.openFile(sourceFile.path);
    if (background.pageNumber < 1 ||
        background.pageNumber > source.pages.length) {
      throw PdfExportFailure(
        'A página ${background.pageNumber} de “${background.sourceName}” não foi encontrada.',
      );
    }

    final rx.PdfPage page = source.pages[background.pageNumber - 1];
    final double renderScale = math.min(
      _renderDpiScale,
      _maximumBackgroundPixels / math.max(page.width, page.height),
    );
    final int pixelWidth = math.max(1, (page.width * renderScale).round());
    final int pixelHeight = math.max(1, (page.height * renderScale).round());
    final rx.PdfImage? rendered = await page.render(
      width: pixelWidth,
      height: pixelHeight,
      fullWidth: pixelWidth.toDouble(),
      fullHeight: pixelHeight.toDouble(),
      backgroundColor: 0xFFFFFFFF,
    );
    if (rendered == null) {
      throw PdfExportFailure(
        'Não foi possível preparar a página ${background.pageNumber} de “${background.sourceName}”.',
      );
    }
    try {
      final im.Image raster = rendered.createImageNF();
      final Uint8List jpeg = im.encodeJpg(raster, quality: 90);
      final canvasSize = background.canvasSize();
      return _ExportPage(
        pageFormat: PdfPageFormat(background.pageWidth, background.pageHeight),
        canvasWidth: canvasSize.width,
        canvasHeight: canvasSize.height,
        background: pw.MemoryImage(jpeg),
      );
    } finally {
      rendered.dispose();
    }
  }

  pw.Widget _buildPage(
    InkDocument document,
    _ExportPage exportPage,
    pw.Font font,
    Map<String, pw.ImageProvider> imageAssets,
    List<WorkspaceRecord> resources,
    pw.ImageProvider? customInk,
  ) {
    final double pageWidth = exportPage.pageFormat.width;
    final double pageHeight = exportPage.pageFormat.height;
    final double scaleX = pageWidth / exportPage.canvasWidth;
    final double scaleY = pageHeight / exportPage.canvasHeight;
    final List<pw.Widget> layers = <pw.Widget>[];

    if (exportPage.background case final pw.ImageProvider background) {
      layers.add(
        pw.Positioned(
          left: 0,
          top: 0,
          right: 0,
          bottom: 0,
          child: pw.Image(background, fit: pw.BoxFit.fill),
        ),
      );
    } else {
      layers.add(
        pw.Positioned(
          left: 0,
          top: 0,
          right: 0,
          bottom: 0,
          child: pw.Container(color: _pdfColor(document.paperColorValue)),
        ),
      );
      if (document.paperStyle != PaperStyle.blank ||
          document.paper.template != PaperTemplate.standard) {
        layers.add(
          pw.CustomPaint(
            size: PdfPoint(pageWidth, pageHeight),
            painter: (PdfGraphics canvas, PdfPoint size) => _paintPaperPattern(
              canvas,
              size,
              document.paperStyle,
              document.paper,
              scaleX,
              scaleY,
              exportPage.canvasWidth,
              exportPage.canvasHeight,
            ),
          ),
        );
      }
    }

    final background = document.pdfBackground;
    if (background != null) {
      for (final mark in pdfHighlights(
          resources, background.assetId, background.pageNumber)) {
        for (final r in highlightRects(mark, ui.Size(pageWidth, pageHeight))) {
          layers.add(pw.Positioned(
              left: r.left,
              top: r.top,
              child: pw.SizedBox(
                  width: r.width,
                  height: r.height,
                  child: pw.Opacity(
                      opacity: .4,
                      child: pw.Container(color: PdfColors.amber)))));
        }
      }
    }
    for (final InkImageBlock block in document.imageBlocks) {
      final pw.ImageProvider? image = imageAssets[block.assetId];
      if (image == null) continue;
      layers.add(
        pw.Positioned(
          left: block.dx * scaleX,
          top: block.dy * scaleY,
          child: pw.SizedBox(
            width: block.width * scaleX,
            height: block.height * scaleY,
            child: pw.Transform.rotate(
              angle: block.rotation,
              child: pw.Image(image, fit: pw.BoxFit.fill),
            ),
          ),
        ),
      );
    }

    if (customInk != null) {
      layers.add(
          pw.Positioned.fill(child: pw.Image(customInk, fit: pw.BoxFit.fill)));
    } else {
      layers.add(
        pw.CustomPaint(
          size: PdfPoint(pageWidth, pageHeight),
          painter: (PdfGraphics canvas, PdfPoint size) => _paintStrokes(
            canvas,
            size,
            document.strokes,
            scaleX,
            scaleY,
          ),
        ),
      );
    }
    for (final InkTextBlock block in document.textBlocks) {
      if (block.text.isEmpty) continue;
      layers.add(
        pw.Positioned(
          left: block.dx * scaleX,
          top: block.dy * scaleY,
          child: pw.SizedBox(
            width: block.width * scaleX,
            child: pw.Container(
              decoration: pw.BoxDecoration(
                color: block.backgroundColorValue == null
                    ? null
                    : _pdfColor(block.backgroundColorValue!),
                border: block.hasBorder
                    ? pw.Border.all(
                        color: _pdfColor(block.colorValue),
                        width: math.max(0.6, scaleX * 2),
                      )
                    : null,
              ),
              child: pw.Text(
                block.text,
                textAlign: switch (block.alignment) {
                  InkTextAlignment.left => pw.TextAlign.left,
                  InkTextAlignment.center => pw.TextAlign.center,
                  InkTextAlignment.right => pw.TextAlign.right,
                  InkTextAlignment.justify => pw.TextAlign.justify,
                },
                style: pw.TextStyle(
                  font: font,
                  fontSize: block.fontSize * ((scaleX + scaleY) / 2),
                  color: _pdfColor(block.colorValue),
                  fontWeight:
                      block.bold ? pw.FontWeight.bold : pw.FontWeight.normal,
                  fontStyle:
                      block.italic ? pw.FontStyle.italic : pw.FontStyle.normal,
                ),
              ),
            ),
          ),
        ),
      );
    }

    for (final record in resources.where(
        (r) => !r.deleted && r.kind == 'table' && r.pageId == document.id)) {
      final table = PageTableData.fromRecord(record)
          .fit(ui.Size(exportPage.canvasWidth, exportPage.canvasHeight));
      for (var row = 0; row < table.rows; row++) {
        for (var col = 0; col < table.columns; col++) {
          layers.add(pw.Positioned(
              left: (table.x + col * table.width / table.columns) * scaleX,
              top: (table.y + row * table.rowHeight) * scaleY,
              child: pw.SizedBox(
                  width: table.width / table.columns * scaleX,
                  height: table.rowHeight * scaleY,
                  child: pw.ClipRect(
                      child: pw.Container(
                    padding: pw.EdgeInsets.all(6 * scaleX),
                    decoration: pw.BoxDecoration(
                        color: row == 0
                            ? const PdfColor.fromInt(0xFFF1ECFA)
                            : PdfColors.white,
                        border: pw.Border.all(
                            color: PdfColors.grey, width: .8 * scaleX)),
                    child: pw.Text(table.cells[row][col],
                        style: pw.TextStyle(font: font, fontSize: 18 * scaleX)),
                  )))));
        }
      }
    }
    for (final list in resources.where((r) =>
        !r.deleted && r.kind == 'checklist' && r.pageId == document.id)) {
      final rect = checklistRect(
          list, ui.Size(exportPage.canvasWidth, exportPage.canvasHeight));
      final items = checklistItems(resources, list.id);
      layers.add(pw.Positioned(
          left: rect.left * scaleX,
          top: rect.top * scaleY,
          child: pw.SizedBox(
              width: rect.width * scaleX,
              height: rect.height * scaleY,
              child: pw.Container(
                  padding: const pw.EdgeInsets.all(4),
                  color: const PdfColor.fromInt(0xFFFFF9DF),
                  child: pw.FittedBox(
                      fit: pw.BoxFit.contain,
                      alignment: pw.Alignment.topLeft,
                      child: pw.SizedBox(
                          width: rect.width * scaleX - 8,
                          child: pw.Column(
                              crossAxisAlignment: pw.CrossAxisAlignment.start,
                              children: [
                                pw.Text(list.title,
                                    style: pw.TextStyle(
                                        font: font, fontSize: 22 * scaleX)),
                                for (final item in items)
                                  pw.Padding(
                                      padding: const pw.EdgeInsets.only(top: 5),
                                      child: pw.Text(
                                          '${item.data['done'] == true ? '[x]' : '[ ]'} ${item.title}',
                                          style: pw.TextStyle(
                                              font: font,
                                              fontSize: 18 * scaleX))),
                              ])))))));
    }
    for (final link in resources.where(
        (r) => !r.deleted && r.kind == 'pdf-link' && r.pageId == document.id)) {
      layers.add(pw.Positioned(
          left: ((link.data['x'] as num?) ?? 80) * scaleX,
          top: ((link.data['y'] as num?) ?? 80) * scaleY,
          child: pw.Text('${link.title} - ${link.data['sourceName'] ?? 'PDF'}',
              style: pw.TextStyle(
                  font: font,
                  fontSize: 16 * scaleX,
                  color: PdfColors.indigo))));
    }
    return pw.Stack(fit: pw.StackFit.expand, children: layers);
  }

  Future<pw.ImageProvider?> _renderCustomInk(InkDocument document) async {
    if (!document.strokes.any((s) =>
        s.style == InkStrokeStyle.brush || s.brush != const BrushAppearance())) {
      return null;
    }
    final size = document.canvasSize();
    final scale = math.min(2.0, 3200 / math.max(size.width, size.height));
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder)..scale(scale);
    InkCanvasPainter(
            strokes: document.strokes,
            draftPoints: const [],
            draftColor: const ui.Color(0x00000000),
            draftWidth: 1,
            paintPaper: false)
        .paint(canvas, size);
    final picture = recorder.endRecording();
    final image = await picture.toImage(
        (size.width * scale).ceil(), (size.height * scale).ceil());
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) {
        throw const PdfExportFailure('Não foi possível renderizar os traços.');
      }
      return pw.MemoryImage(data.buffer.asUint8List());
    } finally {
      image.dispose();
      picture.dispose();
    }
  }

  void _paintPaperPattern(
    PdfGraphics canvas,
    PdfPoint size,
    PaperStyle style,
    PaperAppearance paper,
    double scaleX,
    double scaleY,
    double canvasWidth,
    double canvasHeight,
  ) {
    final pageSize = ui.Size(canvasWidth, canvasHeight);
    for (final line in paperLines(style, pageSize, paper)) {
      canvas
        ..setStrokeColor(_pdfColor(line.color))
        ..setLineWidth(line.width * (scaleX + scaleY) / 2)
        ..moveTo(line.start.dx * scaleX, size.y - line.start.dy * scaleY)
        ..lineTo(line.end.dx * scaleX, size.y - line.end.dy * scaleY)
        ..strokePath();
    }
    if (style == PaperStyle.dotted) {
      final color = ui.Color(paper.lineColor);
      canvas.setFillColor(_pdfColor(color
          .withAlpha((color.a * 255 * 1.58).round().clamp(0, 255))
          .toARGB32()));
      for (final dot in paperDots(pageSize, paper)) {
        canvas.drawEllipse(dot.dx * scaleX, size.y - dot.dy * scaleY,
            1.7 * paper.lineWidth * scaleX, 1.7 * paper.lineWidth * scaleY);
      }
      canvas.fillPath();
    }
  }

  void _paintStrokes(
    PdfGraphics canvas,
    PdfPoint size,
    List<InkStroke> strokes,
    double scaleX,
    double scaleY,
  ) {
    final double widthScale = (scaleX + scaleY) / 2;
    canvas
      ..setLineCap(PdfLineCap.round)
      ..setLineJoin(PdfLineJoin.round);
    for (final InkStroke stroke in strokes) {
      final List<InkPoint> points = stroke.points;
      if (points.isEmpty) continue;
      final PdfColor color = _pdfColor(
        stroke.colorValue,
        opacity: switch (stroke.style) {
          InkStrokeStyle.pencil => 0.38,
          InkStrokeStyle.marker => 0.78,
          _ => 1,
        },
      );
      if (points.length == 1) {
        final InkPoint point = points.single;
        final double radius = stroke.width *
            _pressureFactor(point.pressure, stroke.style) *
            widthScale /
            2;
        canvas
          ..setFillColor(color)
          ..drawEllipse(
            point.dx * scaleX,
            size.y - point.dy * scaleY,
            radius,
            radius,
          )
          ..fillPath();
        continue;
      }
      canvas.setStrokeColor(color);
      for (int index = 1; index < points.length; index++) {
        final InkPoint previous = points[index - 1];
        final InkPoint current = points[index];
        final double pressure = (previous.pressure + current.pressure) / 2;
        canvas
          ..setLineWidth(
            stroke.width *
                _segmentWidthFactor(previous, current, pressure, stroke.style) *
                widthScale,
          )
          ..moveTo(previous.dx * scaleX, size.y - previous.dy * scaleY)
          ..lineTo(current.dx * scaleX, size.y - current.dy * scaleY)
          ..strokePath();
      }
    }
  }

  double _pressureFactor(double pressure, InkStrokeStyle style) =>
      switch (style) {
        InkStrokeStyle.ballpoint => 0.8 + pressure * 0.1,
        InkStrokeStyle.fountain => 0.28 + pressure * 1.85,
        InkStrokeStyle.brush => .12 + math.pow(pressure, 1.4) * 2.8,
        InkStrokeStyle.pencil => 0.55 + pressure * 0.65,
        InkStrokeStyle.marker => 1,
        InkStrokeStyle.highlighter => 0.96 + pressure * 0.08,
        InkStrokeStyle.laser => 1,
      };

  double _segmentWidthFactor(
    InkPoint previous,
    InkPoint current,
    double pressure,
    InkStrokeStyle style,
  ) {
    final double pressureFactor = _pressureFactor(pressure, style);
    if (style != InkStrokeStyle.fountain) return pressureFactor;
    final double dx = current.dx - previous.dx;
    final double dy = current.dy - previous.dy;
    final double length = math.sqrt(dx * dx + dy * dy);
    if (length < 0.01) return pressureFactor;
    final double normalX = -dy / length;
    final double normalY = dx / length;
    final double nibProjection =
        (normalX * 0.70710678 - normalY * 0.70710678).abs();
    return pressureFactor * (0.32 + nibProjection * 0.68);
  }

  PdfColor _pdfColor(int value, {double opacity = 1}) => PdfColor(
        ((value >> 16) & 0xFF) / 255,
        ((value >> 8) & 0xFF) / 255,
        (value & 0xFF) / 255,
        (((value >> 24) & 0xFF) / 255) * opacity,
      );

  String _safeFileName(String title) {
    final String safe = title
        .replaceAll(RegExp(r'[<>:"/\\|?*]'), '_')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return safe.isEmpty ? 'Caderno InkSync' : safe;
  }
}

class _ExportPage {
  const _ExportPage({
    required this.pageFormat,
    required this.canvasWidth,
    required this.canvasHeight,
    this.background,
  });

  final PdfPageFormat pageFormat;
  final double canvasWidth;
  final double canvasHeight;
  final pw.ImageProvider? background;
}
