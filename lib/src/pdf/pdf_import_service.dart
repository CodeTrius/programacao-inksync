import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:pdfrx/pdfrx.dart';

import '../model/ink_document.dart';
import '../model/notebook_library.dart';
import '../storage/notebook_storage.dart';

class PdfImportResult {
  const PdfImportResult({
    required this.assetId,
    required this.sourceName,
    required this.pages,
  });

  final String assetId;
  final String sourceName;
  final List<InkPageSummary> pages;
}

class PdfPageSelectionRequest {
  PdfPageSelectionRequest({
    required this.sourceName,
    required List<PdfPageBackground> pages,
  }) : pages = List<PdfPageBackground>.unmodifiable(pages);

  final String sourceName;
  final List<PdfPageBackground> pages;

  int get pageCount => pages.length;
}

typedef PdfPageSelector = Future<List<int>?> Function(
  PdfPageSelectionRequest request,
);

class PdfImportFailure implements Exception {
  const PdfImportFailure(this.message);

  final String message;

  @override
  String toString() => message;
}

class PdfImportService {
  const PdfImportService(this.storage);

  final NotebookStorage storage;

  Future<PdfImportResult?> pickAndImport(
    String notebookId, {
    PdfPageSelector? selectPages,
  }) async {
    final FilePickerResult? selection = await FilePicker.pickFiles(
      dialogTitle: 'Escolha um PDF',
      type: FileType.custom,
      allowedExtensions: const <String>['pdf'],
      allowMultiple: false,
      withData: false,
      lockParentWindow: true,
    );
    if (selection == null) return null;
    final PlatformFile selected = selection.files.single;
    final String? path = selected.path;
    if (path == null || path.isEmpty) {
      throw const PdfImportFailure(
        'Não foi possível acessar o arquivo selecionado.',
      );
    }
    return importFile(
      notebookId,
      source: File(path),
      sourceName: selected.name,
      selectPages: selectPages,
    );
  }

  Future<PdfImportResult?> importFile(
    String notebookId, {
    required File source,
    required String sourceName,
    PdfPageSelector? selectPages,
  }) async {
    final int length;
    try {
      length = await source.length();
    } on FileSystemException {
      throw const PdfImportFailure('Não foi possível ler o PDF selecionado.');
    }
    if (length == 0) {
      throw const PdfImportFailure('O arquivo PDF está vazio.');
    }
    if (!await _hasPdfSignature(source)) {
      throw const PdfImportFailure(
          'O arquivo selecionado não é um PDF válido.');
    }

    ImportedPdfAsset? imported;
    PdfDocument? document;
    bool committed = false;
    try {
      imported = await storage.importPdfAsset(
        source: source,
        sourceName: sourceName,
      );
      document = await PdfDocument.openFile(imported.file.path);
      if (document.pages.isEmpty) {
        throw const PdfImportFailure('O PDF não contém páginas.');
      }
      final List<PdfPageBackground> allBackgrounds = document.pages
          .map(
            (PdfPage page) => PdfPageBackground(
              assetId: imported!.id,
              pageNumber: page.pageNumber,
              pageWidth: page.width,
              pageHeight: page.height,
              sourceName: imported.sourceName,
            ),
          )
          .toList();
      if (allBackgrounds.any(
        (PdfPageBackground page) => page.pageWidth <= 0 || page.pageHeight <= 0,
      )) {
        throw const PdfImportFailure(
          'O PDF contém uma página com tamanho inválido.',
        );
      }
      final Set<int> selectedPageNumbers;
      if (selectPages == null) {
        selectedPageNumbers = allBackgrounds
            .map((PdfPageBackground page) => page.pageNumber)
            .toSet();
      } else {
        final List<int>? selection = await selectPages(
          PdfPageSelectionRequest(
            sourceName: imported.sourceName,
            pages: allBackgrounds,
          ),
        );
        if (selection == null) return null;
        selectedPageNumbers = selection
            .where(
              (int pageNumber) =>
                  pageNumber >= 1 && pageNumber <= allBackgrounds.length,
            )
            .toSet();
        if (selectedPageNumbers.isEmpty) {
          throw const PdfImportFailure(
            'Selecione pelo menos uma página do PDF.',
          );
        }
      }
      final List<PdfPageBackground> backgrounds = allBackgrounds
          .where(
            (PdfPageBackground page) =>
                selectedPageNumbers.contains(page.pageNumber),
          )
          .toList();
      final List<InkPageSummary> pages = await storage.createPdfPages(
        notebookId,
        backgrounds: backgrounds,
      );
      committed = true;
      return PdfImportResult(
        assetId: imported.id,
        sourceName: imported.sourceName,
        pages: pages,
      );
    } on PdfImportFailure {
      rethrow;
    } on FileSystemException {
      throw const PdfImportFailure(
        'Não foi possível copiar o PDF para o InkSync.',
      );
    } catch (_) {
      throw const PdfImportFailure(
        'Não foi possível abrir o PDF. Arquivos protegidos por senha ainda não são suportados.',
      );
    } finally {
      await document?.dispose();
      if (!committed && imported != null) {
        await storage.discardPdfAsset(imported.id);
      }
    }
  }

  Future<bool> _hasPdfSignature(File file) async {
    RandomAccessFile? reader;
    try {
      reader = await file.open();
      final List<int> signature = await reader.read(5);
      return signature.length == 5 &&
          signature[0] == 0x25 &&
          signature[1] == 0x50 &&
          signature[2] == 0x44 &&
          signature[3] == 0x46 &&
          signature[4] == 0x2D;
    } on FileSystemException {
      return false;
    } finally {
      await reader?.close();
    }
  }
}
