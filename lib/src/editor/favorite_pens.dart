import 'dart:async';

import 'package:flutter/material.dart';

import '../model/favorite_pen.dart';
import '../model/ink_document.dart';
import '../storage/favorite_pen_store.dart';
import 'ink_controller.dart';
import 'input_options.dart';

String _styleName(InkStrokeStyle style) => switch (style) {
      InkStrokeStyle.ballpoint => 'Esferográfica',
      InkStrokeStyle.fountain => 'Caneta-tinteiro',
      InkStrokeStyle.brush => 'Pincel',
      InkStrokeStyle.pencil => 'Lápis',
      InkStrokeStyle.marker => 'Marcador',
      InkStrokeStyle.highlighter => 'Marca-texto',
      InkStrokeStyle.laser => 'Ponteiro laser',
    };

IconData _styleIcon(InkStrokeStyle style) => switch (style) {
      InkStrokeStyle.ballpoint => Icons.edit_outlined,
      InkStrokeStyle.fountain => Icons.history_edu_outlined,
      InkStrokeStyle.brush => Icons.brush,
      InkStrokeStyle.pencil => Icons.create_outlined,
      InkStrokeStyle.marker => Icons.brush_outlined,
      InkStrokeStyle.highlighter => Icons.border_color_outlined,
      InkStrokeStyle.laser => Icons.auto_awesome,
    };

String _widthLabel(double width) =>
    width.toStringAsFixed(1).replaceAll('.', ',');

Future<bool> _loadFavorites(
    BuildContext context, FavoritePenStore store) async {
  try {
    await store.load();
    return context.mounted;
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(
        content:
            Text('Não foi possível carregar as favoritas. Tente novamente.'),
      ));
    }
    return false;
  }
}

Future<void> showFavoritePenEditor(BuildContext context, FavoritePenStore store,
    InkController controller, int index) async {
  if (!await _loadFavorites(context, store) || !context.mounted) return;
  final InkStrokeStyle currentStyle = controller.tool == EditorTool.highlighter
      ? InkStrokeStyle.highlighter
      : controller.penStyle;
  await showDialog<void>(
    context: context,
    builder: (BuildContext context) => _FavoritePenDialog(
      store: store,
      index: index,
      current: FavoritePen(
        response: controller.effectivePenResponse,
        style: FavoritePen.styles.contains(currentStyle)
            ? currentStyle
            : InkStrokeStyle.ballpoint,
        color: controller.selectedColor.withAlpha(255),
        width: controller.penWidth
            .clamp(FavoritePen.minWidth, FavoritePen.maxWidth)
            .toDouble(),
      ),
    ),
  );
}

Future<void> showFavoritePensSettings(BuildContext context,
    FavoritePenStore store, InkController controller) async {
  if (!await _loadFavorites(context, store) || !context.mounted) return;
  final int? index = await showModalBottomSheet<int>(
    context: context,
    showDragHandle: true,
    builder: (BuildContext context) => SafeArea(
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
          const ListTile(
            title: Text('Canetas favoritas'),
            subtitle:
                Text('Toque na barra para usar. Segure para personalizar.'),
          ),
          for (int index = 0; index < store.pens.length; index++)
            ListTile(
              leading: Icon(_styleIcon(store.pens[index].style),
                  color: store.pens[index].color),
              title: Text(
                  'Favorita ${index + 1}: ${_styleName(store.pens[index].style)}'),
              subtitle:
                  Text('Espessura ${_widthLabel(store.pens[index].width)}'),
              trailing: const Icon(Icons.edit_outlined),
              onTap: () => Navigator.of(context).pop(index),
            ),
        ]),
      ),
    ),
  );
  if (index != null && context.mounted) {
    await showFavoritePenEditor(context, store, controller, index);
  }
}

class FavoritePens extends StatefulWidget {
  const FavoritePens(
      {required this.controller,
      required this.store,
      this.axis = Axis.horizontal,
      super.key});

  final InkController controller;
  final FavoritePenStore store;
  final Axis axis;

  @override
  State<FavoritePens> createState() => _FavoritePensState();
}

class _FavoritePensState extends State<FavoritePens> {
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(FavoritePens oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.store != widget.store) _load();
  }

  void _load() {
    // Keep default shortcuts usable if storage is temporarily unavailable.
    // Opening the editor retries loading and reports any error to the user.
    unawaited(widget.store.load().catchError((Object _) {}));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable:
            Listenable.merge(<Listenable>[widget.store, widget.controller]),
        builder: (BuildContext context, Widget? child) => Flex(
          direction: widget.axis,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            for (int index = 0; index < widget.store.pens.length; index++)
              _favorite(context, index, widget.store.pens[index]),
          ],
        ),
      );

  Widget _favorite(BuildContext context, int index, FavoritePen pen) {
    final bool selected = widget.controller.usesFavoritePen(pen);
    final String label =
        '${pen.name.isEmpty ? 'Favorita ${index + 1}' : pen.name}: ${_styleName(pen.style)} · ${_widthLabel(pen.width)}';
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      hint: 'Toque para usar. Mantenha pressionado para editar.',
      child: Tooltip(
        message: '$label\nSegure para personalizar',
        excludeFromSemantics: true,
        child: InkWell(
          key: ValueKey<String>('favorite-pen-$index'),
          borderRadius: BorderRadius.circular(14),
          onTap: () => widget.controller.useFavoritePen(pen),
          onLongPress: () => showFavoritePenEditor(
              context, widget.store, widget.controller, index),
          child: Ink(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: selected
                  ? Theme.of(context).colorScheme.secondaryContainer
                  : null,
              borderRadius: BorderRadius.circular(14),
              border: selected
                  ? Border.all(color: Theme.of(context).colorScheme.primary)
                  : null,
            ),
            child: ExcludeSemantics(
              child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    Icon(_styleIcon(pen.style), color: pen.color, size: 23),
                    SizedBox(
                      height: 16,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text('${index + 1} · ${_widthLabel(pen.width)}',
                            maxLines: 1,
                            style: const TextStyle(fontSize: 10, height: 1.3)),
                      ),
                    ),
                  ]),
            ),
          ),
        ),
      ),
    );
  }
}

