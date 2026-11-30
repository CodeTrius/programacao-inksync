import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inksync/src/model/ink_document.dart';

void main() {
  test('documento preserva os traços ao converter para JSON', () {
    final InkDocument document = InkDocument(
      id: 'page-1',
      title: 'Teste',
      updatedAt: DateTime.utc(2026, 8, 26),
      paperStyle: PaperStyle.grid,
      paperColorValue: 0xFFFFF8E7,
      plainText: 'Texto digitado no Windows',
      strokes: <InkStroke>[
        InkStroke(
          id: 'stroke-1',
          colorValue: 0xFF202124,
          width: 3.2,
          style: InkStrokeStyle.pencil,
          points: const <InkPoint>[
            InkPoint(
              dx: 10,
              dy: 20,
              pressure: 0.4,
              tilt: 0.1,
              timeMicros: 100,
            ),
            InkPoint(
              dx: 11,
              dy: 22,
              pressure: 0.7,
              tilt: 0.2,
              timeMicros: 120,
            ),
          ],
        ),
      ],
    );

    final InkDocument decoded = InkDocument.decode(document.encode());

    expect(decoded.id, 'page-1');
    expect(decoded.strokes, hasLength(1));
    expect(decoded.strokes.single.points, hasLength(2));
    expect(decoded.strokes.single.points.last.pressure, 0.7);
    expect(decoded.strokes.single.style, InkStrokeStyle.pencil);
    expect(decoded.paperStyle, PaperStyle.grid);
    expect(decoded.paperColorValue, 0xFFFFF8E7);
    expect(decoded.plainText, 'Texto digitado no Windows');
  });

  test('página antiga continua pautada e branca', () {
    final InkDocument decoded = InkDocument.decode(
      '{"schemaVersion":1,"id":"old","title":"Antiga",'
      '"updatedAt":"2026-08-26T00:00:00.000Z","strokes":[]}',
    );

    expect(decoded.paperStyle, PaperStyle.ruled);
    expect(decoded.paperColorValue, defaultPaperColorValue);
    expect(decoded.plainText, isEmpty);
    expect(
        decoded.canvasSize(), const Size(defaultPageWidth, defaultPageHeight));
  });

  test('traço antigo sem estilo continua como esferográfica', () {
    final InkStroke stroke = InkStroke.fromJson(<String, Object?>{
      'id': 'old-stroke',
      'color': 0xFF202124,
      'width': 3.2,
      'points': <Object?>[
        <String, Object?>{'x': 1, 'y': 2, 'p': 0.5},
        <String, Object?>{'x': 3, 'y': 4, 'p': 0.5},
      ],
    });

    expect(stroke.style, InkStrokeStyle.ballpoint);
  });

  test('página preserva largura e altura personalizadas', () {
    final InkDocument document = InkDocument(
      id: 'page-wide',
      title: 'Folha larga',
      updatedAt: DateTime.utc(2026, 8, 31),
      pageWidth: 3200,
      pageHeight: 1250,
      strokes: const <InkStroke>[],
    );

    final InkDocument decoded = InkDocument.decode(document.encode());

    expect(decoded.pageWidth, 3200);
    expect(decoded.pageHeight, 1250);
    expect(decoded.canvasSize(), const Size(3200, 1250));
  });

  test('caixas de texto preservam posição e largura', () {
    final InkDocument document = InkDocument(
      id: 'page-text',
      title: 'Texto livre',
      updatedAt: DateTime.utc(2026, 8, 30),
      strokes: const <InkStroke>[],
      textBlocks: const <InkTextBlock>[
        InkTextBlock(
          id: 'text-1',
          text: 'Primeiro ponto',
          dx: 320,
          dy: 480,
          width: 410,
          fontSize: 42,
          colorValue: 0xFF1A73E8,
          fontFamily: 'Times New Roman',
          bold: true,
          italic: true,
          alignment: InkTextAlignment.center,
          backgroundColorValue: 0xFFFFF59D,
          hasBorder: true,
        ),
        InkTextBlock(
          id: 'text-2',
          text: 'Outro ponto',
          dx: 760,
          dy: 920,
          width: 300,
        ),
      ],
    );

    final InkDocument decoded = InkDocument.decode(document.encode());

    expect(decoded.textBlocks, hasLength(2));
    expect(decoded.textBlocks.first.dx, 320);
    expect(decoded.textBlocks.first.dy, 480);
    expect(decoded.textBlocks.first.width, 410);
    expect(decoded.textBlocks.first.fontSize, 42);
    expect(decoded.textBlocks.first.colorValue, 0xFF1A73E8);
    expect(decoded.textBlocks.first.fontFamily, 'Times New Roman');
    expect(decoded.textBlocks.first.bold, isTrue);
    expect(decoded.textBlocks.first.italic, isTrue);
    expect(decoded.textBlocks.first.alignment, InkTextAlignment.center);
    expect(decoded.textBlocks.first.backgroundColorValue, 0xFFFFF59D);
    expect(decoded.textBlocks.first.hasBorder, isTrue);
    expect(decoded.textBlocks.last.text, 'Outro ponto');
  });

  test('página de PDF preserva a referência ao arquivo e à folha', () {
    final InkDocument document = InkDocument(
      id: 'page-pdf',
      title: 'Apostila · 2',
      updatedAt: DateTime.utc(2026, 8, 30),
      paperStyle: PaperStyle.blank,
      pdfBackground: const PdfPageBackground(
        assetId: 'pdf-asset-123456',
        pageNumber: 2,
        pageWidth: 595,
        pageHeight: 842,
        sourceName: 'Apostila.pdf',
      ),
      strokes: const <InkStroke>[],
    );

    final InkDocument decoded = InkDocument.decode(document.encode());

    expect(decoded.pdfBackground?.assetId, 'pdf-asset-123456');
    expect(decoded.pdfBackground?.pageNumber, 2);
    expect(decoded.pdfBackground?.sourceName, 'Apostila.pdf');
    expect(decoded.pdfBackground?.canvasSize().height, greaterThan(1900));
  });

  test('imagem preserva arquivo, posição, tamanho e rotação', () {
    final InkDocument document = InkDocument(
      id: 'page-image',
      title: 'Imagem',
      updatedAt: DateTime.utc(2026, 9, 26),
      strokes: const <InkStroke>[],
      imageBlocks: const <InkImageBlock>[
        InkImageBlock(
          id: 'image-1',
          assetId: 'image-asset-123456',
          sourceName: 'foto.png',
          dx: 120,
          dy: 240,
          width: 640,
          height: 360,
          rotation: 0.25,
        ),
      ],
    );

    final InkDocument decoded = InkDocument.decode(document.encode());

    expect(decoded.imageBlocks, hasLength(1));
    expect(decoded.imageBlocks.single.assetId, 'image-asset-123456');
    expect(decoded.imageBlocks.single.sourceName, 'foto.png');
    expect(decoded.imageBlocks.single.bounds,
        const Rect.fromLTWH(120, 240, 640, 360));
    expect(decoded.imageBlocks.single.rotation, 0.25);
  });
}
