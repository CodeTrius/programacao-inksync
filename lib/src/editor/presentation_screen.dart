import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdfrx/pdfrx.dart';
import '../model/notebook_library.dart';

Future<Set<String>?> choosePresentationPages(
        BuildContext context, InkNotebook notebook, String currentPageId) =>
    showDialog<Set<String>>(
        context: context,
        builder: (_) => _PresentationPages(notebook, currentPageId));

class _PresentationPages extends StatefulWidget {
  const _PresentationPages(this.notebook, this.current);
  final InkNotebook notebook;
  final String current;
  @override
  State<_PresentationPages> createState() => _PresentationPagesState();
}

class _PresentationPagesState extends State<_PresentationPages> {
  late Set<String> selected = {
    if (widget.notebook.pages.any((p) => p.id == widget.current)) widget.current
  };
  @override
  Widget build(BuildContext context) => AlertDialog(
          title: const Text('Páginas para apresentar'),
          content: SizedBox(
              width: 500,
              height: 400,
              child: Column(children: [
                const Text(
                    'Até 50 páginas por apresentação. A ordem será a do caderno.'),
                Wrap(children: [
                  TextButton(
                      onPressed: () => setState(() => selected = widget
                          .notebook.pages
                          .take(50)
                          .map((p) => p.id)
                          .toSet()),
                      child: Text(widget.notebook.pages.length > 50
                          ? 'Selecionar primeiras 50'
                          : 'Selecionar todas')),
                  TextButton(
                      onPressed: () => setState(() => selected.clear()),
                      child: const Text('Desmarcar'))
                ]),
                Expanded(
                    child: ListView(children: [
                  for (final p in widget.notebook.pages)
                    CheckboxListTile(
                        value: selected.contains(p.id),
                        title: Text(p.title),
                        onChanged: (v) => setState(() {
                              if (v == true && selected.length < 50) {
                                selected.add(p.id);
                              } else if (v == false) {
                                selected.remove(p.id);
                              }
                            }))
                ])),
              ])),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancelar')),
            FilledButton(
                onPressed: selected.isEmpty
                    ? null
                    : () => Navigator.pop(context, selected),
                child: const Text('Apresentar'))
          ]);
}

class PresentationScreen extends StatefulWidget {
  const PresentationScreen(
      {required this.bytes, required this.title, super.key});
  final Uint8List bytes;
  final String title;
  @override
  State<PresentationScreen> createState() => _PresentationScreenState();
}

class _PresentationScreenState extends State<PresentationScreen> {
  static const fullscreen = MethodChannel('inksync/presentation');
  final pages = PageController();
  PdfDocument? document;
  int page = 0;
  bool laser = false, controls = true;
  String? error;
  List<Offset> points = [];
  Timer? clearLaser;
  Future<void> fullscreenTail = Future.value();
  @override
  void initState() {
    super.initState();
    load();
    setFullscreen(true);
  }

  void setFullscreen(bool enabled) {
    fullscreenTail = fullscreenTail.then((_) async {
      try {
        if (Platform.isWindows) {
          await fullscreen.invokeMethod<void>('setFullscreen', enabled);
        } else if (Platform.isAndroid) {
          await SystemChrome.setEnabledSystemUIMode(
              enabled ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge);
        }
      } catch (_) {/* Presentation remains usable in the normal app window. */}
    });
  }

  Future<void> load() async {
    try {
      final doc = await PdfDocument.openData(widget.bytes);
      if (!mounted) {
        await doc.dispose();
        return;
      }
      setState(() => document = doc);
    } catch (_) {
      if (mounted) {
        setState(() => error = 'Não foi possível preparar esta apresentação.');
      }
    }
  }

  @override
  void dispose() {
    clearLaser?.cancel();
    pages.dispose();
    final doc = document;
    if (doc != null) unawaited(doc.dispose());
    setFullscreen(false);
    super.dispose();
  }

  void move(int delta) {
    if (document == null || !pages.hasClients) return;
    final next = (page + delta).clamp(0, document!.pages.length - 1);
    pages.animateToPage(next,
        duration: const Duration(milliseconds: 180), curve: Curves.easeOut);
  }

  void point(Offset position, {bool start = false}) {
    clearLaser?.cancel();
    setState(() => points = [
          if (!start)
            ...points.skip(points.length > 499 ? points.length - 499 : 0),
          position
        ]);
    clearLaser = Timer(const Duration(milliseconds: 1600), () {
      if (mounted) setState(() => points = []);
    });
  }

