import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../model/workspace_record.dart';

class PageTableData {
  PageTableData(
      {required this.cells,
      required this.width,
      required this.rowHeight,
      this.x = 60,
      this.y = 60});
  final List<List<String>> cells;
  final double x, y, width, rowHeight;
  int get rows => cells.length;
  int get columns => cells.first.length;
  double get height => rows * rowHeight;
  factory PageTableData.fromRecord(WorkspaceRecord r) {
    final raw = r.data['cells'];
    final cells = raw is List
        ? raw
            .take(20)
            .whereType<List>()
            .map((row) => row.take(10).map((s) => s.toString()).toList())
            .toList()
        : <List<String>>[];
    if (cells.isEmpty) cells.add(['', '']);
    final cols = math.max(1, cells.map((r) => r.length).reduce(math.max));
    for (final row in cells) {
      while (row.length < cols) {
        row.add('');
      }
    }
    double n(String k, double fallback, double min, double max) {
      final value = r.data[k];
      return value is num && value.isFinite
          ? value.toDouble().clamp(min, max)
          : fallback;
    }

    return PageTableData(
        cells: cells,
        x: n('x', 60, 0, 100000),
        y: n('y', 60, 0, 100000),
        width: n('width', 600, 80, 100000),
        rowHeight: n('rowHeight', 72, 36, 600));
  }
  PageTableData fit(Size page, {double? left, double? top}) {
    final w = width.clamp(40, page.width).toDouble();
    final h = math.min(rowHeight, page.height / rows);
    return PageTableData(
        cells: cells,
        width: w,
        rowHeight: h,
        x: (left ?? x).clamp(0, math.max(0, page.width - w)),
        y: (top ?? y).clamp(0, math.max(0, page.height - rows * h)));
  }

  Map<String, Object?> toJson() => {
        'cells': cells,
        'x': x,
        'y': y,
        'width': width,
        'rowHeight': rowHeight,
        'height': height
      };
}

class PageTableBlock extends StatefulWidget {
  const PageTableBlock(
      {required this.record,
      required this.pageSize,
      required this.onEdit,
      required this.onMove,
      super.key});
  final WorkspaceRecord record;
  final Size pageSize;
  final void Function(int row, int col) onEdit;
  final Future<void> Function(PageTableData data) onMove;
  @override
  State<PageTableBlock> createState() => _PageTableBlockState();
}

class _PageTableBlockState extends State<PageTableBlock> {
  Offset delta = Offset.zero;
  bool saving = false;
  @override
  Widget build(BuildContext context) {
    final data = PageTableData.fromRecord(widget.record).fit(widget.pageSize);
    final moved = data.fit(widget.pageSize,
        left: data.x + delta.dx, top: data.y + delta.dy);
    return Positioned(
        left: moved.x,
        top: moved.y,
        width: moved.width,
        height: moved.height,
        child: Material(
            color: Colors.white,
            child: Stack(children: [
              Column(children: [
                for (var r = 0; r < data.rows; r++)
                  Expanded(
                      child: Row(children: [
                    for (var c = 0; c < data.columns; c++)
                      Expanded(
                          child: InkWell(
                              onTap: saving ? null : () => widget.onEdit(r, c),
                              child: Container(
                                  height: double.infinity,
                                  decoration: BoxDecoration(
                                      color: r == 0
                                          ? const Color(0xFFF1ECFA)
                                          : Colors.white,
                                      border: Border.all(
                                          color: const Color(0xFF777777),
                                          width: .8)),
                                  padding: const EdgeInsets.all(6),
                                  child: ClipRect(
                                      child: Text(data.cells[r][c],
                                          style: TextStyle(
                                              color: Colors.black,
                                              fontSize: 18,
                                              fontWeight: r == 0
                                                  ? FontWeight.w600
                                                  : FontWeight.normal)))))),
                  ]))
              ]),
              Positioned(
                  right: 0,
                  top: 0,
                  child: Tooltip(
                      message: 'Arrastar tabela',
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onPanUpdate: saving
                            ? null
                            : (details) =>
                                setState(() => delta += details.delta),
                        onPanCancel: () => setState(() => delta = Offset.zero),
                        onPanEnd: saving
                            ? null
                            : (_) async {
                                setState(() => saving = true);
                                try {
                                  await widget.onMove(data.fit(widget.pageSize,
                                      left: data.x + delta.dx,
                                      top: data.y + delta.dy));
                                } finally {
                                  if (mounted) {
                                    setState(() {
                                      delta = Offset.zero;
                                      saving = false;
                                    });
                                  }
                                }
                              },
                        child: const ColoredBox(
                            color: Color(0xFFE1D5F2),
                            child: Padding(
                                padding: EdgeInsets.all(4),
                                child: Icon(Icons.open_with, size: 22))),
                      ))),
            ])));
  }
}

class PageTableDialog extends StatefulWidget {
  const PageTableDialog(
      {required this.record,
      required this.pageSize,
      required this.onSave,
      this.row = 0,
      this.column = 0,
      super.key});
  final WorkspaceRecord record;
  final Size pageSize;
  final int row, column;
  final Future<void> Function(WorkspaceRecord) onSave;
  @override
  State<PageTableDialog> createState() => _PageTableDialogState();
}

