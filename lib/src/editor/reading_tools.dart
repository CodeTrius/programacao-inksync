import 'dart:async';
import 'package:flutter/material.dart';
import '../storage/notebook_storage.dart';
import '../pdf/pdf_page_background_view.dart';
import 'ink_controller.dart';
import 'ink_canvas.dart';
import 'ink_image_layer.dart';

/// Device preferences only: never modify the document or export colors.
class ReadingOptions extends ChangeNotifier {
  ReadingOptions._(this.storage) {
    unawaited(_load());
  }
  static final _instances = Expando<ReadingOptions>();
  static ReadingOptions of(NotebookStorage storage) =>
      _instances[storage] ??= ReadingOptions._(storage);
  final NotebookStorage storage;
  bool night = false, minimap = false;
  int _revision = 0;
  Future<void> _load() async {
    final revision = _revision;
    try {
      final data = await storage.loadDeviceState('reading-options');
      if (revision != _revision) return;
      night = data['night'] == true;
      minimap = data['minimap'] == true;
      notifyListeners();
    } catch (_) {/* Defaults are safe when preferences cannot be read. */}
  }

  Future<void> update({bool? night, bool? minimap}) async {
    _revision++;
    this.night = night ?? this.night;
    this.minimap = minimap ?? this.minimap;
    notifyListeners();
    await storage.saveDeviceState('reading-options', {
      'night': this.night,
      'minimap': this.minimap,
    });
  }
}

class ReadingOptionsButton extends StatelessWidget {
  const ReadingOptionsButton(
      {required this.storage, this.allowMinimap = true, super.key});
  final NotebookStorage storage;
  final bool allowMinimap;
  @override
  Widget build(BuildContext context) {
    final options = ReadingOptions.of(storage);
    return ListenableBuilder(
        listenable: options,
        builder: (_, child) => PopupMenuButton<String>(
              tooltip: 'Opções de leitura',
              icon: const Icon(Icons.chrome_reader_mode_outlined),
              onSelected: (key) async {
                try {
                  await options.update(
                      night: key == 'night' ? !options.night : null,
                      minimap: key == 'map' ? !options.minimap : null);
                } catch (_) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                        content: Text(
                            'A opção mudou nesta sessão, mas não pôde ser salva.')));
                  }
                }
              },
              itemBuilder: (_) => [
                CheckedPopupMenuItem(
                    value: 'night',
                    checked: options.night,
                    child: const Text('Modo noturno de leitura')),
                if (allowMinimap)
                  CheckedPopupMenuItem(
                      value: 'map',
                      checked: options.minimap,
                      child: const Text('Mostrar minimapa')),
              ],
            ));
  }
}

class NightReadingSurface extends StatelessWidget {
  const NightReadingSurface(
      {required this.storage, required this.child, super.key});
  final NotebookStorage storage;
  final Widget child;
  static const normal = <double>[
    1,
    0,
    0,
    0,
    0,
    0,
    1,
    0,
    0,
    0,
    0,
    0,
    1,
    0,
    0,
    0,
    0,
    0,
    1,
    0
  ];
  static const dark = <double>[
    -.85,
    0,
    0,
    0,
    242,
    0,
    -.85,
    0,
    0,
    242,
    0,
    0,
    -.85,
    0,
    242,
    0,
    0,
    0,
    1,
    0
  ];
  @override
  Widget build(BuildContext context) {
    final options = ReadingOptions.of(storage);
    return ListenableBuilder(
        listenable: options,
        child: child,
        builder: (_, content) => ColorFiltered(
            key: const ValueKey('reading-color-filter'),
            colorFilter: ColorFilter.matrix(options.night ? dark : normal),
            child: content));
  }
}

Rect minimapViewport(Rect visible, Size page) {
  if (!visible.isFinite || page.isEmpty) return Rect.zero;
  final intersection = visible.intersect(Offset.zero & page);
  return intersection.isEmpty ? Rect.zero : intersection;
}

