import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../model/ink_document.dart';
import '../storage/favorite_pen_store.dart';
import 'favorite_pens.dart';
import 'android_editor_scope.dart';
import 'ink_controller.dart';
import 'paper_picker_sheet.dart';
import 'pen_settings_sheet.dart';
import 'toolbar_customization.dart';
import '../workspace/page_tools.dart';

class EditorToolbar extends StatelessWidget {
  const EditorToolbar({
    required this.controller,
    required this.onClear,
    this.onFinishText,
    this.onDeleteText,
    this.onInsertImage,
    this.onTakePhoto,
    this.onPasteImage,
    this.onCropImage,
    this.favoritePenStore,
    super.key,
  });

  final InkController controller;
  final VoidCallback onClear;
  final VoidCallback? onFinishText;
  final VoidCallback? onDeleteText;
  final VoidCallback? onInsertImage;
  final VoidCallback? onTakePhoto;
  final VoidCallback? onPasteImage;
  final VoidCallback? onCropImage;
  final FavoritePenStore? favoritePenStore;

  static const List<Color> _colors = <Color>[
    Color(0xFF202124),
    Color(0xFF1A73E8),
    Color(0xFFD93025),
    Color(0xFF188038),
    Color(0xFFF9AB00),
  ];

  @override
  Widget build(BuildContext context) {
    return ToolbarCustomization(
        storage: PageToolsScope.of(context)?.tools.widget.storage,
        builder: (context, settings, configure) =>
            _buildToolbar(context, settings, configure));
  }

