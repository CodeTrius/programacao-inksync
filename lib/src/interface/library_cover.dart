import 'dart:async';
import 'package:flutter/material.dart';
import '../model/workspace_record.dart';
import '../storage/notebook_storage.dart';
import '../editor/custom_color_dialog.dart';

class LibraryCover extends StatefulWidget {
  const LibraryCover(
      {required this.storage,
      required this.entityId,
      required this.notebookId,
      required this.fallback,
      required this.child,
      this.onChanged,
      super.key});
  final NotebookStorage storage;
  final String entityId, notebookId;
  final Color fallback;
  final Widget child;
  final VoidCallback? onChanged;
  @override
  State<LibraryCover> createState() => _LibraryCoverState();
}

class _LibraryCoverState extends State<LibraryCover> {
  Color? color;
  int pattern = 0, generation = 0;
  @override
  void initState() {
    super.initState();
    widget.storage.resourceChanges.addListener(reload);
    reload();
  }

  @override
  void didUpdateWidget(LibraryCover old) {
    super.didUpdateWidget(old);
    if (old.storage != widget.storage) {
      old.storage.resourceChanges.removeListener(reload);
      widget.storage.resourceChanges.addListener(reload);
    }
    if (old.storage != widget.storage || old.entityId != widget.entityId) {
      reload();
    }
  }

  @override
  void dispose() {
    widget.storage.resourceChanges.removeListener(reload);
    super.dispose();
  }

  void reload() {
    unawaited(_reload());
  }

  Future<void> _reload() async {
    final request = ++generation;
    try {
      final records = await widget.storage.loadResources();
      final matches = records
          .where((r) => r.id == 'cover-${widget.entityId}' && !r.deleted);
      if (!mounted || generation != request) return;
      final data =
          matches.isEmpty ? const <String, Object?>{} : matches.first.data;
      setState(() {
        color = data['color'] is int ? Color(data['color'] as int) : null;
        pattern =
            data['pattern'] is int ? (data['pattern'] as int).clamp(0, 2) : 0;
      });
    } catch (_) {/* Leave the original cover visible on read failure. */}
  }

  Future<void> edit() async {
    var draftColor = color ?? widget.fallback, draftPattern = pattern;
    bool busy = false;
    String? error;
    await showDialog<void>(
        context: context,
        builder: (context) => StatefulBuilder(
            builder: (context, update) => PopScope(
                canPop: !busy,
                child: AlertDialog(
                  title: const Text('Personalizar capa'),
                  content: SizedBox(
                      width: 340,
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        SizedBox(
                            height: 130,
                            width: double.infinity,
                            child: CustomPaint(
                                painter: CoverPainter(draftColor, draftPattern),
                                child: const Icon(Icons.menu_book,
                                    color: Colors.white, size: 52))),
                        Wrap(children: [
                          for (final c in [
                            const Color(0xFF65558F),
                            Colors.blue,
                            Colors.teal,
                            Colors.orange,
                            Colors.pink,
                            Colors.blueGrey
                          ])
                            IconButton(
                                icon: Icon(Icons.circle, color: c),
                                onPressed: busy
                                    ? null
                                    : () => update(() => draftColor = c)),
                          IconButton(
                              tooltip: 'Cor personalizada da capa',
                              icon: const Icon(Icons.colorize),
                              onPressed: busy
                                  ? null
                                  : () async {
                                      final next = await showCustomColorDialog(
                                          context, draftColor);
                                      if (context.mounted && next != null) {
                                        update(() => draftColor = next);
                                      }
                                    })
                        ]),
                        SegmentedButton<int>(
                            segments: const [
                              ButtonSegment(value: 0, label: Text('Lisa')),
                              ButtonSegment(value: 1, label: Text('Listras')),
                              ButtonSegment(value: 2, label: Text('Pontos'))
                            ],
                            selected: {
                              draftPattern
                            },
                            onSelectionChanged: busy
                                ? null
                                : (v) => update(() => draftPattern = v.single)),
                        if (error != null)
                          Text(error!,
                              style: TextStyle(
                                  color: Theme.of(context).colorScheme.error)),
                      ])),
                  actions: [
                    TextButton(
                        onPressed: busy ? null : () => Navigator.pop(context),
                        child: const Text('Cancelar')),
                    FilledButton(
                        onPressed: busy
                            ? null
                            : () async {
                                update(() {
                                  busy = true;
                                  error = null;
                                });
                                try {
                                  await widget.storage.saveResource(
                                      WorkspaceRecord(
                                          id: 'cover-${widget.entityId}',
                                          kind: 'cover',
                                          title: 'Capa',
                                          notebookId: widget.notebookId,
                                          updatedAt: DateTime.now().toUtc(),
                                          data: {
                                        'color': draftColor.toARGB32(),
                                        'pattern': draftPattern
                                      }));
                                  widget.onChanged?.call();
                                  if (context.mounted) Navigator.pop(context);
                                } catch (_) {
                                  if (context.mounted) {
                                    update(() {
                                      busy = false;
                                      error = 'Não foi possível salvar a capa.';
                                    });
                                  }
                                }
                              },
                        child: Text(busy ? 'Salvando…' : 'Salvar'))
                  ],
                ))));
  }

  @override
  Widget build(BuildContext context) => ClipRect(
      child: CustomPaint(
          painter: CoverPainter(color ?? widget.fallback, pattern),
          child: Stack(fit: StackFit.expand, children: [
            widget.child,
            Positioned(
                bottom: 4,
                right: 4,
                child: IconButton.filledTonal(
                    tooltip: 'Personalizar capa',
                    onPressed: edit,
                    icon: const Icon(Icons.palette_outlined, size: 18))),
          ])));
}

class CoverPainter extends CustomPainter {
  const CoverPainter(this.color, this.pattern);
  final Color color;
  final int pattern;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = color);
    final p = Paint()
      ..color = Colors.white.withAlpha(35)
      ..strokeWidth = 12;
    if (pattern == 1) {
      for (double x = -size.height; x < size.width; x += 38) {
        canvas.drawLine(Offset(x, 0), Offset(x + size.height, size.height), p);
      }
    } else if (pattern == 2) {
      for (double y = 12; y < size.height; y += 24) {
        for (double x = 12; x < size.width; x += 24) {
          canvas.drawCircle(Offset(x, y), 3, p);
        }
      }
    }
    canvas.drawRect(Rect.fromLTWH(10, 0, 5, size.height),
        Paint()..color = Colors.black.withAlpha(24));
  }

  @override
  bool shouldRepaint(CoverPainter old) =>
      color != old.color || pattern != old.pattern;
}