class _FavoritePenDialog extends StatefulWidget {
  const _FavoritePenDialog(
      {required this.store, required this.index, required this.current});

  final FavoritePenStore store;
  final int index;
  final FavoritePen current;

  @override
  State<_FavoritePenDialog> createState() => _FavoritePenDialogState();
}

class _FavoritePenDialogState extends State<_FavoritePenDialog> {
  static const Map<String, Color> _colors = <String, Color>{
    'Preto': Color(0xFF202124),
    'Azul': Color(0xFF1A73E8),
    'Vermelho': Color(0xFFD93025),
    'Verde': Color(0xFF188038),
    'Amarelo': Color(0xFFF9AB00),
    'Roxo': Color(0xFF7B1FA2),
    'Rosa': Color(0xFFD81B60),
    'Cinza': Color(0xFF757575),
  };

  late InkStrokeStyle _style;
  late Color _color;
  late double _width;
  String _name = '';
  PenResponse? _response;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _use(widget.store.pens[widget.index]);
  }

  void _use(FavoritePen pen) {
    _style = pen.style;
    _color = pen.color;
    _width = pen.width;
    _name = pen.name;
    _response = pen.response;
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.store.replace(
          widget.index,
          FavoritePen(
              style: _style,
              color: _color,
              width: _width,
              name: _name,
              response: _response));
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error =
              'Não foi possível salvar. Sua favorita anterior foi mantida. Tente novamente.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !_saving,
        child: AlertDialog(
          scrollable: true,
          title: Text('Editar favorita ${widget.index + 1}'),
          content: SizedBox(
            width: 360,
            child: IgnorePointer(
              ignoring: _saving,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  const Text(
                      'Salva neste aparelho, sem alterar os traços da página.'),
                  const SizedBox(height: 16),
                  TextFormField(
                      initialValue: _name,
                      maxLength: 40,
                      decoration:
                          const InputDecoration(labelText: 'Nome da favorita'),
                      onChanged: (value) => _name = value),
                  const Text('Tipo de caneta'),
                  DropdownButton<InkStrokeStyle>(
                    key: const ValueKey<String>('favorite-pen-style'),
                    isExpanded: true,
                    value: _style,
                    items: FavoritePen.styles
                        .map((InkStrokeStyle style) =>
                            DropdownMenuItem<InkStrokeStyle>(
                                value: style, child: Text(_styleName(style))))
                        .toList(),
                    onChanged: (InkStrokeStyle? style) {
                      if (style != null) setState(() => _style = style);
                    },
                  ),
                  const SizedBox(height: 8),
                  const Text('Cor'),
                  Wrap(children: <Widget>[
                    for (final MapEntry<String, Color> entry in _colors.entries)
                      IconButton(
                        tooltip: 'Cor favorita: ${entry.key}',
                        constraints:
                            const BoxConstraints(minWidth: 48, minHeight: 48),
                        isSelected: _color == entry.value,
                        onPressed: () => setState(() => _color = entry.value),
                        icon: Icon(Icons.circle, color: entry.value),
                        selectedIcon:
                            Icon(Icons.check_circle, color: entry.value),
                      ),
                  ]),
                  const SizedBox(height: 8),
                  Text('Espessura: ${_widthLabel(_width)}'),
                  Slider(
                    key: const ValueKey<String>('favorite-pen-width'),
                    min: FavoritePen.minWidth,
                    max: FavoritePen.maxWidth,
                    divisions: 108,
                    value: _width,
                    label: _widthLabel(_width),
                    onChanged: (double width) => setState(() => _width = width),
                  ),
                  OutlinedButton(
                    onPressed: () => setState(() => _use(widget.current)),
                    child: const Text('Usar configuração atual'),
                  ),
                  TextButton(
                    onPressed: () => setState(
                        () => _use(FavoritePen.defaults[widget.index])),
                    child: const Text('Restaurar padrão desta favorita'),
                  ),
                  if (_error != null)
                    Text(_error!,
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.error)),
                ],
              ),
            ),
          ),
          actions: <Widget>[
            TextButton(
                onPressed: _saving ? null : () => Navigator.of(context).pop(),
                child: const Text('Cancelar')),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: _saving
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('Salvar'),
            ),
          ],
        ),
      );
}
