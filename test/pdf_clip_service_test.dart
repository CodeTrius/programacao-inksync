import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as im;
import 'package:inksync/src/model/ink_document.dart';
import 'package:inksync/src/pdf/pdf_clip_service.dart';
import 'package:inksync/src/storage/notebook_storage.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart' as rx;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late NotebookStorage storage;
  const background = PdfPageBackground(
      assetId: 'pdf-source',
      pageNumber: 1,
      pageWidth: 200,
      pageHeight: 100,
      sourceName: 'Cores.pdf');

  setUpAll(() async => rx.pdfrxInitialize(tmpPath: Directory.systemTemp.path));
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('inksync-pdf-clip-test-');
    storage =
        NotebookStorage(documentsDirectoryProvider: () async => directory);
    final pdf = pw.Document();
    pdf.addPage(pw.Page(
        pageFormat: const PdfPageFormat(200, 100, marginAll: 0),
        build: (_) => pw.Row(children: [
              pw.Expanded(child: pw.Container(color: const PdfColor(1, 0, 0))),
              pw.Expanded(child: pw.Container(color: const PdfColor(0, 0, 1))),
            ])));
    pdf.addPage(pw.Page(
        pageFormat: const PdfPageFormat(200, 100, marginAll: 0),
        build: (_) => pw.Container(color: PdfColors.green)));
    await storage.savePdfAsset('pdf-source', await pdf.save());
  });
  tearDown(() async {
    await directory.delete(recursive: true);
  });

  test('recorta a região correta com resolução independente da tela', () async {
    final clip = im.decodePng(await PdfClipService(storage)
        .capture(background, const Rect.fromLTWH(700, 0, 700, 700)))!;
    expect(clip.width, 300);
    expect(clip.height, 300);
    final pixel = clip.getPixel(150, 150);
    expect(pixel.b, 255);
    expect(pixel.r, 0);
    expect(pixel.g, 0);
  });

  test('limita o retângulo às bordas da folha sem adicionar margens', () async {
    final clip = im.decodePng(await PdfClipService(storage)
        .capture(background, const Rect.fromLTRB(-300, -200, 700, 700)))!;
    expect(clip.width, 300);
    expect(clip.height, 300);
    expect(clip.getPixel(150, 150).r, 255);
    expect(clip.getPixel(150, 150).b, 0);
  });

  test('usa a página original correta e não modifica o PDF nem os cadernos',
      () async {
    final file = (await storage.findPdfAsset('pdf-source'))!;
    final before = await file.readAsBytes();
    final snapshot = (jsonDecode(await storage.exportSnapshot())
        as Map<String, dynamic>)
      ..remove('exportedAt');
    const second = PdfPageBackground(
        assetId: 'pdf-source',
        pageNumber: 2,
        pageWidth: 200,
        pageHeight: 100,
        sourceName: 'Cores.pdf');
    final clip = im.decodePng(await PdfClipService(storage)
        .capture(second, const Rect.fromLTWH(0, 0, 1400, 700)))!;
    final pixel = clip.getPixel(100, 100);
    expect(pixel.g, greaterThan(pixel.r));
    expect(pixel.g, greaterThan(pixel.b));
    expect(await file.readAsBytes(), before);
    expect(
        (jsonDecode(await storage.exportSnapshot()) as Map<String, dynamic>)
          ..remove('exportedAt'),
        snapshot);
  });

  test('informa PDF ausente, página inválida e seleção vazia', () async {
    const absent = PdfPageBackground(
        assetId: 'not-downloaded',
        pageNumber: 1,
        pageWidth: 200,
        pageHeight: 100,
        sourceName: 'Ausente.pdf');
    const wrongPage = PdfPageBackground(
        assetId: 'pdf-source',
        pageNumber: 3,
        pageWidth: 200,
        pageHeight: 100,
        sourceName: 'Cores.pdf');
    final service = PdfClipService(storage);
    await expectLater(
        service.capture(absent, const Rect.fromLTWH(0, 0, 100, 100)),
        throwsA(isA<PdfClipFailure>()
            .having((e) => e.message, 'message', contains('download'))));
    await expectLater(
        service.capture(wrongPage, const Rect.fromLTWH(0, 0, 100, 100)),
        throwsA(isA<PdfClipFailure>()));
    await expectLater(
        service.capture(background, Rect.zero), throwsA(isA<PdfClipFailure>()));
    await expectLater(
        service.capture(background, const Rect.fromLTWH(1500, 0, 100, 100)),
        throwsA(isA<PdfClipFailure>()));
    await expectLater(
        service.capture(
            background, const Rect.fromLTWH(double.nan, 0, 100, 100)),
        throwsA(isA<PdfClipFailure>()));
  });

  test('limita memória mesmo ao selecionar uma página muito grande', () async {
    final pdf = pw.Document()
      ..addPage(pw.Page(
          pageFormat: const PdfPageFormat(5000, 5000, marginAll: 0),
          build: (_) => pw.Container(color: PdfColors.white)));
    await storage.savePdfAsset('pdf-large', await pdf.save());
    const large = PdfPageBackground(
        assetId: 'pdf-large',
        pageNumber: 1,
        pageWidth: 5000,
        pageHeight: 5000,
        sourceName: 'Grande.pdf');
    final clip = im.decodePng(await PdfClipService(storage)
        .capture(large, const Rect.fromLTWH(0, 0, 1400, 1400)))!;
    expect(clip.width, lessThanOrEqualTo(2401));
    expect(clip.height, lessThanOrEqualTo(2401));
    expect(clip.width * clip.height, lessThanOrEqualTo(4008004));
  });
}
