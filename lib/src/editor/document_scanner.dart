import 'dart:io';
import 'dart:math' as math;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as im;
import 'package:image_picker/image_picker.dart';

class DocumentScan {
  const DocumentScan(this.bytes, this.width, this.height, this.asPdf);
  final Uint8List bytes;
  final int width, height;
  final bool asPdf;
}

Map<String, Object> prepareScan(Uint8List bytes) {
  if (bytes.length > 40 * 1024 * 1024) {
    throw const FormatException('Foto acima de 40 MB.');
  }
  im.Image? decoded;
  try {
    final decoder = im.findDecoderForData(bytes);
    final info = decoder?.startDecode(bytes);
    if (info == null ||
        info.width <= 0 ||
        info.height <= 0 ||
        info.width * info.height > 40000000) {
      throw const FormatException('Foto inválida ou acima de 40 megapixels.');
    }
    // Scan only the first frame; never expand every frame of an animated file.
    decoded = decoder!.decodeFrame(0);
  } on FormatException {
    rethrow;
  } catch (_) {
    throw const FormatException('Foto inválida ou incompleta.');
  }
  if (decoded == null) {
    throw const FormatException('Formato de foto não suportado.');
  }
  var photo = im.bakeOrientation(decoded);
  if (math.max(photo.width, photo.height) > 2000) {
    photo = im.copyResize(photo,
        width: photo.width >= photo.height ? 2000 : null,
        height: photo.height > photo.width ? 2000 : null);
  }
  return {
    'bytes': im.encodeJpg(photo, quality: 94),
    'width': photo.width,
    'height': photo.height
  };
}

bool validScanCorners(List<Offset> corners) {
  if (corners.length != 4 ||
      corners.any(
          (p) => !p.isFinite || p.dx < 0 || p.dy < 0 || p.dx > 1 || p.dy > 1)) {
    return false;
  }
  double area = 0;
  for (var i = 0; i < 4; i++) {
    final a = corners[i], b = corners[(i + 1) % 4], c = corners[(i + 2) % 4];
    final cross = (b.dx - a.dx) * (c.dy - b.dy) - (b.dy - a.dy) * (c.dx - b.dx);
    if (cross <= .0001) return false;
    area += a.dx * b.dy - b.dx * a.dy;
  }
  return area / 2 >= .02;
}

/// Unit rectangle -> photographed quadrilateral, using a projective homography.
List<double> scanHomography(List<Offset> corners) {
  if (!validScanCorners(corners)) {
    throw const FormatException(
        'Ajuste os quatro cantos sem cruzar as bordas.');
  }
  const unit = [Offset.zero, Offset(1, 0), Offset(1, 1), Offset(0, 1)];
  final rows = <List<double>>[];
  for (var i = 0; i < 4; i++) {
    final u = unit[i].dx, v = unit[i].dy, x = corners[i].dx, y = corners[i].dy;
    rows.add([u, v, 1, 0, 0, 0, -x * u, -x * v, x]);
    rows.add([0, 0, 0, u, v, 1, -y * u, -y * v, y]);
  }
  for (var col = 0; col < 8; col++) {
    var pivot = col;
    for (var r = col + 1; r < 8; r++) {
      if (rows[r][col].abs() > rows[pivot][col].abs()) pivot = r;
    }
    if (rows[pivot][col].abs() < 1e-10) {
      throw const FormatException('Área muito estreita.');
    }
    final swap = rows[col];
    rows[col] = rows[pivot];
    rows[pivot] = swap;
    final factor = rows[col][col];
    for (var c = col; c <= 8; c++) {
      rows[col][c] /= factor;
    }
    for (var r = 0; r < 8; r++) {
      if (r == col) continue;
      final scale = rows[r][col];
      for (var c = col; c <= 8; c++) {
        rows[r][c] -= rows[col][c] * scale;
      }
    }
  }
  return [for (final row in rows) row[8]];
}

Offset projectScanPoint(List<double> h, Offset unit) {
  final denominator = h[6] * unit.dx + h[7] * unit.dy + 1;
  return Offset((h[0] * unit.dx + h[1] * unit.dy + h[2]) / denominator,
      (h[3] * unit.dx + h[4] * unit.dy + h[5]) / denominator);
}