class ReadingNavigationOverlay extends StatelessWidget {
  const ReadingNavigationOverlay(
      {required this.storage,
      required this.ink,
      required this.navigation,
      required this.visibleRect,
      required this.onNavigate,
      required this.child,
      super.key});
  final NotebookStorage storage;
  final InkController ink;
  final Listenable navigation;
  final Rect Function() visibleRect;
  final ValueChanged<Offset> onNavigate;
  final Widget child;
  @override
  Widget build(BuildContext context) => Stack(children: [
        Positioned.fill(child: child),
        ListenableBuilder(
            listenable: ReadingOptions.of(storage),
            builder: (_, child) => !ReadingOptions.of(storage).minimap
                ? const SizedBox.shrink()
                : Positioned(
                    right: 8,
                    top: 8,
                    child: Material(
                      elevation: 6,
                      borderRadius: BorderRadius.circular(8),
                      child: SizedBox(
                          width: 132,
                          height: 206,
                          child: Column(children: [
                            const Padding(
                                padding: EdgeInsets.all(4),
                                child: Text('Minimapa',
                                    style: TextStyle(fontSize: 12))),
                            Expanded(
                                child: ListenableBuilder(
                                    listenable:
                                        Listenable.merge([ink, navigation]),
                                    builder:
                                        (_, child) => LayoutBuilder(
                                                builder: (_, constraints) {
                                              final page = ink.canvasSize;
                                              final fitted = applyBoxFit(
                                                      BoxFit.contain,
                                                      page,
                                                      constraints.biggest)
                                                  .destination;
                                              final scale =
                                                  fitted.width / page.width;
                                              final view = minimapViewport(
                                                  visibleRect(), page);
                                              return Center(
                                                  child: SizedBox.fromSize(
                                                      size: fitted,
                                                      child: GestureDetector(
                                                        key: const ValueKey(
                                                            'page-minimap'),
                                                        behavior:
                                                            HitTestBehavior
                                                                .opaque,
                                                        onTapDown: (event) {
                                                          if (!ink.isDrawing) {
                                                            onNavigate(event
                                                                    .localPosition /
                                                                scale);
                                                          }
                                                        },
                                                        child: ClipRect(
                                                            child: Stack(
                                                                children: [
                                                              IgnorePointer(
                                                                  child: FittedBox(
                                                                      fit: BoxFit.fill,
                                                                      child: SizedBox.fromSize(
                                                                          size: page,
                                                                          child: Stack(children: [
                                                                            Positioned.fill(child: ink.pdfBackground == null ? const SizedBox() : PdfPageBackgroundView(storage: storage, background: ink.pdfBackground!)),
                                                                            Positioned.fill(child: CustomPaint(painter: InkCanvasPainter(strokes: const [], laserStrokes: const [], draftPoints: const [], draftColor: Colors.transparent, draftWidth: 0, paperStyle: ink.paperStyle, paperColor: ink.paperColor,
      paper: ink.paper, paintPaper: ink.pdfBackground == null))),
                                                                            Positioned.fill(child: InkImageLayer(storage: storage, controller: ink)),
                                                                            Positioned.fill(child: CustomPaint(painter: InkCanvasPainter(strokes: ink.strokes.where((s) => ink.layerVisible(s.layerId)).toList(), laserStrokes: const [], draftPoints: const [], draftColor: Colors.transparent, draftWidth: 0, paintPaper: false))),
                                                                            for (final text
                                                                                in ink.visibleTextBlocks)
                                                                              Positioned(left: text.dx, top: text.dy, child: SizedBox(width: text.width, child: Text(text.text, style: TextStyle(fontSize: text.fontSize, color: text.color)))),
                                                                          ])))),
                                                              if (!view.isEmpty)
                                                                Positioned.fromRect(
                                                                    rect: Rect.fromLTWH(
                                                                        view.left *
                                                                            scale,
                                                                        view.top *
                                                                            scale,
                                                                        view.width *
                                                                            scale,
                                                                        view.height *
                                                                            scale),
                                                                    child: IgnorePointer(
                                                                        child: Container(
                                                                            decoration:
                                                                                BoxDecoration(color: const Color(0x304488FF), border: Border.all(color: Colors.blue, width: 2))))),
                                                            ])),
                                                      )));
                                            }))),
                            const Padding(
                                padding: EdgeInsets.all(3),
                                child: Text('Página ativa · toque para ir',
                                    style: TextStyle(fontSize: 10))),
                          ])),
                    ))),
      ]);
}