class _PageTableDialogState extends State<PageTableDialog> {
  late final title = TextEditingController(text: widget.record.title);
  late final original =
      PageTableData.fromRecord(widget.record).fit(widget.pageSize);
  late List<List<String>> cells = original.cells.map(List<String>.of).toList();
  late double width = original.width, rowHeight = original.rowHeight;
  bool busy = false;
  String? error;
  Future<void> _save({bool deleted = false}) async {
    if (busy) return;
    if (deleted &&
        await showDialog<bool>(
                context: context,
                builder: (c) => AlertDialog(
                        title: const Text('Excluir esta tabela?'),
                        content: const Text(
                            'As células desta tabela serão removidas dos aparelhos após sincronizar.'),
                        actions: [
                          TextButton(
                              onPressed: () => Navigator.pop(c, false),
                              child: const Text('Cancelar')),
                          FilledButton(
                              onPressed: () => Navigator.pop(c, true),
                              child: const Text('Excluir'))
                        ])) !=
            true) {
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final data = PageTableData(
              cells: cells,
              width: width,
              rowHeight: rowHeight,
              x: original.x,
              y: original.y)
          .fit(widget.pageSize);
      await widget.onSave(widget.record.copyWith(
          title: title.text.trim().isEmpty ? 'Tabela' : title.text.trim(),
          data: data.toJson(),
          updatedAt: DateTime.now().toUtc(),
          deleted: deleted));
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) {
        setState(() {
          busy = false;
          error =
              'Não foi possível salvar, ou a tabela mudou em outro aparelho. Seu texto permanece aqui; copie-o antes de reabrir.';
        });
      }
    }
  }

  @override
  void dispose() {
    title.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
      canPop: !busy,
      child: AlertDialog(
        title: const Text('Editar tabela'),
        content: SizedBox(
            width: 760,
            height: 520,
            child: Column(children: [
              TextField(
                  controller: title,
                  enabled: !busy,
                  maxLength: 80,
                  decoration: const InputDecoration(labelText: 'Nome')),
              Wrap(spacing: 8, children: [
                TextButton(
                    onPressed: busy ||
                            cells.length >=
                                math.min(20, widget.pageSize.height ~/ 36)
                        ? null
                        : () => setState(() =>
                            cells.add(List.filled(cells.first.length, ''))),
                    child: const Text('+ Linha')),
                TextButton(
                    onPressed: busy || cells.first.length >= 10
                        ? null
                        : () => setState(() {
                              for (final row in cells) {
                                row.add('');
                              }
                            }),
                    child: const Text('+ Coluna')),
                TextButton(
                    onPressed: busy ||
                            cells.length < 2 ||
                            cells.last.any((s) => s.isNotEmpty)
                        ? null
                        : () => setState(() => cells.removeLast()),
                    child: const Text('− Linha vazia')),
                TextButton(
                    onPressed: busy ||
                            cells.first.length < 2 ||
                            cells.any((r) => r.last.isNotEmpty)
                        ? null
                        : () => setState(() {
                              for (final row in cells) {
                                row.removeLast();
                              }
                            }),
                    child: const Text('− Coluna vazia')),
              ]),
              Row(children: [
                const Text('Largura'),
                Expanded(
                    child: Slider(
                        value: width.clamp(80, widget.pageSize.width),
                        min: 80,
                        max: math.max(81, widget.pageSize.width),
                        onChanged:
                            busy ? null : (v) => setState(() => width = v)))
              ]),
              Row(children: [
                const Text('Altura da linha'),
                Expanded(
                    child: Slider(
                        value: rowHeight.clamp(36, 300),
                        min: 36,
                        max: 300,
                        onChanged:
                            busy ? null : (v) => setState(() => rowHeight = v)))
              ]),
              const Text(
                  'Toque em uma célula para digitar. Linhas/colunas com texto não são removidas pelos botões −.'),
              if (error != null)
                Text(error!, style: const TextStyle(color: Colors.red)),
              Expanded(
                  child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: SizedBox(
                          width: math.max(500, cells.first.length * 180),
                          child: ListView.builder(
                              itemCount: cells.length,
                              itemBuilder: (_, r) => Row(children: [
                                    for (var c = 0; c < cells[r].length; c++)
                                      Expanded(
                                          child: Padding(
                                              padding: const EdgeInsets.all(3),
                                              child: TextFormField(
                                                  key: ValueKey('cell-$r-$c'),
                                                  initialValue: cells[r][c],
                                                  enabled: !busy,
                                                  autofocus: r == widget.row &&
                                                      c == widget.column,
                                                  maxLength: 2000,
                                                  minLines: 1,
                                                  maxLines: 4,
                                                  decoration: InputDecoration(
                                                      labelText:
                                                          '${r + 1}:${c + 1}',
                                                      counterText: '',
                                                      border:
                                                          const OutlineInputBorder()),
                                                  onChanged: (v) => setState(
                                                      () => cells[r][c] = v)))),
                                  ]))))),
            ])),
        actions: [
          TextButton(
              onPressed: busy ? null : () => _save(deleted: true),
              child: const Text('Excluir tabela')),
          TextButton(
              onPressed: busy ? null : () => Navigator.pop(context),
              child: const Text('Cancelar')),
          FilledButton(
              onPressed: busy ? null : _save,
              child: const Text('Salvar tabela'))
        ],
      ));
}
