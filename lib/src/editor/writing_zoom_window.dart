import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../model/ink_document.dart';
import '../pdf/pdf_page_background_view.dart';
import '../storage/notebook_storage.dart';
import 'ink_canvas.dart';
import 'ink_controller.dart';
import 'ink_image_layer.dart';
import 'ink_text_block_view.dart';
import 'writing_window_controller.dart';
import '../workspace/page_tools.dart';

class WritingZoomWindow extends StatefulWidget {
  const WritingZoomWindow(
      {required this.controller,
      required this.window,
      required this.storage,
      required this.onClose,
      super.key});
  final InkController controller;
  final WritingWindowController window;
  final NotebookStorage storage;
  final VoidCallback onClose;

  @override
  State<WritingZoomWindow> createState() => _WritingZoomWindowState();
}

class _WritingZoomWindowState extends State<WritingZoomWindow> {
  final TextEditingController _text = TextEditingController();
  final FocusNode _focus = FocusNode();
  int? _pen;
  Offset? _lastPoint;

  bool _insideWindow(Offset point) =>
      (Offset.zero & (widget.window.regionSize * widget.window.zoom))
          .contains(point);

  bool _isPen(PointerEvent event) =>
      event.kind == PointerDeviceKind.stylus ||
      event.kind == PointerDeviceKind.invertedStylus;

  void _down(PointerDownEvent event) {
    if (PageToolsScope.of(context)?.tools.placing != null) return;
    final pageId = PageToolsScope.of(context)?.tools.widget.document?.id;
    if (pageId != null &&
        PageToolsScope.blocksInk(
            context, pageId, widget.window.toPage(event.localPosition),
            pageSize: widget.controller.canvasSize)) {
      return;
    }
    if (!_isPen(event) ||
        _pen != null ||
        widget.controller.isDrawing ||
        !_insideWindow(event.localPosition) ||
        widget.window.picking) {
      return;
    }
    _pen = event.pointer;
    _lastPoint = event.localPosition;
    widget.controller.begin(PointerDownEvent(
      pointer: event.pointer,
      kind: event.kind,
      buttons: event.buttons,
      position: widget.window.toPage(event.localPosition),
      timeStamp: event.timeStamp,
      pressure: event.pressure,
      pressureMin: event.pressureMin,
      pressureMax: event.pressureMax,
      tilt: event.tilt,
    ));
  }

  void _move(PointerMoveEvent event) {
    if (event.pointer != _pen) return;
    if (!_insideWindow(event.localPosition)) {
      _up(PointerUpEvent(
          pointer: event.pointer,
          kind: event.kind,
          position: _lastPoint ?? Offset.zero,
          timeStamp: event.timeStamp));
      return;
    }
    _lastPoint = event.localPosition;
    widget.controller.update(PointerMoveEvent(
      pointer: event.pointer,
      kind: event.kind,
      buttons: event.buttons,
      position: widget.window.toPage(event.localPosition),
      timeStamp: event.timeStamp,
      pressure: event.pressure,
      pressureMin: event.pressureMin,
      pressureMax: event.pressureMax,
      tilt: event.tilt,
    ));
  }

  void _up(PointerUpEvent event) {
    if (event.pointer != _pen) return;
    final bool advance = widget.window.autoAdvance &&
        (widget.controller.tool == EditorTool.pen ||
            widget.controller.tool == EditorTool.highlighter) &&
        (_lastPoint?.dx ?? 0) >
            widget.window.regionSize.width * widget.window.zoom * 0.9;
    widget.controller.end(PointerUpEvent(
        pointer: event.pointer,
        kind: event.kind,
        position: widget.window.toPage(_insideWindow(event.localPosition)
            ? event.localPosition
            : _lastPoint ?? Offset.zero),
        timeStamp: event.timeStamp));
    _pen = null;
    if (advance) widget.window.advance();
  }