Map<String, Object> rectifyScan(Map<String, Object> input) {
  final source = im.decodeImage(input['bytes'] as Uint8List)!;
  final corners = (input['corners'] as List)
      .map((p) => Offset((p as List)[0] as double, p[1] as double))
      .toList();
  final h = scanHomography(corners);
  double distance(int a, int b) => Offset(
          (corners[a].dx - corners[b].dx) * source.width,
          (corners[a].dy - corners[b].dy) * source.height)
      .distance;
  final width =
      math.max(distance(0, 1), distance(3, 2)).round().clamp(32, 2000);
  final height =
      math.max(distance(0, 3), distance(1, 2)).round().clamp(32, 2000);
  var output = im.Image(width: width, height: height);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final p = projectScanPoint(h, Offset(x / (width - 1), y / (height - 1)));
      output.setPixel(
          x,
          y,
          source.getPixelInterpolate(
              (p.dx * (source.width - 1)).clamp(0, source.width - 1).toDouble(),
              (p.dy * (source.height - 1))
                  .clamp(0, source.height - 1)
                  .toDouble(),
              interpolation: im.Interpolation.linear));
    }
  }
  final turns = input['turns'] as int? ?? 0;
  if (turns != 0) output = im.copyRotate(output, angle: turns * 90);
  if (input['gray'] == true) output = im.grayscale(output);
  return {
    'bytes': im.encodeJpg(output, quality: 94),
    'width': output.width,
    'height': output.height
  };
}

class DocumentScannerDialog extends StatefulWidget {
  const DocumentScannerDialog({super.key});
  @override
  State<DocumentScannerDialog> createState() => _DocumentScannerDialogState();
}