  Widget _buildToolbar(BuildContext context, ToolbarArrangement settings,
      VoidCallback configure) {
    final bool android = defaultTargetPlatform == TargetPlatform.android;
    final tools = PageToolsScope.of(context)?.tools;
    final AndroidEditorScope? scope =
        android ? AndroidEditorScope.maybeOf(context) : null;
    final bool desktop = switch (defaultTargetPlatform) {
      TargetPlatform.windows ||
      TargetPlatform.macOS ||
      TargetPlatform.linux =>
        true,
      _ => false,
    };
    final double targetSize = desktop ? 40 : 48;
    final ColorScheme colors = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double width = constraints.hasBoundedWidth
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width - 24;
        final List<_ToolbarAction> imageActions = _imageActions();
        final List<_ToolbarAction> drawingActions = _drawingActions(context);
        final List<_ToolbarAction> pageActions = _pageActions(context);
        final List<_ToolbarAction> moreActions = <_ToolbarAction>[
          _ToolbarAction('Personalizar barra', Icons.tune, configure),
          if (tools != null)
            _ToolbarAction('Estudo e organização', Icons.school_outlined,
                tools.showActions),
          if (scope != null) ...<_ToolbarAction>[
            _ToolbarAction(
                scope.window == null
                    ? 'Escrita ampliada'
                    : 'Fechar escrita ampliada',
                Icons.zoom_in,
                scope.onToggleWindow),
            _ToolbarAction('Posição da barra', Icons.view_sidebar_outlined,
                scope.onDockSettings),
            _ToolbarAction(
                scope.historyGestures
                    ? 'Desativar gestos de desfazer/refazer'
                    : 'Ativar gestos de desfazer/refazer',
                Icons.touch_app_outlined,
                scope.onToggleHistoryGestures),
            _ToolbarAction('Converter manuscrito', Icons.text_snippet_outlined,
                scope.onConvert),
          ],
          if (android)
            _ToolbarAction(
                'Personalizar canetas favoritas',
                Icons.star_outline,
                () => showFavoritePensSettings(context,
                    favoritePenStore ?? FavoritePenStore.shared, controller)),
          if (!desktop) ...drawingActions.skip(3),
          if (android) ...[
            if (settings.hidden.contains('pen')) drawingActions[0],
            if (settings.hidden.contains('highlighter')) drawingActions[1],
            if (settings.hidden.contains('eraser')) drawingActions[2],
            if (settings.hidden.contains('select')) _lassoAction,
            if (settings.hidden.contains('images')) ...imageActions,
            if (settings.hidden.contains('text')) ..._textActions(),
            if (settings.hidden.contains('ink'))
              _ToolbarAction('Cor e espessura', Icons.palette_outlined,
                  () => _showInkSettings(context)),
          ],
          ...pageActions,
        ];
        if (scope?.vertical == true) {
          return Material(
            key: const ValueKey<String>('vertical-editor-toolbar'),
            elevation: 3,
            color: colors.surfaceContainerLow,
            borderRadius: BorderRadius.circular(18),
            child: Column(children: <Widget>[
              Expanded(
                  child: SingleChildScrollView(
                key: const ValueKey<String>('editor-toolbar-tools'),
                child: Column(children: <Widget>[
                  ..._selectionActions().map(_button),
                  if (controller.selectedStrokeIds.isNotEmpty)
                    IconButton(
                        tooltip: 'Converter manuscrito',
                        onPressed: scope!.onConvert,
                        icon: const Icon(Icons.text_snippet_outlined)),
                  ...settings.arrange({
                    'pen': [_button(drawingActions[0])],
                    'highlighter': [_button(drawingActions[1])],
                    'eraser': [_button(drawingActions[2])],
                    'select': [_button(_lassoAction)],
                    'favorites': [
                      FavoritePens(
                          controller: controller,
                          store: favoritePenStore ?? FavoritePenStore.shared,
                          axis: Axis.vertical)
                    ],
                    'ink': [
                      IconButton(
                          tooltip: 'Cor e espessura',
                          onPressed: () => _showInkSettings(context),
                          icon: Icon(Icons.palette_outlined,
                              color: controller.selectedColor))
                    ],
                    'text': _textActions().map(_button).toList(),
                    'images': [
                      _menu('Imagens', Icons.add_photo_alternate_outlined,
                          imageActions, 48)
                    ],
                  }),
                ]),
              )),
              const Divider(height: 8),
              IconButton(
                  tooltip: 'Desfazer',
                  onPressed: controller.canUndo ? controller.undo : null,
                  icon: const Icon(Icons.undo)),
              IconButton(
                  tooltip: 'Refazer',
                  onPressed: controller.canRedo ? controller.redo : null,
                  icon: const Icon(Icons.redo)),
              _menu('Mais ferramentas', Icons.more_horiz, moreActions, 48),
            ]),
          );
        }
        return Center(
          heightFactor: 1,
          child: SizedBox(
            width: width
                .clamp(
                    0,
                    desktop
                        ? 1040
                        : settings.compact
                            ? 620
                            : 1120)
                .toDouble(),
            child: Material(
              key: ValueKey<String>(
                  desktop ? 'desktop-editor-toolbar' : 'touch-editor-toolbar'),
              elevation: 3,
              color: colors.surfaceContainerLow,
              borderRadius: BorderRadius.circular(desktop ? 12 : 22),
              child: IconButtonTheme(
                data: IconButtonThemeData(
                  style: IconButton.styleFrom(
                    minimumSize: Size.square(targetSize),
                    maximumSize: Size.square(targetSize),
                    padding: const EdgeInsets.all(8),
                    iconSize: desktop ? 20 : 24,
                    tapTargetSize: desktop
                        ? MaterialTapTargetSize.shrinkWrap
                        : MaterialTapTargetSize.padded,
                    visualDensity: VisualDensity.standard,
                  ),
                ),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: SingleChildScrollView(
                          key: const ValueKey<String>('editor-toolbar-tools'),
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              ..._selectionActions().map(_button),
                              if (scope != null &&
                                  controller.selectedStrokeIds.isNotEmpty)
                                IconButton(
                                    tooltip: 'Converter manuscrito',
                                    onPressed: scope.onConvert,
                                    icon: const Icon(
                                        Icons.text_snippet_outlined)),
                              if (desktop)
                                ...settings.arrange({
                                  'text': _textActions().map(_button).toList(),
                                  'image-select': [_button(imageActions[0])],
                                  'image-insert': [_button(imageActions[1])],
                                  'image-paste': [
                                    if (onPasteImage != null)
                                      _button(imageActions.last)
                                  ],
                                  'select': [_button(_lassoAction)],
                                  'draw': [
                                    _menu(
                                        'Ferramentas de desenho',
                                        Icons.draw_outlined,
                                        drawingActions,
                                        targetSize)
                                  ],
                                })
                              else
                                ...settings.arrange({
                                  'pen': [_button(drawingActions[0])],
                                  'highlighter': [_button(drawingActions[1])],
                                  'eraser': [_button(drawingActions[2])],
                                  'select': [_button(_lassoAction)],
                                  'favorites': [
                                    if (android)
                                      FavoritePens(
                                        controller: controller,
                                        store: favoritePenStore ??
                                            FavoritePenStore.shared,
                                      )
                                  ],
                                  'ink': [
                                    if (!settings.compact &&
                                        width >=
                                            (android ? 1000 : 850)) ...<Widget>[
                                      ..._colorButtons(targetSize),
                                      _widthSlider(),
                                    ] else
                                      IconButton(
                                        tooltip: 'Cor e espessura',
                                        onPressed: () =>
                                            _showInkSettings(context),
                                        icon: Icon(Icons.palette_outlined,
                                            color: controller.selectedColor),
                                      )
                                  ],
                                  'text': _textActions().map(_button).toList(),
                                  'images': [
                                    _menu(
                                        'Imagens',
                                        Icons.add_photo_alternate_outlined,
                                        imageActions,
                                        targetSize)
                                  ],
                                }),
                            ],
                          ),
                        ),
                      ),
                      SizedBox(
                        height: 28,
                        child: VerticalDivider(
                            width: 10, color: colors.outlineVariant),
                      ),
                      IconButton(
                        tooltip: 'Desfazer',
                        onPressed: controller.canUndo ? controller.undo : null,
                        icon: const Icon(Icons.undo),
                      ),
                      IconButton(
                        tooltip: 'Refazer',
                        onPressed: controller.canRedo ? controller.redo : null,
                        icon: const Icon(Icons.redo),
                      ),
                      _menu('Mais ferramentas', Icons.more_horiz, moreActions,
                          targetSize),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  _ToolbarAction get _lassoAction => _ToolbarAction(
        'Selecionar com laço',
        Icons.gesture,
        () => controller.selectTool(EditorTool.lasso),
        selected: controller.tool == EditorTool.lasso,
      );

  List<_ToolbarAction> _textActions() => <_ToolbarAction>[
        if (onFinishText != null)
          _ToolbarAction(
              'Concluir texto (Esc)', Icons.check_circle_outline, onFinishText),
        if (onDeleteText != null)
          _ToolbarAction(
              'Excluir texto atual', Icons.delete_outline, onDeleteText),
      ];

  List<_ToolbarAction> _imageActions() => <_ToolbarAction>[
        _ToolbarAction('Selecionar e mover imagens', Icons.image_outlined,
            () => controller.selectTool(EditorTool.image),
            selected: controller.tool == EditorTool.image),
        _ToolbarAction('Inserir imagem', Icons.add_photo_alternate_outlined,
            onInsertImage),
        if (onTakePhoto != null)
          _ToolbarAction(
              'Tirar foto', Icons.photo_camera_outlined, onTakePhoto),
        if (onPasteImage != null)
          _ToolbarAction('Colar imagem (Ctrl+V ou Ctrl+Shift+V durante texto)',
              Icons.content_paste_go_outlined, onPasteImage),
      ];

  List<_ToolbarAction> _drawingActions(BuildContext context) =>
      <_ToolbarAction>[
        _ToolbarAction(
            'Caneta: ${_penStyleName(controller.penStyle)}',
            _penStyleIcon(controller.penStyle),
            () => _showPenPicker(context, controller),
            selected: controller.tool == EditorTool.pen),
        _ToolbarAction('Marca-texto', Icons.border_color_outlined,
            () => controller.selectTool(EditorTool.highlighter),
            selected: controller.tool == EditorTool.highlighter),
        _ToolbarAction('Borracha', Icons.auto_fix_normal_outlined,
            () => controller.selectTool(EditorTool.eraser),
            selected: controller.tool == EditorTool.eraser),
        _ToolbarAction('Cor e espessura', Icons.palette_outlined,
            () => _showInkSettings(context)),
        _ToolbarAction(
            'Suavização: ${_stabilizationName(controller.stabilization)}',
            Icons.multiline_chart,
            () => _showStabilizationPicker(context, controller)),
        _ToolbarAction('Régua', Icons.square_foot, controller.toggleRuler,
            selected: controller.showRuler),
        _ToolbarAction(
            'Camada: ${controller.drawingLayer == -1 ? 'Fundo' : controller.drawingLayer == 0 ? 'Meio' : 'Frente'}',
            controller.drawingLayer == -1
                ? Icons.vertical_align_bottom
                : controller.drawingLayer == 0
                    ? Icons.vertical_align_center
                    : Icons.vertical_align_top, () {
          final int next = controller.drawingLayer + 1;
          controller.setDrawingLayer(next > 1 ? -1 : next);
        }),
      ];

  List<_ToolbarAction> _pageActions(BuildContext context) => <_ToolbarAction>[
        _ToolbarAction(
            controller.pdfBackground == null
                ? 'Modelo e cor do papel'
                : 'Esta página usa uma folha de PDF',
            Icons.description_outlined,
            controller.pdfBackground == null
                ? () => showPaperPickerSheet(context, controller)
                : null),
        _ToolbarAction(
            'Limpar página',
            Icons.delete_outline,
            controller.strokes.isEmpty &&
                    controller.textBlocks.isEmpty &&
                    controller.imageBlocks.isEmpty
                ? null
                : onClear),
      ];

  List<_ToolbarAction> _selectionActions() => <_ToolbarAction>[
        if (controller.hasSelection) ...<_ToolbarAction>[
          _ToolbarAction('Agrupar seleção', Icons.group_work_outlined,
              controller.groupSelection),
          _ToolbarAction('Desagrupar seleção', Icons.workspaces_outline,
              () => controller.groupSelection(ungroup: true)),
          _ToolbarAction('Excluir seleção', Icons.delete_sweep_outlined,
              controller.deleteSelection),
          _ToolbarAction(
              'Cancelar seleção', Icons.close, controller.clearSelection),
          _ToolbarAction('Copiar seleção', Icons.content_copy_outlined,
              controller.copySelection),
          _ToolbarAction('Diminuir seleção', Icons.zoom_in_map_outlined,
              () => controller.scaleSelection(0.85)),
          _ToolbarAction('Aumentar seleção', Icons.zoom_out_map_outlined,
              () => controller.scaleSelection(1.18)),
          _ToolbarAction('Girar seleção para a esquerda', Icons.rotate_left,
              () => controller.rotateSelection(-15)),
          _ToolbarAction('Girar seleção para a direita', Icons.rotate_right,
              () => controller.rotateSelection(15)),
          _ToolbarAction('Duplicar seleção', Icons.copy_all_outlined,
              controller.duplicateSelection),
        ],
        if (controller.tool == EditorTool.lasso && controller.canPasteSelection)
          _ToolbarAction('Colar seleção nesta página',
              Icons.content_paste_outlined, controller.pasteSelection),
        if (controller.hasSelectedImage) ...<_ToolbarAction>[
          _ToolbarAction('Excluir imagem (Delete)', Icons.delete_outline,
              controller.deleteSelectedImage),
          _ToolbarAction('Cancelar seleção da imagem', Icons.close,
              controller.clearSelection),
          if (onCropImage != null)
            _ToolbarAction('Recortar imagem', Icons.crop, onCropImage),
          _ToolbarAction('Diminuir imagem', Icons.zoom_in_map_outlined,
              () => controller.scaleSelectedImage(0.85)),
          _ToolbarAction('Aumentar imagem', Icons.zoom_out_map_outlined,
              () => controller.scaleSelectedImage(1.18)),
          _ToolbarAction('Girar imagem para a esquerda', Icons.rotate_left,
              () => controller.rotateSelectedImage(-15)),
          _ToolbarAction('Girar imagem para a direita', Icons.rotate_right,
              () => controller.rotateSelectedImage(15)),
          _ToolbarAction('Duplicar imagem', Icons.content_copy_outlined,
              controller.duplicateSelectedImage),
        ],
      ];

  Widget _button(_ToolbarAction action) => action.selected != null
      ? _ToolButton(
          tooltip: action.label,
          icon: action.icon,
          selected: action.selected!,
          onPressed: action.onPressed!)
      : IconButton(
          tooltip: action.label,
          icon: Icon(action.icon),
          onPressed: action.onPressed);

  Widget _menu(String tooltip, IconData icon, List<_ToolbarAction> actions,
          double targetSize) =>
      PopupMenuButton<_ToolbarAction>(
        tooltip: tooltip,
        icon: Icon(icon, size: targetSize == 40 ? 20 : 24),
        padding: EdgeInsets.all((targetSize - 24) / 2),
        constraints: const BoxConstraints(minWidth: 230, maxWidth: 340),
        onSelected: (_ToolbarAction action) => action.onPressed?.call(),
        itemBuilder: (BuildContext context) => actions
            .map(
              (_ToolbarAction action) => PopupMenuItem<_ToolbarAction>(
                value: action,
                enabled: action.onPressed != null,
                child: Row(children: <Widget>[
                  Icon(action.icon, size: 22),
                  const SizedBox(width: 12),
                  Expanded(child: Text(action.label)),
                  if (action.selected == true)
                    const Icon(Icons.check, size: 18),
                ]),
              ),
            )
            .toList(),
      );

  List<Widget> _colorButtons(double targetSize) => _colors
      .map((Color color) => _ColorButton(
            color: color,
            selected: controller.selectedColor == color,
            targetSize: targetSize,
            tooltip: controller.hasSelection
                ? 'Mudar cor da seleção'
                : 'Cor da caneta',
            onPressed: () => controller.hasSelection
                ? controller.recolorSelection(color)
                : controller.selectColor(color),
          ))
      .toList();

  Widget _widthSlider() {
    final bool eraserSelected = controller.tool == EditorTool.eraser;
    return Tooltip(
      message: eraserSelected ? 'Tamanho da borracha' : 'Espessura da caneta',
      child: SizedBox(
        width: 138,
        child: Row(
          children: <Widget>[
            Icon(
              eraserSelected ? Icons.radio_button_unchecked : Icons.line_weight,
              size: 18,
            ),
            Expanded(
              child: Slider(
                min: eraserSelected ? 6 : 1.2,
                max: eraserSelected ? 48 : 12,
                value: eraserSelected
                    ? controller.eraserRadius
                    : controller.penWidth,
                label: eraserSelected
                    ? '${controller.eraserRadius.round()} px'
                    : controller.penWidth.toStringAsFixed(1),
                onChanged: eraserSelected
                    ? controller.setEraserRadius
                    : controller.setPenWidth,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showInkSettings(BuildContext context) => showDialog<void>(
        context: context,
        builder: (BuildContext context) => AlertDialog(
          title: const Text('Cor e espessura'),
          content: ListenableBuilder(
            listenable: controller,
            builder: (BuildContext context, Widget? child) => Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Wrap(children: _colorButtons(48)),
                const SizedBox(height: 12),
                _widthSlider(),
              ],
            ),
          ),
          actions: <Widget>[
            TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Concluir')),
          ],
        ),
      );

  Future<void> _showPenPicker(BuildContext context, InkController controller) =>
      showPenSettingsSheet(context, controller, favorites: favoritePenStore);

  Future<void> _showStabilizationPicker(
    BuildContext context,
    InkController controller,
  ) async {
    final StrokeStabilization? selected =
        await showModalBottomSheet<StrokeStabilization>(
      context: context,
      showDragHandle: true,
      builder: (BuildContext context) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const ListTile(
                title: Text(
                  'Suavização do traço',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: Text(
                  'Níveis maiores removem mais tremores da escrita.',
                ),
              ),
              for (final StrokeStabilization level
                  in StrokeStabilization.values)
                ListTile(
                  leading: Icon(_stabilizationIcon(level)),
                  title: Text(_stabilizationName(level)),
                  subtitle: Text(_stabilizationDescription(level)),
                  selected: controller.stabilization == level,
                  trailing: controller.stabilization == level
                      ? const Icon(Icons.check)
                      : null,
                  onTap: () => Navigator.of(context).pop(level),
                ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
    if (selected != null) controller.setStrokeStabilization(selected);
  }

  String _stabilizationName(StrokeStabilization level) => switch (level) {
        StrokeStabilization.off => 'Desligada',
        StrokeStabilization.light => 'Leve',
        StrokeStabilization.medium => 'Média',
        StrokeStabilization.strong => 'Forte',
      };

  String _stabilizationDescription(StrokeStabilization level) =>
      switch (level) {
        StrokeStabilization.off => 'Mantém exatamente o movimento da ponta.',
        StrokeStabilization.light => 'Corrige pequenos tremores.',
        StrokeStabilization.medium => 'Equilíbrio para escrita comum.',
        StrokeStabilization.strong => 'Traço mais estável e arredondado.',
      };

  IconData _stabilizationIcon(StrokeStabilization level) => switch (level) {
        StrokeStabilization.off => Icons.show_chart,
        StrokeStabilization.light => Icons.ssid_chart,
        StrokeStabilization.medium => Icons.multiline_chart,
        StrokeStabilization.strong => Icons.waves,
      };

  String _penStyleName(InkStrokeStyle style) => switch (style) {
        InkStrokeStyle.ballpoint => 'Esferográfica',
        InkStrokeStyle.fountain => 'Caneta-tinteiro',
        InkStrokeStyle.brush => 'Pincel',
        InkStrokeStyle.pencil => 'Lápis',
        InkStrokeStyle.marker => 'Marcador',
        InkStrokeStyle.highlighter => 'Marca-texto',
        InkStrokeStyle.laser => 'Ponteiro laser',
      };

  IconData _penStyleIcon(InkStrokeStyle style) => switch (style) {
        InkStrokeStyle.ballpoint => Icons.edit_outlined,
        InkStrokeStyle.fountain => Icons.history_edu_outlined,
        InkStrokeStyle.brush => Icons.brush,
        InkStrokeStyle.pencil => Icons.create_outlined,
        InkStrokeStyle.marker => Icons.brush_outlined,
        InkStrokeStyle.highlighter => Icons.border_color_outlined,
        InkStrokeStyle.laser => Icons.auto_awesome,
      };
}

class _ToolButton extends StatelessWidget {
  const _ToolButton({
    required this.tooltip,
    required this.icon,
    required this.selected,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton.filledTonal(
      tooltip: tooltip,
      isSelected: selected,
      onPressed: onPressed,
      icon: Icon(icon),
      selectedIcon: Icon(icon, color: Theme.of(context).colorScheme.primary),
    );
  }
}

class _ColorButton extends StatelessWidget {
  const _ColorButton({
    required this.color,
    required this.selected,
    required this.tooltip,
    required this.onPressed,
    required this.targetSize,
  });

  final Color color;
  final bool selected;
  final String tooltip;
  final VoidCallback onPressed;
  final double targetSize;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onPressed,
        customBorder: const CircleBorder(),
        child: SizedBox.square(
          dimension: targetSize,
          child: Center(
              child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: Border.all(
                color: selected
                    ? Theme.of(context).colorScheme.primary
                    : Colors.transparent,
                width: 3,
              ),
            ),
          )),
        ),
      ),
    );
  }
}

class _ToolbarAction {
  const _ToolbarAction(this.label, this.icon, this.onPressed, {this.selected});

  final String label;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool? selected;
}