  @override
  void didUpdateWidget(WritingZoomWindow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) _pen = null;
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  Widget _ink(List<InkStroke> strokes, int layer) {
    final InkController ink = widget.controller;
    final bool highlighter = ink.tool == EditorTool.highlighter;
    final bool draft = (highlighter ? -1 : ink.drawingLayer) == layer;
    return InkCanvasLayer(
        draftRepaint: ink,
        draftPainter: () => ink.livePainterForLayer(layer),
        painter: InkCanvasPainter(
          strokes: strokes,
          draftPoints: draft ? ink.draftPoints : const <InkPoint>[],
          draftColor: ink.drawingColor,
          draftWidth: highlighter ? ink.penWidth * 4.5 : ink.penWidth,
          draftStyle: highlighter ? InkStrokeStyle.highlighter : ink.penStyle,
          paintPaper: layer == -1 && ink.pdfBackground == null,
          paperStyle: ink.paperStyle,
          paperColor: ink.paperColor,
          paper: ink.paper,
        ));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable:
            Listenable.merge(<Listenable>[widget.controller, widget.window]),
        builder: (BuildContext context, Widget? child) {
          final WritingWindowController window = widget.window;
          final InkController ink = widget.controller;
          return Material(
            key: const ValueKey<String>('writing-zoom-window'),
            elevation: 5,
            color: Theme.of(context).colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(12),
            clipBehavior: Clip.antiAlias,
            child: Column(children: <Widget>[
              SizedBox(
                  height: 48,
                  child: Row(children: <Widget>[
                    Expanded(
                        child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(children: <Widget>[
                        const SizedBox(width: 8),
                        Text(window.picking
                            ? 'Toque na folha para posicionar'
                            : 'Escrita ampliada'),
                        IconButton(
                            tooltip: 'Posicionar janela na folha',
                            onPressed: _pen == null ? window.pick : null,
                            icon: Icon(window.picking
                                ? Icons.touch_app
                                : Icons.my_location)),
                        IconButton(
                            tooltip: 'Trecho anterior',
                            onPressed: _pen == null
                                ? () => window.advance(backwards: true)
                                : null,
                            icon: const Icon(Icons.chevron_left)),
                        IconButton(
                            tooltip: 'Próximo trecho',
                            onPressed: _pen == null ? window.advance : null,
                            icon: const Icon(Icons.chevron_right)),
                        IconButton(
                            tooltip: 'Próxima linha',
                            onPressed: _pen == null ? window.nextLine : null,
                            icon: const Icon(Icons.keyboard_return)),
                        PopupMenuButton<double>(
                            tooltip: 'Ampliação da janela',
                            enabled: _pen == null,
                            onSelected: window.setZoom,
                            itemBuilder: (_) => <double>[1.5, 2, 2.5, 3, 4]
                                .map((double value) => PopupMenuItem<double>(
                                    value: value, child: Text('${value}x')))
                                .toList(),
                            child: Padding(
                                padding: const EdgeInsets.all(12),
                                child: Text('${window.zoom}x'))),
                        IconButton(
                            tooltip: 'Avanço automático da janela',
                            isSelected: window.autoAdvance,
                            onPressed: () =>
                                window.setAutoAdvance(!window.autoAdvance),
                            icon: const Icon(Icons.fast_forward_outlined)),
                      ]),
                    )),
                    IconButton(
                        tooltip: 'Fechar escrita ampliada',
                        onPressed: _pen == null ? widget.onClose : null,
                        icon: const Icon(Icons.close)),
                  ])),
              Expanded(child: LayoutBuilder(
                  builder: (BuildContext context, BoxConstraints constraints) {
                final Size viewport = constraints.biggest;
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted && _pen == null) {
                    window.configure(ink.canvasSize, viewport);
                  }
                });
                return ClipRect(
                    child: Listener(
                  key: const ValueKey<String>('writing-window-input'),
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: _down,
                  onPointerMove: _move,
                  onPointerUp: _up,
                  onPointerCancel: (PointerCancelEvent event) {
                    if (_pen != event.pointer) return;
                    ink.cancel();
                    _pen = null;
                  },
                  child: IgnorePointer(
                      child: OverflowBox(
                    alignment: Alignment.topLeft,
                    minWidth: ink.canvasSize.width,
                    maxWidth: ink.canvasSize.width,
                    minHeight: ink.canvasSize.height,
                    maxHeight: ink.canvasSize.height,
                    child: Transform(
                      alignment: Alignment.topLeft,
                      transform: Matrix4.identity()
                        ..scaleByDouble(window.zoom, window.zoom, 1, 1)
                        ..translateByDouble(
                            -window.origin.dx, -window.origin.dy, 0, 1),
                      child: SizedBox.fromSize(
                          size: ink.canvasSize,
                          child: Stack(
                            fit: StackFit.expand,
                            children: <Widget>[
                              if (ink.pdfBackground
                                  case final PdfPageBackground pdf)
                                PdfPageBackgroundView(
                                    storage: widget.storage, background: pdf),
                              _ink(ink.backgroundStrokes, -1),
                              InkImageLayer(
                                  storage: widget.storage, controller: ink),
                              _ink(ink.normalStrokes, 0),
                              for (final InkTextBlock block
                                  in ink.visibleTextBlocks)
                                Positioned(
                                    left: block.dx,
                                    top: block.dy,
                                    width: block.width,
                                    child: InkTextBlockView(
                                        block: block,
                                        editing: false,
                                        interactive: false,
                                        alignedToPaper: paperAlignsTypedText(
                                            ink.paperStyle),
                                        controller: _text,
                                        focusNode: _focus,
                                        onTap: () {},
                                        onChanged: (_) {},
                                        paper: ink.paper)),
                              _ink(ink.foregroundStrokes, 1),
                              if (PageToolsScope.of(context)
                                      ?.tools
                                      .widget
                                      .document
                                      ?.id
                                  case final String pageId)
                                PageToolsOverlay(
                                    ink: ink,
                                    pageId: pageId,
                                    pageSize: ink.canvasSize),
                            ],
                          )),
                    ),
                  )),
                ));
              })),
            ]),
          );
        },
      );
}