class _DocumentScannerDialogState extends State<DocumentScannerDialog> {
  Map<String, Object>? photo, corrected;
  List<Offset> corners = const [
    Offset.zero,
    Offset(1, 0),
    Offset(1, 1),
    Offset(0, 1)
  ];
  int turns = 0;
  bool gray = false, busy = false;
  String? error;
  Future<void> pick(bool camera) async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      String? path;
      if (camera) {
        path = (await ImagePicker().pickImage(
                source: ImageSource.camera,
                imageQuality: 95,
                requestFullMetadata: false))
            ?.path;
      } else {
        path = (await FilePicker.pickFiles(type: FileType.image))
            ?.files
            .single
            .path;
      }
      if (path == null) return;
      final file = File(path);
      if (await file.length() > 40 * 1024 * 1024) {
        throw const FormatException('Foto acima de 40 MB.');
      }
      final next = await compute(prepareScan, await file.readAsBytes());
      if (mounted) {
        setState(() {
          photo = next;
          corrected = null;
          turns = 0;
          corners = const [
            Offset.zero,
            Offset(1, 0),
            Offset(1, 1),
            Offset(0, 1)
          ];
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => error = e is FormatException
            ? e.message
            : 'Não foi possível abrir a foto. Confira a permissão da câmera.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> correct() async {
    if (photo == null) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = await compute(rectifyScan, {
        'bytes': photo!['bytes']!,
        'corners': corners.map((p) => [p.dx, p.dy]).toList(),
        'gray': gray,
        'turns': turns
      });
      if (mounted) setState(() => corrected = result);
    } catch (e) {
      if (mounted) {
        setState(() => error = e is FormatException
            ? e.message
            : 'Não foi possível corrigir a foto.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void finish(bool pdf) {
    final data = corrected!;
    Navigator.pop(
        context,
        DocumentScan(data['bytes'] as Uint8List, data['width'] as int,
            data['height'] as int, pdf));
  }

  @override
  Widget build(BuildContext context) {
    final shown = corrected ?? photo;
    return PopScope(
        canPop: !busy,
        child: AlertDialog(
          title: const Text('Scanner de documentos'),
          content: SizedBox(
              width: 660,
              height: math.min(600, MediaQuery.sizeOf(context).height * .65),
              child: Column(children: [
                if (busy) const LinearProgressIndicator(),
                if (error != null)
                  Text(error!, style: const TextStyle(color: Colors.red)),
                Wrap(children: [
                  if (Platform.isAndroid)
                    TextButton.icon(
                        onPressed: busy ? null : () => pick(true),
                        icon: const Icon(Icons.camera_alt_outlined),
                        label: const Text('Fotografar')),
                  TextButton.icon(
                      onPressed: busy ? null : () => pick(false),
                      icon: const Icon(Icons.image_outlined),
                      label: const Text('Abrir foto')),
                ]),
                Text(corrected == null
                    ? 'Arraste os quatro cantos até as bordas da folha. A imagem original não será alterada.'
                    : 'Confira o resultado antes de inserir. O PDF será uma imagem, não texto pesquisável.'),
                Expanded(
                    child: shown == null
                        ? const Center(
                            child:
                                Icon(Icons.document_scanner_outlined, size: 80))
                        : LayoutBuilder(builder: (_, c) {
                            final size = applyBoxFit(
                                    BoxFit.contain,
                                    Size((shown['width'] as int).toDouble(),
                                        (shown['height'] as int).toDouble()),
                                    Size(math.max(1, c.maxWidth - 32),
                                        math.max(1, c.maxHeight - 32)))
                                .destination;
                            return Center(
                                child: SizedBox.fromSize(
                                    size: size,
                                    child: Stack(
                                        clipBehavior: Clip.none,
                                        children: [
                                          Positioned.fill(
                                              child: Image.memory(
                                                  shown['bytes'] as Uint8List,
                                                  fit: BoxFit.fill)),
                                          if (corrected == null) ...[
                                            Positioned.fill(
                                                child: IgnorePointer(
                                                    child: CustomPaint(
                                                        painter: _ScanEdges(
                                                            corners)))),
                                            for (var i = 0; i < 4; i++)
                                              Positioned(
                                                  left:
                                                      corners[i].dx * size.width -
                                                          20,
                                                  top: corners[i].dy * size.height -
                                                      20,
                                                  width: 40,
                                                  height: 40,
                                                  child: Semantics(
                                                      label: 'Canto ${i + 1}',
                                                      child: GestureDetector(
                                                          onPanUpdate: busy
                                                              ? null
                                                              : (d) =>
                                                                  setState(() {
                                                                    corners = [
                                                                      ...corners
                                                                    ];
                                                                    corners[i] = Offset(
                                                                        (corners[i].dx + d.delta.dx / size.width).clamp(
                                                                            0,
                                                                            1),
                                                                        (corners[i].dy + d.delta.dy / size.height).clamp(
                                                                            0,
                                                                            1));
                                                                  }),
                                                          child: DecoratedBox(
                                                              decoration: BoxDecoration(
                                                                  color: Colors
                                                                      .teal
                                                                      .withAlpha(
                                                                          180),
                                                                  shape: BoxShape
                                                                      .circle,
                                                                  border: Border.all(
                                                                      color: Colors
                                                                          .white,
                                                                      width:
                                                                          2)),
                                                              child: Center(
                                                                  child: Text('${i + 1}', style: const TextStyle(color: Colors.white))))))),
                                          ],
                                        ])));
                          })),
                if (photo != null && corrected == null)
                  Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        TextButton.icon(
                            onPressed: busy
                                ? null
                                : () => setState(() => turns = (turns + 1) % 4),
                            icon: const Icon(Icons.rotate_right),
                            label: Text('Girar: ${turns * 90}°')),
                        FilterChip(
                            label: const Text('Cinza'),
                            selected: gray,
                            onSelected:
                                busy ? null : (v) => setState(() => gray = v)),
                        TextButton(
                            onPressed: busy ? null : correct,
                            child: const Text('Corrigir e visualizar')),
                      ]),
                if (corrected != null)
                  TextButton(
                      onPressed:
                          busy ? null : () => setState(() => corrected = null),
                      child: const Text('Voltar às bordas')),
              ])),
          actions: [
            TextButton(
                onPressed: busy ? null : () => Navigator.pop(context),
                child: const Text('Cancelar')),
            if (corrected != null) ...[
              OutlinedButton(
                  onPressed: busy ? null : () => finish(false),
                  child: const Text('Inserir imagem')),
              FilledButton(
                  onPressed: busy ? null : () => finish(true),
                  child: const Text('Criar página PDF')),
            ]
          ],
        ));
  }
}

class _ScanEdges extends CustomPainter {
  const _ScanEdges(this.corners);
  final List<Offset> corners;
  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..addPolygon(
          corners
              .map((p) => Offset(p.dx * size.width, p.dy * size.height))
              .toList(),
          true);
    canvas.drawPath(
        path,
        Paint()
          ..color = Colors.teal
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3);
  }

  @override
  bool shouldRepaint(covariant _ScanEdges old) => true;
}
