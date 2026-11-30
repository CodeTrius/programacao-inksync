import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as im;
import 'package:inksync/src/model/ink_document.dart';
import 'package:inksync/src/model/notebook_library.dart';
import 'package:inksync/src/pdf/notebook_pdf_export_service.dart';
import 'package:inksync/src/storage/notebook_storage.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart' as rx;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await rx.pdfrxInitialize(tmpPath: Directory.systemTemp.path);
  });

  late Directory temporaryDirectory;
  late NotebookStorage storage;

  setUp(() async {
    temporaryDirectory =
        await Directory.systemTemp.createTemp('inksync-pdf-export-test-');
    storage = NotebookStorage(
      documentsDirectoryProvider: () async => temporaryDirectory,
    );
  });

  tearDown(() async {
    if (await temporaryDirectory.exists()) {
      await temporaryDirectory.delete(recursive: true);
    }
  });

  test('PDF preserva tinta das pontas personalizadas e do pincel', () async {
    final notebook = (await storage.loadLibrary()).notebooks.single;
    final page = notebook.pages.single;
    await storage.savePage(
        notebook.id,
        InkDocument(
            id: page.id,
            title: page.title,
            updatedAt: DateTime.now().toUtc(),
            pageWidth: 400,
            pageHeight: 600,
            paperStyle: PaperStyle.blank,
            strokes: [
              for (final style in [
                InkStrokeStyle.fountain,
                InkStrokeStyle.brush
              ])
                InkStroke(
                    id: style.name,
                    colorValue: 0xFFFF0000,
                    width: 20,
                    style: style,
                    brush: const BrushAppearance(angle: 35, nibWidth: 2),
                    points: List.generate(
                        20,
                        (i) => InkPoint(
                            dx: 40 + i * 12,
                            dy: style == InkStrokeStyle.fountain ? 100 : 300,
                            pressure: .8,
                            tilt: 0,
                            timeMicros: i)))
            ]));
    final bytes = await NotebookPdfExportService(storage)
        .buildNotebookById(notebook.id, pageIds: {page.id});
    final exported = await rx.PdfDocument.openData(bytes);
    try {
      final image = (await exported.pages.single
          .render(width: 400, height: 600, fullWidth: 400, fullHeight: 600))!;
      try {
        for (final y in [100, 300]) {
          final pixel = (y * 400 + 150) * 4;
          expect(image.pixels[pixel + 2], greaterThan(200));
          expect(image.pixels[pixel + 1], lessThan(80));
        }
        final background = (500 * 400 + 150) * 4;
        expect(image.pixels[background + 1], greaterThan(200),
            reason: 'a tinta tem fundo transparente');
      } finally {
        image.dispose();
      }
    } finally {
      await exported.dispose();
    }
  });

  test('exporta cor, espaçamento e divisórias da folha personalizada',
      () async {
    final notebook = (await storage.loadLibrary()).notebooks.single;
    final page = notebook.pages.single;
    await storage.savePage(
        notebook.id,
        InkDocument(
            id: page.id,
            title: page.title,
            strokes: const [],
            updatedAt: DateTime.now().toUtc(),
            pageWidth: 400,
            pageHeight: 600,
            paperStyle: PaperStyle.grid,
            paperColorValue: 0xFFE0F0FF,
            paper: const PaperAppearance(
                spacing: 80,
                lineWidth: 4,
                lineColor: 0xFFFF0000,
                template: PaperTemplate.twoColumns)));
    final bytes = await NotebookPdfExportService(storage)
        .buildNotebookById(notebook.id, pageIds: {page.id});
    final exported = await rx.PdfDocument.openData(bytes);
    try {
      final image = (await exported.pages.single
          .render(width: 400, height: 600, fullWidth: 400, fullHeight: 600))!;
      try {
        int component(int x, int y, int channel) =>
            image.pixels[(y * 400 + x) * 4 + channel];
        expect(component(30, 30, 2), closeTo(224, 3));
        expect(component(30, 30, 1), closeTo(240, 3));
        expect(component(80, 30, 2), greaterThan(240));
        expect(component(80, 30, 1), lessThan(30));
        expect(component(30, 80, 1), lessThan(30));
        expect(component(200, 30, 1), lessThan(component(190, 30, 1)));
      } finally {
        image.dispose();
      }
    } finally {
      await exported.dispose();
    }
  });

  test('gera um PDF com todas as páginas, traços e texto acentuado', () async {
    InkLibrary library = await storage.loadLibrary();
    InkNotebook notebook = library.notebooks.single;
    final InkPageSummary firstPage = notebook.pages.single;
    await storage.savePage(
      notebook.id,
      InkDocument(
        id: firstPage.id,
        title: firstPage.title,
        strokes: <InkStroke>[
          InkStroke(
            id: 'stroke-export',
            colorValue: 0xFF1A73E8,
            width: 5,
            points: const <InkPoint>[
              InkPoint(
                dx: 100,
                dy: 120,
                pressure: 0.4,
                tilt: 0,
                timeMicros: 1,
              ),
              InkPoint(
                dx: 420,
                dy: 360,
                pressure: 0.8,
                tilt: 0,
                timeMicros: 2,
              ),
            ],
          ),
        ],
        paperStyle: PaperStyle.grid,
        textBlocks: const <InkTextBlock>[
          InkTextBlock(
            id: 'text-export',
            text: 'Ação, revisão e café',
            dx: 140,
            dy: 420,
            width: 600,
          ),
        ],
        updatedAt: DateTime.utc(2026, 8, 30),
      ),
    );
    await storage.createPage(notebook.id);
    library = await storage.loadLibrary();
    notebook = library.notebooks.single;
    final List<PdfExportProgress> progress = <PdfExportProgress>[];

    final bytes = await NotebookPdfExportService(storage).buildNotebook(
      notebook,
      onProgress: progress.add,
    );

    expect(latin1.decode(bytes.take(5).toList()), '%PDF-');
    expect(bytes.length, greaterThan(1500));
    expect(progress, hasLength(2));
    expect(progress.last.currentPage, 2);
    expect(progress.last.totalPages, 2);
    final String source = latin1.decode(bytes, allowInvalid: true);
    expect(RegExp(r'/Type\s*/Page\b').allMatches(source), hasLength(2));
  });

  test('exporta por id somente o caderno selecionado', () async {
    final InkLibrary initialLibrary = await storage.loadLibrary();
    final InkNotebook firstNotebook = initialLibrary.notebooks.single;
    await storage.createPage(firstNotebook.id);
    await storage.createPage(firstNotebook.id);
    final InkNotebook selectedNotebook = await storage.createNotebook(
      title: 'Somente este caderno',
      colorValue: 0xFF2563EB,
    );
    final List<PdfExportProgress> progress = <PdfExportProgress>[];

    final bytes = await NotebookPdfExportService(storage).buildNotebookById(
      selectedNotebook.id,
      pageIds: <String>{selectedNotebook.pages.single.id},
      onProgress: progress.add,
    );

    expect(progress, hasLength(1));
    expect(progress.single.totalPages, 1);
    final String source = latin1.decode(bytes, allowInvalid: true);
    expect(RegExp(r'/Type\s*/Page\b').allMatches(source), hasLength(1));
  });

  test('inclui imagens posicionadas na página exportada', () async {
    final InkLibrary library = await storage.loadLibrary();
    final InkNotebook notebook = library.notebooks.single;
    final InkPageSummary page = notebook.pages.single;
    final File source = File('${temporaryDirectory.path}/pixel.png');
    await source.writeAsBytes(im.encodePng(im.Image(width: 2, height: 2)));
    final ImportedImageAsset asset = await storage.importImageAsset(
      source: source,
      sourceName: 'pixel.png',
    );
    await storage.savePage(
      notebook.id,
      InkDocument(
        id: page.id,
        title: page.title,
        strokes: const <InkStroke>[],
        imageBlocks: <InkImageBlock>[
          InkImageBlock(
            id: 'image-export-123',
            assetId: asset.id,
            sourceName: asset.sourceName,
            dx: 200,
            dy: 300,
            width: 500,
            height: 280,
            rotation: 0.2,
          ),
        ],
        updatedAt: DateTime.utc(2026, 9, 26),
      ),
    );

    final bytes = await NotebookPdfExportService(storage).buildNotebookById(
      notebook.id,
      pageIds: <String>{page.id},
    );

    expect(latin1.decode(bytes.take(5).toList()), '%PDF-');
    expect(
      latin1.decode(bytes, allowInvalid: true),
      contains('/Subtype/Image'),
    );
  });

  test('exporta somente as páginas escolhidas na ordem do caderno', () async {
    InkLibrary library = await storage.loadLibrary();
    InkNotebook notebook = library.notebooks.single;
    await storage.createPage(notebook.id);
    await storage.createPage(notebook.id);
    library = await storage.loadLibrary();
    notebook = library.notebooks.single;
    final InkPageSummary first = notebook.pages.first;
    final InkPageSummary last = notebook.pages.last;
    final List<PdfExportProgress> progress = <PdfExportProgress>[];

    final bytes = await NotebookPdfExportService(storage).buildNotebookById(
      notebook.id,
      pageIds: <String>{last.id, first.id},
      onProgress: progress.add,
    );

    expect(progress, hasLength(2));
    expect(progress.first.pageTitle, first.title);
    expect(progress.last.pageTitle, last.title);
    expect(progress.last.totalPages, 2);
    final String source = latin1.decode(bytes, allowInvalid: true);
    expect(RegExp(r'/Type\s*/Page\b').allMatches(source), hasLength(2));
  });

  test('exige pelo menos uma página para exportar por id', () async {
    final InkNotebook notebook = (await storage.loadLibrary()).notebooks.single;

    await expectLater(
      NotebookPdfExportService(storage).buildNotebookById(
        notebook.id,
        pageIds: <String>{},
      ),
      throwsA(
        isA<PdfExportFailure>().having(
          (PdfExportFailure error) => error.message,
          'message',
          contains('Selecione pelo menos uma página'),
        ),
      ),
    );
  });

  test('avisa quando o PDF original ainda não está neste aparelho', () async {
    final InkLibrary library = await storage.loadLibrary();
    final InkNotebook notebook = library.notebooks.single;
    final InkPageSummary page = notebook.pages.single;
    await storage.savePage(
      notebook.id,
      InkDocument(
        id: page.id,
        title: page.title,
        strokes: const <InkStroke>[],
        pdfBackground: const PdfPageBackground(
          assetId: 'pdf-ausente-123',
          pageNumber: 1,
          pageWidth: 595,
          pageHeight: 842,
          sourceName: 'apostila.pdf',
        ),
        updatedAt: DateTime.utc(2026, 8, 30),
      ),
    );

    await expectLater(
      NotebookPdfExportService(storage).buildNotebook(notebook),
      throwsA(
        isA<PdfExportFailure>().having(
          (PdfExportFailure error) => error.message,
          'message',
          contains('ainda não foi baixado'),
        ),
      ),
    );
  });

  test('renderiza o PDF original como fundo da página exportada', () async {
    InkLibrary library = await storage.loadLibrary();
    InkNotebook notebook = library.notebooks.single;
    final pw.Document sourceDocument = pw.Document();
    sourceDocument.addPage(
      pw.Page(
        pageFormat: const PdfPageFormat(300, 420),
        build: (pw.Context context) => pw.Column(
          children: <pw.Widget>[
            pw.Expanded(
              child: pw.Container(color: PdfColors.red),
            ),
            pw.Expanded(
              child: pw.Container(color: PdfColors.blue),
            ),
          ],
        ),
      ),
    );
    final File sourceFile = File('${temporaryDirectory.path}/original.pdf');
    await sourceFile.writeAsBytes(await sourceDocument.save(), flush: true);
    final ImportedPdfAsset asset = await storage.importPdfAsset(
      source: sourceFile,
      sourceName: 'original.pdf',
    );
    await storage.createPdfPages(
      notebook.id,
      backgrounds: <PdfPageBackground>[
        PdfPageBackground(
          assetId: asset.id,
          pageNumber: 1,
          pageWidth: 300,
          pageHeight: 420,
          sourceName: asset.sourceName,
        ),
      ],
    );
    library = await storage.loadLibrary();
    notebook = library.notebooks.single;

    final bytes = await NotebookPdfExportService(storage).buildNotebook(
      notebook,
    );

    expect(latin1.decode(bytes.take(5).toList()), '%PDF-');
    expect(bytes.length, greaterThan(3000));
    final String source = latin1.decode(bytes, allowInvalid: true);
    expect(RegExp(r'/Type\s*/Page\b').allMatches(source), hasLength(2));

    final rx.PdfDocument exported = await rx.PdfDocument.openData(bytes);
    try {
      expect(exported.pages, hasLength(2));
      final rx.PdfImage? image = await exported.pages[1].render(
        width: 300,
        height: 420,
        fullWidth: 300,
        fullHeight: 420,
      );
      expect(image, isNotNull);
      try {
        final int top = ((60 * 300) + 150) * 4;
        final int bottom = ((360 * 300) + 150) * 4;
        expect(image!.pixels[top + 2], greaterThan(180));
        expect(image.pixels[top], lessThan(80));
        expect(image.pixels[bottom], greaterThan(180));
        expect(image.pixels[bottom + 2], lessThan(80));
      } finally {
        image?.dispose();
      }
    } finally {
      await exported.dispose();
    }
  });
}