  @override
  Widget build(BuildContext context) => Focus(
      autofocus: true,
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        if (event.logicalKey == LogicalKeyboardKey.escape) {
          Navigator.maybePop(context);
          return KeyEventResult.handled;
        }
        if ([
          LogicalKeyboardKey.arrowRight,
          LogicalKeyboardKey.pageDown,
          LogicalKeyboardKey.space
        ].contains(event.logicalKey)) {
          move(1);
          return KeyEventResult.handled;
        }
        if ([LogicalKeyboardKey.arrowLeft, LogicalKeyboardKey.pageUp]
            .contains(event.logicalKey)) {
          move(-1);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Scaffold(
          backgroundColor: Colors.black,
          body: Stack(children: [
            Positioned.fill(
                child: document == null
                    ? Center(
                        child: error == null
                            ? const CircularProgressIndicator()
                            : Text(error!,
                                style: const TextStyle(color: Colors.white)))
                    : PageView.builder(
                        key: const ValueKey('presentation-pages'),
                        controller: pages,
                        itemCount: document!.pages.length,
                        onPageChanged: (i) => setState(() {
                              page = i;
                              points = [];
                            }),
                        itemBuilder: (_, i) => Center(
                            child: AspectRatio(
                                aspectRatio: document!.pages[i].width /
                                    document!.pages[i].height,
                                child: PdfPageView(
                                    document: document,
                                    pageNumber: i + 1,
                                    maximumDpi: 180,
                                    backgroundColor: Colors.white,
                                    decoration: const BoxDecoration(
                                        color: Colors.white)))))),
            if (laser)
              Positioned.fill(
                  child: GestureDetector(
                      key: const ValueKey('presentation-laser'),
                      behavior: HitTestBehavior.opaque,
                      onPanStart: (d) => point(d.localPosition, start: true),
                      onPanUpdate: (d) => point(d.localPosition),
                      onTapDown: (d) => point(d.localPosition, start: true),
                      child: CustomPaint(painter: _LaserPainter(points)))),
            Positioned(
                top: 8,
                right: 8,
                child: SafeArea(
                    child: Material(
                        color: Colors.black54,
                        child: Row(children: [
                          IconButton(
                              tooltip: controls
                                  ? 'Ocultar controles'
                                  : 'Mostrar controles',
                              color: Colors.white,
                              onPressed: () =>
                                  setState(() => controls = !controls),
                              icon: Icon(controls
                                  ? Icons.visibility_off
                                  : Icons.visibility)),
                          IconButton(
                              tooltip: 'Sair da apresentação',
                              color: Colors.white,
                              onPressed: () => Navigator.maybePop(context),
                              icon: const Icon(Icons.close)),
                        ])))),
            if (controls)
              Positioned(
                  left: 8,
                  right: 8,
                  bottom: 12,
                  child: SafeArea(
                      child: Center(
                          child: Material(
                              color: Colors.black87,
                              borderRadius: BorderRadius.circular(12),
                              child: Wrap(
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  alignment: WrapAlignment.center,
                                  children: [
                                    IconButton(
                                        tooltip: 'Página anterior',
                                        color: Colors.white,
                                        onPressed:
                                            page == 0 ? null : () => move(-1),
                                        icon: const Icon(Icons.chevron_left)),
                                    Text(
                                        '${page + 1} / ${document?.pages.length ?? '…'}',
                                        style: const TextStyle(
                                            color: Colors.white)),
                                    IconButton(
                                        tooltip: 'Próxima página',
                                        color: Colors.white,
                                        onPressed: document == null ||
                                                page + 1 ==
                                                    document!.pages.length
                                            ? null
                                            : () => move(1),
                                        icon: const Icon(Icons.chevron_right)),
                                    TextButton.icon(
                                        onPressed: () => setState(() {
                                              laser = !laser;
                                              points = [];
                                            }),
                                        icon: Icon(Icons.highlight,
                                            color: laser
                                                ? Colors.redAccent
                                                : Colors.white),
                                        label: Text(
                                            laser
                                                ? 'Laser ligado'
                                                : 'Laser desligado',
                                            style: const TextStyle(
                                                color: Colors.white))),
                                  ])))))
          ])));
}

class _LaserPainter extends CustomPainter {
  const _LaserPainter(this.points);
  final List<Offset> points;
  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty) return;
    final paint = Paint()
      ..color = Colors.redAccent
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    for (var i = 1; i < points.length; i++) {
      canvas.drawLine(points[i - 1], points[i], paint);
    }
    canvas.drawCircle(points.last, 7, paint);
  }

  @override
  bool shouldRepaint(covariant _LaserPainter old) => true;
}
