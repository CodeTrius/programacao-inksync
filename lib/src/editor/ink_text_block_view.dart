import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../model/ink_document.dart';
import 'ink_canvas.dart';
import 'windows_spell_check_service.dart';

SpellCheckConfiguration inkSyncSpellCheckConfiguration(
    WindowsSpellCheckService windowsService) {
  if (kIsWeb) return const SpellCheckConfiguration.disabled();
  return switch (defaultTargetPlatform) {
    TargetPlatform.android ||
    TargetPlatform.iOS =>
      const SpellCheckConfiguration(),
    TargetPlatform.windows => SpellCheckConfiguration(
        spellCheckService: windowsService,
      ),
    _ => const SpellCheckConfiguration.disabled(),
  };
}

class InkTextBlockView extends StatefulWidget {
  const InkTextBlockView({
    required this.block,
    required this.editing,
    required this.interactive,
    required this.alignedToPaper,
    this.paper = const PaperAppearance(),
    required this.controller,
    required this.focusNode,
    required this.onTap,
    required this.onChanged,
    this.onTapPosition,
    this.selected = false,
    this.onMoveStart,
    this.onMoveUpdate,
    this.onMoveEnd,
    this.onMoveCancel,
    super.key,
  });

  final InkTextBlock block;
  final bool editing;
  final bool interactive;
  final bool alignedToPaper;
  final PaperAppearance paper;
  final TextEditingController controller;
  final FocusNode focusNode;
  final VoidCallback onTap;
  final ValueChanged<String> onChanged;
  final ValueChanged<Offset>? onTapPosition;
  final bool selected;
  final VoidCallback? onMoveStart;
  final ValueChanged<Offset>? onMoveUpdate;
  final VoidCallback? onMoveEnd;
  final VoidCallback? onMoveCancel;

  @override
  State<InkTextBlockView> createState() => _InkTextBlockViewState();
}

class _InkTextBlockViewState extends State<InkTextBlockView> {
  final WindowsSpellCheckService _spellCheck = WindowsSpellCheckService();

  @override
  void didUpdateWidget(covariant InkTextBlockView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.editing || widget.block.id != oldWidget.block.id) {
      _spellCheck.cancel();
    } else {
      _spellCheck.updateText(widget.block.text);
    }
  }

  @override
  void dispose() {
    _spellCheck.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
          child: MediaQuery.withNoTextScaling(
        // Canvas text uses page coordinates, like the ink and PDF export.
        // Page zoom scales it; toolbar text still follows accessibility settings.
        child: _buildContent(context),
      ));

  Widget _buildContent(BuildContext context) {
    final InkTextBlock block = widget.block;
    final bool alignedToPaper = widget.alignedToPaper;
    final bool editing = widget.editing;
    final bool selected = widget.selected;
    final bool interactive = widget.interactive;
    final double lineHeight = inkTypedTextLineHeight(
        alignedToPaper, block.fontSize,
        paper: widget.paper);
    final TextStyle textStyle = TextStyle(
      fontFamily: block.fontFamily,
      fontSize: block.fontSize,
      height: lineHeight,
      letterSpacing: 0,
      wordSpacing: 0,
      color: block.color,
      fontWeight: block.bold ? FontWeight.bold : FontWeight.normal,
      fontStyle: block.italic ? FontStyle.italic : FontStyle.normal,
    );
    final StrutStyle strutStyle = StrutStyle(
      fontFamily: block.fontFamily,
      fontSize: block.fontSize,
      height: lineHeight,
      fontWeight: block.bold ? FontWeight.bold : FontWeight.normal,
      fontStyle: block.italic ? FontStyle.italic : FontStyle.normal,
      forceStrutHeight: alignedToPaper,
    );
    final Color selectionColor = Theme.of(context).colorScheme.primary;
    final BoxDecoration decoration = BoxDecoration(
      color: block.backgroundColor ??
          (editing && !alignedToPaper
              ? Colors.white.withAlpha(225)
              : Colors.transparent),
      border: Border.all(
        color: block.hasBorder
            ? block.color.withAlpha(180)
            : editing || selected
                ? selectionColor.withAlpha(150)
                : Colors.transparent,
        width: block.hasBorder || editing || selected ? 2 : 0,
      ),
      borderRadius: BorderRadius.circular(5),
    );

    if (!editing) {
      final Widget text = ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: alignedToPaper ? widget.paper.spacing : 48,
        ),
        child: DecoratedBox(
          decoration: decoration,
          child: Text(
            block.text,
            style: textStyle,
            strutStyle: strutStyle,
            textAlign: block.textAlign,
          ),
        ),
      );
      return IgnorePointer(
        ignoring: !interactive,
        child: MouseRegion(
          cursor:
              interactive ? SystemMouseCursors.grab : SystemMouseCursors.basic,
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: widget.onTapPosition == null ? widget.onTap : null,
            onTapUp: widget.onTapPosition == null
                ? null
                : (TapUpDetails details) =>
                    widget.onTapPosition!(details.localPosition),
            onPanStart: widget.onMoveStart == null
                ? null
                : (_) => widget.onMoveStart!(),
            onPanUpdate: widget.onMoveUpdate == null
                ? null
                : (DragUpdateDetails details) =>
                    widget.onMoveUpdate!(details.delta),
            onPanEnd:
                widget.onMoveEnd == null ? null : (_) => widget.onMoveEnd!(),
            onPanCancel: widget.onMoveCancel,
            child: text,
          ),
        ),
      );
    }

    return DecoratedBox(
      decoration: decoration,
      child: TextField(
        controller: widget.controller,
        focusNode: widget.focusNode,
        minLines: 1,
        maxLines: null,
        keyboardType: TextInputType.multiline,
        autocorrect: true,
        enableSuggestions: true,
        spellCheckConfiguration: inkSyncSpellCheckConfiguration(_spellCheck),
        textAlign: block.textAlign,
        style: textStyle,
        strutStyle: strutStyle,
        decoration: InputDecoration(
          border: InputBorder.none,
          isDense: true,
          hintText: 'Digite aqui…',
          hintStyle: const TextStyle(fontSize: 14),
          hintMaxLines: 1,
          contentPadding: EdgeInsets.zero,
        ),
        onChanged: (text) {
          if (text.isEmpty) _spellCheck.cancel();
          widget.onChanged(text);
        },
      ),
    );
  }
}
