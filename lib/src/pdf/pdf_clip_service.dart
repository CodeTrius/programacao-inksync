import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:image/image.dart' as im;
import 'package:pdfrx/pdfrx.dart' as rx;

import '../model/ink_document.dart';
import '../storage/notebook_storage.dart';

class PdfClipFailure implements Exception {
  const PdfClipFailure(this.message);
  final String message;
}

/// Renders only the selected part of the original PDF, independently of the
/// viewport's zoom, without modifying the PDF or allocating a full-page bitmap.
class PdfClipService {
  const PdfClipService(this.storage);
  final NotebookStorage storage;

  Future<Uint8List> capture(
      PdfPageBackground background, Rect selection) async {
    final Size canvas = background.canvasSize();
    if (!selection.isFinite || selection.isEmpty) {
      throw const PdfClipFailure('Selecione uma área do PDF para recortar.');
    }
    final Rect clipped = selection.intersect(Offset.zero & canvas);
    if (clipped.isEmpty) {
      throw const PdfClipFailure('O recorte precisa ficar dentro da página.');
    }
    final file = await storage.findPdfAsset(background.assetId);
    if (file == null) {
      throw const PdfClipFailure(
          'Aguarde o download deste PDF antes de recortar.');
    }
    rx.PdfDocument? source;
    rx.PdfImage? rendered;
    try {
      source = await rx.PdfDocument.openFile(file.path);
      if (background.pageNumber < 1 ||
          background.pageNumber > source.pages.length) {
        throw const PdfClipFailure('Esta página não foi encontrada no PDF.');
      }
      final page = source.pages[background.pageNumber - 1];
      final Rect points = Rect.fromLTRB(
        clipped.left / canvas.width * page.width,
        clipped.top / canvas.height * page.height,
        clipped.right / canvas.width * page.width,
        clipped.bottom / canvas.height * page.height,
      );
      // 216 dpi, limited to 2400 px per edge and 4 megapixels on tablets.
      final double scale = math.min(
          3,
          math.min(
            2400 / math.max(points.width, points.height),
            math.sqrt(4000000 / (points.width * points.height)),
          ));
      final int left = (points.left * scale).floor();
      final int top = (points.top * scale).floor();
      final int width = math.max(1, (points.right * scale).ceil() - left);
      final int height = math.max(1, (points.bottom * scale).ceil() - top);
      rendered = await page.render(
          x: left,
          y: top,
          width: width,
          height: height,
          fullWidth: page.width * scale,
          fullHeight: page.height * scale,
          backgroundColor: 0xFFFFFFFF);
      if (rendered == null) {
        throw const PdfClipFailure(
            'Não foi possível renderizar este trecho do PDF.');
      }
      return await compute(_encodeClip, rendered.createImageNF());
    } on PdfClipFailure {
      rethrow;
    } catch (_) {
      throw const PdfClipFailure(
          'Não foi possível recortar este PDF. Tente novamente.');
    } finally {
      rendered?.dispose();
      await source?.dispose();
    }
  }
}

Uint8List _encodeClip(im.Image raster) => im.encodePng(raster);
