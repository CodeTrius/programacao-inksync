import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';

import '../model/ink_document.dart';
import '../model/favorite_pen.dart';
import '../model/workspace_record.dart';
import 'ink_canvas.dart';
import 'input_options.dart';

enum EditorTool {
  pen,
  highlighter,
  laser,
  shape,
  eraser,
  lasso,
  image,
  text,
  hand
}

enum StrokeStabilization { off, light, medium, strong }

enum HandwritingConversionResult { applied, selectionChanged, noSpace }

const Object _textBackgroundUnchanged = Object();

class InkController extends ChangeNotifier {
  bool allowMouseDrawing = false;
  InputOptions? inputOptions;
  PenResponse? previewPenResponse;
  PenResponse? penResponseOverride;
  PenResponse get effectivePenResponse =>
      previewPenResponse ??
      penResponseOverride ??
      (inputOptions?.calibrated == true
          ? inputOptions!.pen
          : PenResponse(smoothing: stabilization.index));
  Color get drawingColor {
    final opacity = (isDrawing ? _strokeResponse : null)?.opacity ??
        effectivePenResponse.opacity;
    return selectedColor.withValues(
        alpha: (tool == EditorTool.highlighter ? 90 / 255 : selectedColor.a) *
            opacity);
  }

  void setPenResponse(PenResponse response) {
    penResponseOverride = response;
    stabilization = StrokeStabilization.values[response.smoothing];
    notifyListeners();
  }

  PenResponse? _strokeResponse;
  List<AlignmentGuide> alignmentGuides = [];
  Offset _imageDragDelta = Offset.zero;
  Iterable<Rect> _alignmentObjects(String exclude) sync* {
    for (final b in visibleImageBlocks) {
      if (b.id != exclude) yield b.bounds;
    }
    for (final b in visibleTextBlocks) {
      if (b.id != exclude) {
        yield inkTextBlockBounds(b,
            alignedToPaper:
                pdfBackground == null && paperAlignsTypedText(paperStyle),
            paper: paper);
      }
    }
  }

  Rect _align(Rect bounds, String exclude, {bool verticalSnap = true}) {
    final options = inputOptions;
    if (options == null || !options.guides) {
      alignmentGuides = [];
      return bounds;
    }
    final aligned = alignObject(bounds, canvasSize, _alignmentObjects(exclude),
        snap: options.snap, verticalSnap: verticalSnap);
    alignmentGuides = aligned.guides;
    return aligned.rect;
  }

  static const int _shapeHoldMicros = 380000;
  static const double _shapeMotionThreshold = 12;

  final List<InkStroke> _strokes = <InkStroke>[];
  final List<InkStroke> _laserStrokes = <InkStroke>[];
  final List<_InkState> _undoHistory = <_InkState>[];
  final List<_InkState> _redoHistory = <_InkState>[];

  List<InkPoint>? _draftPoints;
  List<InkPoint>? _rawDraftPoints;
  List<InkPoint>? _recognizedDraftPoints;
  List<Offset>? _lassoPoints;
  List<InkStroke>? _gestureStart;
  Set<String>? _selectionAtGestureStart;
  Set<String>? _textSelectionAtGestureStart;
  Set<String>? _imageSelectionAtGestureStart;
  final Set<String> _selectedStrokeIds = <String>{};
  final Set<String> _selectedTextBlockIds = <String>{};
  final Set<String> _selectedImageBlockIds = <String>{};
  List<InkTextBlock>? _gestureTextBlocksStart;
  List<InkImageBlock>? _gestureImageBlocksStart;
  final List<InkImageBlock> _imageBlocks = <InkImageBlock>[];
  String? _selectedImageId;
  List<InkImageBlock>? _imageTransformStart;
  bool _imageTransformChanged = false;
  List<InkTextBlock>? _textTransformStart;
  bool _textTransformChanged = false;
  Offset? _selectionDragStart;
  bool _gestureChanged = false;
  int _strokeSequence = 0;
  int _contentRevision = 0;
  PaperStyle _paperStyle = PaperStyle.ruled;
  int _paperColorValue = defaultPaperColorValue;
  PaperAppearance _paper = const PaperAppearance();
  PaperAppearance get paper => _paper;
  PdfPageBackground? _pdfBackground;
  final List<InkTextBlock> _textBlocks = <InkTextBlock>[];
  int _textSequence = 0;
  int _imageSequence = 0;
  Size _canvasSize = const Size(defaultPageWidth, defaultPageHeight);
  bool _leftCanvas = false;
  bool _gestureUsesStylusEraser = false;
  Offset? _shapeMotionAnchor;
  Timer? _shapeHoldTimer;

  bool showRuler = false;
  Offset rulerPosition = const Offset(300, 300);
  double rulerAngle = 0.0;

  EditorTool tool = EditorTool.pen;
  Color selectedColor = const Color(0xFF202124);
  double penWidth = 3.2;
  int drawingLayer = 0;
  String activeLayerId = 'default';
  Set<String> _hiddenLayers = {}, _lockedLayers = {};
  final Map<String, String> _copiedGroups = {};
  bool get canCreateObjects => layerEditable(activeLayerId);
  bool layerVisible(String id) => !_hiddenLayers.contains(id);
  bool layerEditable(String id) =>
      layerVisible(id) && !_lockedLayers.contains(id);
  List<InkTextBlock> get visibleTextBlocks =>
      _textBlocks.where((b) => layerVisible(b.layerId)).toList();
  List<InkImageBlock> get visibleImageBlocks =>
      _imageBlocks.where((b) => layerVisible(b.layerId)).toList();
  Set<String> get selectedObjectIds => {
        ..._selectedStrokeIds,
        ..._selectedTextBlockIds,
        ..._selectedImageBlockIds
      };

  void configureLayers(
      {required Set<String> hidden, required Set<String> locked}) {
    if (setEquals(_hiddenLayers, hidden) && setEquals(_lockedLayers, locked)) {
      return;
    }
    _hiddenLayers = Set.of(hidden);
    _lockedLayers = Set.of(locked);
    _selectedStrokeIds.removeWhere(
        (id) => _strokes.any((s) => s.id == id && !layerEditable(s.layerId)));
    _selectedTextBlockIds.removeWhere((id) =>
        _textBlocks.any((b) => b.id == id && !layerEditable(b.layerId)));
    _selectedImageBlockIds.removeWhere((id) =>
        _imageBlocks.any((b) => b.id == id && !layerEditable(b.layerId)));
    if (selectedImage != null && !layerEditable(selectedImage!.layerId)) {
      _selectedImageId = null;
    }
    _expandSelectedGroups();
    notifyListeners();
  }

  void chooseLayer(String id) {
    activeLayerId = id;
    notifyListeners();
  }

  void groupSelection({bool ungroup = false}) {
    if (!hasSelection || isDrawing) return;
    final before = _snapshot();
    final String? group = ungroup ? null : WorkspaceRecord.newId('group');
    for (int i = 0; i < _strokes.length; i++) {
      final s = _strokes[i];
      if (_selectedStrokeIds.contains(s.id)) {
        _strokes[i] = InkStroke(
            id: s.id,
            colorValue: s.colorValue,
            width: s.width,
            points: s.points,
            style: s.style,
            brush: s.brush,
            zIndex: s.zIndex,
            layerId: s.layerId,
            groupId: group);
      }
    }
    for (int i = 0; i < _textBlocks.length; i++) {
      if (_selectedTextBlockIds.contains(_textBlocks[i].id)) {
        _textBlocks[i] = _textBlocks[i].copyWith(groupId: group);
      }
    }
    for (int i = 0; i < _imageBlocks.length; i++) {
      if (_selectedImageBlockIds.contains(_imageBlocks[i].id)) {
        _imageBlocks[i] = _imageBlocks[i].copyWith(groupId: group);
      }
    }
    _recordSelectionEdit(before);
  }

  void moveSelectionToLayer(String layerId) {
    if (!hasSelection || isDrawing || !layerEditable(layerId)) return;
    final before = _snapshot();
    for (int i = 0; i < _strokes.length; i++) {
      final s = _strokes[i];
      if (_selectedStrokeIds.contains(s.id)) {
        _strokes[i] = InkStroke(
            id: s.id,
            colorValue: s.colorValue,
            width: s.width,
            points: s.points,
            style: s.style,
            brush: s.brush,
            zIndex: s.zIndex,
            layerId: layerId,
            groupId: s.groupId);
      }
    }
    for (int i = 0; i < _textBlocks.length; i++) {
      if (_selectedTextBlockIds.contains(_textBlocks[i].id)) {
        _textBlocks[i] = _textBlocks[i].copyWith(layerId: layerId);
      }
    }
    for (int i = 0; i < _imageBlocks.length; i++) {
      if (_selectedImageBlockIds.contains(_imageBlocks[i].id)) {
        _imageBlocks[i] = _imageBlocks[i].copyWith(layerId: layerId);
      }
    }
    _recordSelectionEdit(before);
  }

  String? _copyGroup(String? group) => group == null
      ? null
      : _copiedGroups.putIfAbsent(group, () => WorkspaceRecord.newId('group'));
  double eraserRadius = 18;
  InkStrokeStyle penStyle = InkStrokeStyle.ballpoint;
  StrokeStabilization stabilization = StrokeStabilization.medium;
  StrokeStabilization get _effectiveStabilization => _strokeResponse == null
      ? stabilization
      : StrokeStabilization.values[_strokeResponse!.smoothing];
  bool get shapeRecognitionEnabled => tool == EditorTool.shape;

  List<InkStroke> get strokes => List<InkStroke>.unmodifiable(_strokes);
  List<InkStroke> get laserStrokes =>
      List<InkStroke>.unmodifiable(_laserStrokes);
  List<InkPoint> get draftPoints => List<InkPoint>.unmodifiable(
        _recognizedDraftPoints ?? _draftPoints ?? const <InkPoint>[],
      );
  bool get hasLiveDraft => _draftPoints != null;

  InkCanvasPainter livePainterForLayer(int layer) {
    final highlighter = tool == EditorTool.highlighter;
    final visible = (highlighter ? -1 : drawingLayer) == layer;
    return InkCanvasPainter(
        strokes: const [],
        draftPoints: visible ? draftPoints : const [],
        draftColor: drawingColor,
        draftWidth: highlighter ? penWidth * 4.5 : penWidth,
        draftStyle: highlighter ? InkStrokeStyle.highlighter : penStyle,
        draftBrush: (_strokeResponse ?? effectivePenResponse).brush,
        paintPaper: false);
  }

  List<Offset> get lassoPoints =>
      List<Offset>.unmodifiable(_lassoPoints ?? const <Offset>[]);
  Set<String> get selectedStrokeIds =>
      Set<String>.unmodifiable(_selectedStrokeIds);
  Set<String> get selectedTextBlockIds =>
      Set<String>.unmodifiable(_selectedTextBlockIds);
  Set<String> get selectedImageBlockIds =>
      Set<String>.unmodifiable(_selectedImageBlockIds);
  bool get hasSelection =>
      _selectedStrokeIds.isNotEmpty ||
      _selectedTextBlockIds.isNotEmpty ||
      _selectedImageBlockIds.isNotEmpty;
  bool get canPasteSelection => _InkSelectionClipboard.payload != null;
  Rect? get selectionBounds => _calculateSelectionBounds();
  bool get canUndo =>
      _undoHistory.isNotEmpty && _historyAllowed(_undoHistory.last);
  bool get canRedo =>
      _redoHistory.isNotEmpty && _historyAllowed(_redoHistory.last);

  bool _historyAllowed(_InkState state) {
    if (_hiddenLayers.isEmpty && _lockedLayers.isEmpty) return true;
    return _hasSameStrokeContent(
            _strokes.where((s) => !layerEditable(s.layerId)).toList(),
            state.strokes.where((s) => !layerEditable(s.layerId)).toList()) &&
        _hasSameTextBlockContent(
            _textBlocks.where((s) => !layerEditable(s.layerId)).toList(),
            state.textBlocks
                .where((s) => !layerEditable(s.layerId))
                .toList()) &&
        _hasSameImageBlockContent(
            _imageBlocks.where((s) => !layerEditable(s.layerId)).toList(),
            state.imageBlocks.where((s) => !layerEditable(s.layerId)).toList());
  }

  bool get isDrawing =>
      _gestureStart != null ||
      _imageTransformStart != null ||
      _textTransformStart != null;
  List<InkStroke> get backgroundStrokes =>
      _strokes.where((s) => s.zIndex == -1 && layerVisible(s.layerId)).toList();
  List<InkStroke> get normalStrokes =>
      _strokes.where((s) => s.zIndex == 0 && layerVisible(s.layerId)).toList();
  List<InkStroke> get foregroundStrokes =>
      _strokes.where((s) => s.zIndex == 1 && layerVisible(s.layerId)).toList();
  int get contentRevision => _contentRevision;
  Size get canvasSize => _canvasSize;
  bool _disposed = false;
  bool get isDisposed => _disposed;
  PaperStyle get paperStyle => _paperStyle;
  int get paperColorValue => _paperColorValue;
  Color get paperColor => Color(_paperColorValue);
  PdfPageBackground? get pdfBackground => _pdfBackground;
  List<InkTextBlock> get textBlocks =>
      List<InkTextBlock>.unmodifiable(_textBlocks);
  List<InkImageBlock> get imageBlocks =>
      List<InkImageBlock>.unmodifiable(_imageBlocks);
  String? get selectedImageId => _selectedImageId;
  InkImageBlock? get selectedImage {
    final String? id = _selectedImageId;
    if (id == null) return null;
    for (final InkImageBlock block in _imageBlocks) {
      if (block.id == id) return block;
    }
    return null;
  }

  bool get hasSelectedImage => selectedImage != null;
  String get plainText =>
      _textBlocks.map((InkTextBlock block) => block.text).join('\n');

  void load(
    List<InkStroke> strokes, {
    PaperStyle paperStyle = PaperStyle.ruled,
    int paperColorValue = defaultPaperColorValue,
    PaperAppearance paper = const PaperAppearance(),
    PdfPageBackground? pdfBackground,
    String plainText = '',
    List<InkTextBlock> textBlocks = const <InkTextBlock>[],
    List<InkImageBlock> imageBlocks = const <InkImageBlock>[],
    Size canvasSize = const Size(defaultPageWidth, defaultPageHeight),
  }) {
    _shapeHoldTimer?.cancel();
    final List<InkTextBlock> nextTextBlocks =
        textBlocks.isEmpty && plainText.isNotEmpty
            ? <InkTextBlock>[
                InkTextBlock(
                  id: 'text-legacy',
                  text: plainText,
                  dx: 72,
                  dy: 72,
                  width: 560,
                ),
              ]
            : textBlocks;
    if (!_hasSameStrokeContent(_strokes, strokes) ||
        _paperStyle != paperStyle ||
        _paperColorValue != paperColorValue ||
        _paper != paper ||
        _pdfBackground != pdfBackground ||
        !_hasSameTextBlockContent(_textBlocks, nextTextBlocks) ||
        !_hasSameImageBlockContent(_imageBlocks, imageBlocks)) {
      _strokes
        ..clear()
        ..addAll(strokes);
      _paperStyle = paperStyle;
      _paperColorValue = paperColorValue;
      _paper = paper;
      _pdfBackground = pdfBackground;
      _textBlocks
        ..clear()
        ..addAll(nextTextBlocks);
      _imageBlocks
        ..clear()
        ..addAll(imageBlocks);
      _undoHistory.clear();
      _redoHistory.clear();
      _selectedStrokeIds.clear();
      _selectedTextBlockIds.clear();
      _selectedImageBlockIds.clear();
      _selectedImageId = null;
    }
    _draftPoints = null;
    _rawDraftPoints = null;
    _recognizedDraftPoints = null;
    _lassoPoints = null;
    _gestureStart = null;
    _selectionAtGestureStart = null;
    _textSelectionAtGestureStart = null;
    _imageSelectionAtGestureStart = null;
    _gestureTextBlocksStart = null;
    _gestureImageBlocksStart = null;
    _selectionDragStart = null;
    _gestureChanged = false;
    _imageTransformStart = null;
    _imageTransformChanged = false;
    _textTransformStart = null;
    _textTransformChanged = false;
    _canvasSize = canvasSize;
    _leftCanvas = false;
    _gestureUsesStylusEraser = false;
    _shapeMotionAnchor = null;
    notifyListeners();
  }

  void setPaperStyle(PaperStyle style) {
    _setPaper(paperStyle: style);
  }

  void setPaperColor(Color color) {
    _setPaper(paperColorValue: color.toARGB32());
  }

  void setPaperAppearance(
      PaperStyle style, Color color, PaperAppearance paper) {
    _setPaper(
        paperStyle: style, paperColorValue: color.toARGB32(), paper: paper);
  }

  void _setPaper({
    PaperStyle? paperStyle,
    int? paperColorValue,
    PaperAppearance? paper,
  }) {
    final PaperStyle nextStyle = paperStyle ?? _paperStyle;
    final int nextColor = paperColorValue ?? _paperColorValue;
    final nextPaper = paper ?? _paper;
    if (nextStyle == _paperStyle &&
        nextColor == _paperColorValue &&
        nextPaper == _paper) {
      return;
    }
    _undoHistory.add(_snapshot());
    _redoHistory.clear();
    _paperStyle = nextStyle;
    _paperColorValue = nextColor;
    _paper = nextPaper;
    _contentRevision++;
    notifyListeners();
  }

  void selectTool(EditorTool next) {
    if (tool == next) return;
    tool = next;
    if (next != EditorTool.shape) {
      _shapeHoldTimer?.cancel();
      _recognizedDraftPoints = null;
    }
    if (next != EditorTool.lasso) {
      _selectedStrokeIds.clear();
      _selectedTextBlockIds.clear();
      _selectedImageBlockIds.clear();
      _lassoPoints = null;
      _selectionDragStart = null;
    }
    if (next != EditorTool.image) {
      _selectedImageId = null;
      _imageTransformStart = null;
      _imageTransformChanged = false;
    }
    if (next != EditorTool.text) {
      cancelTextBlockTransform();
    }
    notifyListeners();
  }

  void selectColor(Color color) {
    selectedColor = color;
    if (tool == EditorTool.eraser ||
        tool == EditorTool.lasso ||
        tool == EditorTool.image ||
        tool == EditorTool.text ||
        tool == EditorTool.hand) {
      tool = EditorTool.pen;
      _selectedStrokeIds.clear();
      _selectedTextBlockIds.clear();
      _selectedImageBlockIds.clear();
      _lassoPoints = null;
      _selectionDragStart = null;
    }
    notifyListeners();
  }

  void setPenWidth(double width) {
    penWidth = width;
    notifyListeners();
  }

  bool usesFavoritePen(FavoritePen pen) =>
      tool ==
          (pen.style == InkStrokeStyle.highlighter
              ? EditorTool.highlighter
              : EditorTool.pen) &&
      (pen.style == InkStrokeStyle.highlighter || penStyle == pen.style) &&
      selectedColor == pen.color &&
      (penWidth - pen.width).abs() < 0.001 &&
      (pen.response == null || effectivePenResponse == pen.response);

  void useFavoritePen(FavoritePen pen) {
    if (!pen.isValid) return;
    selectImage(null, switchTool: false);
    selectedColor = pen.color;
    penWidth = pen.width;
    penResponseOverride = pen.response;
    if (pen.response != null) {
      stabilization = StrokeStabilization.values[pen.response!.smoothing];
    }
    final EditorTool next = pen.style == InkStrokeStyle.highlighter
        ? EditorTool.highlighter
        : EditorTool.pen;
    if (next == EditorTool.pen) penStyle = pen.style;
    if (tool == next) {
      notifyListeners();
    } else {
      // Clear selection/transform state without recoloring existing content.
      selectTool(next);
    }
  }

  void toggleRuler() {
    showRuler = !showRuler;
    notifyListeners();
  }

  void transformRuler(Offset delta, double absoluteAngle) {
    if (!showRuler) return;
    rulerPosition += delta;
    rulerAngle = absoluteAngle;
    notifyListeners();
  }

  void setPenStyle(InkStrokeStyle style) {
    if (style == InkStrokeStyle.highlighter || penStyle == style) return;
    penStyle = style;
    penWidth = switch (style) {
      InkStrokeStyle.ballpoint => 2.4,
      InkStrokeStyle.fountain => 4.8,
      InkStrokeStyle.brush => 6,
      InkStrokeStyle.pencil => 3.8,
      InkStrokeStyle.marker => 11,
      InkStrokeStyle.highlighter => penWidth,
      InkStrokeStyle.laser => penWidth,
    };
    notifyListeners();
  }

  void setDrawingLayer(int layer) {
    drawingLayer = layer;
    notifyListeners();
  }

  void setStrokeStabilization(StrokeStabilization next) {
    if (stabilization == next &&
        (inputOptions?.calibrated != true ||
            inputOptions!.pen.smoothing == next.index)) {
      return;
    }
    stabilization = next;
    if (penResponseOverride != null) {
      penResponseOverride =
          penResponseOverride!.copyWith(smoothing: next.index);
    }
    final options = inputOptions;
    if (options?.calibrated == true) {
      final old = options!.pen;
      unawaited(options
          .update(
              pen: PenResponse(
                  brush: old.brush,
                  opacity: old.opacity,
                  sensitivity: old.sensitivity,
                  minimum: old.minimum,
                  maximum: old.maximum,
                  smoothing: next.index))
          .catchError((Object _) {}));
    }
    notifyListeners();
  }

  void setEraserRadius(double radius) {
    final double next = radius.clamp(6, 48).toDouble();
    if (eraserRadius == next) return;
    eraserRadius = next;
    notifyListeners();
  }

  void setShapeRecognitionEnabled(bool enabled) {
    if (enabled) {
      selectTool(EditorTool.shape);
    } else if (tool == EditorTool.shape) {
      selectTool(EditorTool.pen);
    }
  }

  void toggleShapeRecognition() {
    setShapeRecognitionEnabled(!shapeRecognitionEnabled);
  }

  void setPlainText(String text) {
    if (!canCreateObjects ||
        _textBlocks.any((b) => !layerEditable(b.layerId))) {
      return;
    }
    if (plainText == text && _textBlocks.length <= 1) return;
    _undoHistory.add(_snapshot());
    _redoHistory.clear();
    _textBlocks
      ..clear()
      ..add(
        InkTextBlock(
          id: 'text-legacy',
          layerId: activeLayerId,
          text: text,
          dx: 72,
          dy: 72,
          width: 560,
        ),
      );
    _contentRevision++;
    notifyListeners();
  }

  InkTextBlock addTextBlock(
    Offset position, {
    required double pageWidth,
    double? preferredWidth,
  }) {
    if (!canCreateObjects) {
      throw StateError('A camada está bloqueada ou oculta.');
    }
    final double available = pageWidth - position.dx - 24;
    final double maximumWidth = math.max(120, available);
    final double width =
        (preferredWidth ?? maximumWidth).clamp(120, maximumWidth).toDouble();
    final InkTextBlock block = InkTextBlock(
      layerId: activeLayerId,
      id: 'text-${DateTime.now().microsecondsSinceEpoch}-${_textSequence++}',
      text: '',
      dx: position.dx.clamp(24, pageWidth - 120).toDouble(),
      dy: position.dy < 24 ? 24 : position.dy,
      width: width,
    );
    _undoHistory.add(_snapshot());
    _redoHistory.clear();
    _textBlocks.add(block);
    _contentRevision++;
    notifyListeners();
    return block;
  }

  HandwritingConversionResult applyRecognizedText(
      List<InkStroke> source, String text,
      {required bool replaceInk}) {
    if (_disposed ||
        isDrawing ||
        source.isEmpty ||
        text.trim().isEmpty ||
        !canCreateObjects ||
        source.any((s) => !layerEditable(s.layerId))) {
      return HandwritingConversionResult.selectionChanged;
    }
    final Set<String> ids = source.map((stroke) => stroke.id).toSet();
    final List<InkStroke> current =
        _strokes.where((stroke) => ids.contains(stroke.id)).toList();
    if (!_hasSameStrokeContent(current, source)) {
      return HandwritingConversionResult.selectionChanged;
    }
    Rect bounds(InkStroke stroke) {
      final List<Offset> points =
          stroke.points.map((point) => point.offset).toList();
      return _boundsOf(points).inflate(stroke.width / 2);
    }

    if (source.any((stroke) => stroke.points.isEmpty)) {
      return HandwritingConversionResult.selectionChanged;
    }
    final Rect selected =
        source.map(bounds).reduce((a, b) => a.expandToInclude(b));
    final bool aligned =
        _pdfBackground == null && paperAlignsTypedText(_paperStyle);
    final double x = selected.left
        .clamp(24, math.max(24, _canvasSize.width - 144))
        .toDouble();
    final List<Rect> obstacles = <Rect>[
      ..._textBlocks.map((block) =>
          inkTextBlockBounds(block, alignedToPaper: aligned, paper: paper)
              .inflate(8)),
      ..._imageBlocks.map((block) => block.bounds.inflate(8)),
      ..._strokes
          .where((stroke) =>
              stroke.points.isNotEmpty &&
              (!replaceInk || !ids.contains(stroke.id)))
          .map(bounds),
    ];
    final InkTextBlock template = InkTextBlock(
      layerId: activeLayerId,
      id: 'text-${DateTime.now().microsecondsSinceEpoch}-${_textSequence++}',
      text: text.trim(),
      dx: x,
      dy: 24,
      width: math.max(120, _canvasSize.width - x - 24),
      colorValue: source.first.color.withAlpha(255).toARGB32(),
    );
    final double start = replaceInk ? selected.top : selected.bottom + 16;
    InkTextBlock? placed;
    for (int pass = 0; pass < 2 && placed == null; pass++) {
      for (double y = pass == 0 ? math.max(24, start) : 24;
          y < (pass == 0 ? _canvasSize.height - 24 : start);
          y += inkPaperLineSpacing) {
        final double snapped = aligned
            ? snapTypedTextTopToPaper(y, _paperStyle,
                minTop: 24,
                maxTop: math.max(24, _canvasSize.height - 48),
                paper: paper)
            : y;
        final InkTextBlock candidate = template.copyWith(dy: snapped);
        final Rect rect = inkTextBlockBounds(candidate,
            alignedToPaper: aligned, paper: paper);
        if (rect.right <= _canvasSize.width - 8 &&
            rect.bottom <= _canvasSize.height - 8 &&
            !obstacles.any(rect.overlaps)) {
          placed = candidate;
          break;
        }
      }
    }
    if (placed == null) return HandwritingConversionResult.noSpace;
    _undoHistory.add(_snapshot());
    _redoHistory.clear();
    if (replaceInk) _strokes.removeWhere((stroke) => ids.contains(stroke.id));
    _textBlocks.add(placed);
    _selectedStrokeIds.clear();
    _selectedImageBlockIds.clear();
    _selectedTextBlockIds
      ..clear()
      ..add(placed.id);
    _selectedImageId = null;
    _lassoPoints = null;
    tool = EditorTool.lasso;
    _contentRevision++;
    notifyListeners();
    return HandwritingConversionResult.applied;
  }

  bool insertExtractedText(String text) {
    if (!canCreateObjects || isDrawing || text.trim().isEmpty) return false;
    final aligned = _pdfBackground == null && paperAlignsTypedText(_paperStyle);
    final obstacles = <Rect>[
      ..._textBlocks.map((b) =>
          inkTextBlockBounds(b, alignedToPaper: aligned, paper: paper)
              .inflate(8)),
      ..._imageBlocks.map((b) => b.bounds.inflate(8)),
      ..._strokes.where((s) => s.points.isNotEmpty).map((s) =>
          _boundsOf(s.points.map((p) => p.offset).toList())
              .inflate(s.width + 8)),
    ];
    for (final width in [
      _canvasSize.width - 48,
      (_canvasSize.width - 72) / 2
    ]) {
      if (width < 120) continue;
      for (double x = 24; x + width <= _canvasSize.width - 8; x += width + 24) {
        for (double y = 24;
            y < _canvasSize.height - 24;
            y += inkPaperLineSpacing) {
          final block = InkTextBlock(
              id:
                  'text-${DateTime.now().microsecondsSinceEpoch}-${_textSequence++}',
              layerId: activeLayerId,
              text: text.trim(),
              dx: x,
              dy: aligned
                  ? snapTypedTextTopToPaper(y, _paperStyle,
                      minTop: 24,
                      maxTop: math.max(24, _canvasSize.height - 48),
                      paper: paper)
                  : y,
              width: width);
          final bounds =
              inkTextBlockBounds(block, alignedToPaper: aligned, paper: paper);
          if (bounds.bottom > _canvasSize.height - 8 ||
              obstacles.any(bounds.overlaps)) {
            continue;
          }
          _undoHistory.add(_snapshot());
          _redoHistory.clear();
          _textBlocks.add(block);
          _contentRevision++;
          notifyListeners();
          return true;
        }
      }
    }
    return false;
  }

  InkTextBlock resizeTextBlock(String blockId, double width) {
    final int index =
        _textBlocks.indexWhere((InkTextBlock block) => block.id == blockId);
    if (index < 0) {
      throw StateError('Texto não encontrado: $blockId');
    }
    final InkTextBlock current = _textBlocks[index];
    if (!layerEditable(current.layerId)) return current;
    final double nextWidth = math.max(120, width);
    if ((current.width - nextWidth).abs() < 0.01) return current;
    _undoHistory.add(_snapshot());
    _redoHistory.clear();
    final InkTextBlock resized = current.copyWith(width: nextWidth);
    _textBlocks[index] = resized;
    _contentRevision++;
    notifyListeners();
    return resized;
  }

  void updateTextBlock(String blockId, String text) {
    final int index =
        _textBlocks.indexWhere((InkTextBlock block) => block.id == blockId);
    if (index < 0 || _textBlocks[index].text == text) return;
    if (!layerEditable(_textBlocks[index].layerId)) return;
    _undoHistory.add(_snapshot());
    _redoHistory.clear();
    _textBlocks[index] = _textBlocks[index].copyWith(text: text);
    _contentRevision++;
    notifyListeners();
  }

  InkTextBlock updateTextBlockFormatting(
    String blockId, {
    double? fontSize,
    int? colorValue,
    String? fontFamily,
    bool? bold,
    bool? italic,
    InkTextAlignment? alignment,
    Object? backgroundColorValue = _textBackgroundUnchanged,
    bool? hasBorder,
  }) {
    final int index =
        _textBlocks.indexWhere((InkTextBlock block) => block.id == blockId);
    if (index < 0) {
      throw StateError('Texto não encontrado: $blockId');
    }
    final InkTextBlock current = _textBlocks[index];
    if (!layerEditable(current.layerId)) return current;
    final InkTextBlock updated = current.copyWith(
      fontSize: fontSize,
      colorValue: colorValue,
      fontFamily: fontFamily,
      bold: bold,
      italic: italic,
      alignment: alignment,
      backgroundColorValue:
          identical(backgroundColorValue, _textBackgroundUnchanged)
              ? current.backgroundColorValue
              : backgroundColorValue,
      hasBorder: hasBorder,
    );
    if (_sameTextBlock(current, updated)) return current;
    _undoHistory.add(_snapshot());
    _redoHistory.clear();
    _textBlocks[index] = updated;
    _contentRevision++;
    notifyListeners();
    return updated;
  }

  void beginTextBlockTransform(String blockId) {
    if (_textBlocks.any((b) => b.id == blockId && !layerEditable(b.layerId))) {
      return;
    }
    if (_textTransformStart != null ||
        !_textBlocks.any((InkTextBlock block) => block.id == blockId)) {
      return;
    }
    _textTransformStart = List<InkTextBlock>.of(_textBlocks);
    _textTransformChanged = false;
  }

  InkTextBlock? moveTextBlock(String blockId, Offset position,
      {double? width}) {
    final int index =
        _textBlocks.indexWhere((InkTextBlock block) => block.id == blockId);
    if (index < 0) return null;
    final InkTextBlock current = _textBlocks[index];
    if (!layerEditable(current.layerId)) return current;
    final Rect occupied = inkTextBlockBounds(current,
        alignedToPaper:
            pdfBackground == null && paperAlignsTypedText(paperStyle),
        paper: paper);
    final double maxX = math.max(0,
        _canvasSize.width - math.max(inkMinimumTextBlockWidth, occupied.width));
    final double maxY = math.max(0, _canvasSize.height - 48);
    final aligned = _align(occupied.shift(position - occupied.topLeft), blockId,
        verticalSnap:
            pdfBackground != null || !paperAlignsTypedText(paperStyle));
    final double dx = aligned.left.clamp(0, maxX).toDouble();
    final InkTextBlock moved = current.copyWith(
      dx: dx,
      dy: aligned.top.clamp(0, maxY).toDouble(),
      width: math.min(width ?? current.width, _canvasSize.width - dx),
    );
    if (inputOptions?.snap == true &&
        typedTextWouldOverlap(
            candidate: moved,
            existingBlocks: _textBlocks,
            existingImages: _imageBlocks,
            alignedToPaper:
                pdfBackground == null && paperAlignsTypedText(paperStyle),
            paper: paper)) {
      alignmentGuides = [];
      notifyListeners();
      return current;
    }
    if (moved.dx == current.dx &&
        moved.dy == current.dy &&
        moved.width == current.width) {
      return current;
    }
    if (_textTransformStart == null) {
      _undoHistory.add(_snapshot());
      _redoHistory.clear();
      _contentRevision++;
    } else {
      _textTransformChanged = true;
    }
    _textBlocks[index] = moved;
    notifyListeners();
    return moved;
  }

  void endTextBlockTransform() {
    alignmentGuides = [];
    final List<InkTextBlock>? before = _textTransformStart;
    if (before == null) return;
    if (_textTransformChanged) {
      _undoHistory.add(_snapshot(textBlocks: before));
      _redoHistory.clear();
      _contentRevision++;
    }
    _textTransformStart = null;
    _textTransformChanged = false;
    notifyListeners();
  }

  void cancelTextBlockTransform() {
    alignmentGuides = [];
    final List<InkTextBlock>? before = _textTransformStart;
    if (before != null) {
      _textBlocks
        ..clear()
        ..addAll(before);
    }
    _textTransformStart = null;
    _textTransformChanged = false;
    notifyListeners();
  }

  void removeTextBlock(String blockId) {
    final int index =
        _textBlocks.indexWhere((InkTextBlock block) => block.id == blockId);
    if (index < 0) return;
    if (!layerEditable(_textBlocks[index].layerId)) return;
    _undoHistory.add(_snapshot());
    _redoHistory.clear();
    _textBlocks.removeAt(index);
    _contentRevision++;
    notifyListeners();
  }

  InkImageBlock addImageBlock({
    required String assetId,
    required String sourceName,
    required double width,
    required double height,
    required Offset position,
    String? formula,
  }) {
    if (!canCreateObjects) {
      throw StateError('A camada está bloqueada ou oculta.');
    }
    final InkImageBlock block = InkImageBlock(
      layerId: activeLayerId,
      id: 'image-${DateTime.now().microsecondsSinceEpoch}-${_imageSequence++}',
      assetId: assetId,
      sourceName: sourceName,
      formula: formula,
      dx: position.dx,
      dy: position.dy,
      width: width,
      height: height,
    );
    _undoHistory.add(_snapshot());
    _redoHistory.clear();
    _imageBlocks.add(block);
    _selectedImageId = block.id;
    _contentRevision++;
    notifyListeners();
    return block;
  }

  void selectImage(String? imageId, {bool switchTool = true}) {
    if (_imageBlocks.any((b) => b.id == imageId && !layerEditable(b.layerId))) {
      return;
    }
    if (imageId != null &&
        !_imageBlocks.any((InkImageBlock block) => block.id == imageId)) {
      return;
    }
    if (_selectedImageId == imageId &&
        (!switchTool || tool == EditorTool.image)) {
      return;
    }
    _selectedImageId = imageId;
    if (imageId != null && switchTool) tool = EditorTool.image;
    notifyListeners();
  }

  void beginImageTransform(String imageId, {bool switchTool = true}) {
    selectImage(imageId, switchTool: switchTool);
    if (_selectedImageId != imageId || _imageTransformStart != null) return;
    _imageTransformStart = List<InkImageBlock>.of(_imageBlocks);
    _imageDragDelta = Offset.zero;
    _imageTransformChanged = false;
  }

  void moveSelectedImage(Offset delta) {
    final int index = _selectedImageIndex();
    if (index < 0 || delta == Offset.zero) return;
    final InkImageBlock current = _imageBlocks[index];
    final double maxX = math.max(0, _canvasSize.width - current.width);
    final double maxY = math.max(0, _canvasSize.height - current.height);
    _imageDragDelta += delta;
    final original =
        _imageTransformStart?.where((b) => b.id == current.id).firstOrNull;
    final raw = original == null
        ? current.bounds.shift(delta)
        : original.bounds.shift(_imageDragDelta);
    final aligned = _align(raw, current.id);
    _imageBlocks[index] = current.copyWith(
      dx: aligned.left.clamp(0, maxX).toDouble(),
      dy: aligned.top.clamp(0, maxY).toDouble(),
    );
    _imageTransformChanged = true;
    notifyListeners();
  }

  void resizeSelectedImage(Offset delta) {
    final int index = _selectedImageIndex();
    if (index < 0) return;
    final InkImageBlock current = _imageBlocks[index];
    final double aspect = current.height / current.width;
    final double change = (delta.dx + delta.dy / aspect) / 2;
    final double maxWidth = math.max(48, _canvasSize.width - current.dx);
    final double width =
        (current.width + change).clamp(48, maxWidth).toDouble();
    final double maxHeight = math.max(48, _canvasSize.height - current.dy);
    final double height = (width * aspect).clamp(48, maxHeight).toDouble();
    final double adjustedWidth = height / aspect;
    _imageBlocks[index] = current.copyWith(
      width: adjustedWidth,
      height: height,
    );
    _imageTransformChanged = true;
    notifyListeners();
  }

  void resizeImageFromCorner(Alignment corner, Offset pageDelta) {
    final index = _selectedImageIndex();
    if (index < 0 || _imageTransformStart == null) return;
    final start =
        _imageTransformStart!.firstWhere((b) => b.id == _selectedImageId);
    final c = math.cos(start.rotation), s = math.sin(start.rotation);
    final diagonal = Offset(corner.x * start.width, corner.y * start.height);
    final axis = Offset(
        c * diagonal.dx - s * diagonal.dy, s * diagonal.dx + c * diagonal.dy);
    final anchor = start.bounds.center - axis / 2;
    // Preserve the opposite corner, even on a rotated image.
    final wanted = 1 +
        (pageDelta.dx * axis.dx + pageDelta.dy * axis.dy) /
            axis.distanceSquared;
    double maxScale = double.infinity;
    for (final x in [-1, 1]) {
      for (final y in [-1, 1]) {
        final dx = (x + corner.x) * start.width / 2;
        final dy = (y + corner.y) * start.height / 2;
        final v = Offset(c * dx - s * dy, s * dx + c * dy);
        if (v.dx > .00001) {
          maxScale = math.min(maxScale, (_canvasSize.width - anchor.dx) / v.dx);
        }
        if (v.dx < -.00001) maxScale = math.min(maxScale, -anchor.dx / v.dx);
        if (v.dy > .00001) {
          maxScale =
              math.min(maxScale, (_canvasSize.height - anchor.dy) / v.dy);
        }
        if (v.dy < -.00001) maxScale = math.min(maxScale, -anchor.dy / v.dy);
      }
    }
    maxScale = math.max(1.0, maxScale);
    final scale = wanted.clamp(math.min(1.0, 48 / start.width), maxScale);
    final size = Size(start.width * scale, start.height * scale);
    final center = anchor + axis * (scale / 2);
    _imageBlocks[index] = start.copyWith(
        dx: center.dx - size.width / 2,
        dy: center.dy - size.height / 2,
        width: size.width,
        height: size.height);
    _imageTransformChanged = scale != 1;
    notifyListeners();
  }

  bool nudgeImage(Offset step) {
    final index = _selectedImageIndex();
    if (index < 0 || isDrawing || !layerEditable(_imageBlocks[index].layerId)) {
      return false;
    }
    final block = _imageBlocks[index];
    final x = (block.dx + step.dx)
        .clamp(0.0, math.max(0.0, _canvasSize.width - block.width))
        .toDouble();
    final y = (block.dy + step.dy)
        .clamp(0.0, math.max(0.0, _canvasSize.height - block.height))
        .toDouble();
    if (x == block.dx && y == block.dy) return true;
    _undoHistory.add(_snapshot());
    _redoHistory.clear();
    _imageBlocks[index] = block.copyWith(dx: x, dy: y);
    _contentRevision++;
    notifyListeners();
    return true;
  }

  void endImageTransform() {
    alignmentGuides = [];
    final List<InkImageBlock>? before = _imageTransformStart;
    if (before == null) return;
    if (_imageTransformChanged) {
      _undoHistory.add(_snapshot(imageBlocks: before));
      _redoHistory.clear();
      _contentRevision++;
    }
    _imageTransformStart = null;
    _imageTransformChanged = false;
    notifyListeners();
  }

  void cancelImageTransform() {
    alignmentGuides = [];
    final List<InkImageBlock>? before = _imageTransformStart;
    if (before != null) {
      _imageBlocks
        ..clear()
        ..addAll(before);
    }
    _imageTransformStart = null;
    _imageTransformChanged = false;
    notifyListeners();
  }

  void scaleSelectedImage(double factor) {
    final int index = _selectedImageIndex();
    if (index < 0 || factor <= 0) return;
    final InkImageBlock current = _imageBlocks[index];
    final double width = (current.width * factor)
        .clamp(48, math.max(48, _canvasSize.width))
        .toDouble();
    final double height = (current.height * (width / current.width))
        .clamp(48, math.max(48, _canvasSize.height))
        .toDouble();
    final double dx = (current.dx - (width - current.width) / 2)
        .clamp(0, math.max(0, _canvasSize.width - width))
        .toDouble();
    final double dy = (current.dy - (height - current.height) / 2)
        .clamp(0, math.max(0, _canvasSize.height - height))
        .toDouble();
    _replaceSelectedImage(
      current.copyWith(dx: dx, dy: dy, width: width, height: height),
    );
  }

  void rotateSelectedImage(double degrees) {
    final InkImageBlock? current = selectedImage;
    if (current == null || degrees == 0) return;
    _replaceSelectedImage(
      current.copyWith(rotation: current.rotation + degrees * math.pi / 180),
    );
  }

  void replaceSelectedImageAsset({
    required String assetId,
    required String sourceName,
    required double pixelWidth,
    required double pixelHeight,
    String? formula,
  }) {
    final InkImageBlock? current = selectedImage;
    if (current == null || pixelWidth <= 0 || pixelHeight <= 0) return;
    final double aspect = pixelHeight / pixelWidth;
    double width = current.width;
    double height = width * aspect;
    final double fitScale = math.min(
      1,
      math.min(_canvasSize.width / width, _canvasSize.height / height),
    );
    width *= fitScale;
    height *= fitScale;
    final Offset center = current.bounds.center;
    final double dx = (center.dx - width / 2)
        .clamp(0, math.max(0, _canvasSize.width - width))
        .toDouble();
    final double dy = (center.dy - height / 2)
        .clamp(0, math.max(0, _canvasSize.height - height))
        .toDouble();
    _replaceSelectedImage(
      current.copyWith(
        assetId: assetId,
        sourceName: sourceName,
        formula: formula,
        dx: dx,
        dy: dy,
        width: width,
        height: height,
      ),
    );
  }

  void duplicateSelectedImage() {
    if (!canCreateObjects) return;
    final InkImageBlock? current = selectedImage;
    if (current == null) return;
    _undoHistory.add(_snapshot());
    _redoHistory.clear();
    final double dx = (current.dx + 24)
        .clamp(0, math.max(0, _canvasSize.width - current.width))
        .toDouble();
    final double dy = (current.dy + 24)
        .clamp(0, math.max(0, _canvasSize.height - current.height))
        .toDouble();
    final InkImageBlock copy = InkImageBlock(
      layerId: activeLayerId,
      id: 'image-${DateTime.now().microsecondsSinceEpoch}-${_imageSequence++}',
      assetId: current.assetId,
      sourceName: current.sourceName,
      formula: current.formula,
      dx: dx,
      dy: dy,
      width: current.width,
      height: current.height,
      rotation: current.rotation,
    );
    _imageBlocks.add(copy);
    _selectedImageId = copy.id;
    _contentRevision++;
    notifyListeners();
  }

  void deleteSelectedImage() {
    final int index = _selectedImageIndex();
    if (index < 0) return;
    _undoHistory.add(_snapshot());
    _redoHistory.clear();
    _imageBlocks.removeAt(index);
    _selectedImageId = null;
    _contentRevision++;
    notifyListeners();
  }

  int _selectedImageIndex() {
    final String? id = _selectedImageId;
    if (id == null) return -1;
    return _imageBlocks.indexWhere((InkImageBlock block) =>
        block.id == id && layerEditable(block.layerId));
  }

  void _replaceSelectedImage(InkImageBlock next) {
    final int index = _selectedImageIndex();
    if (index < 0) return;
    _undoHistory.add(_snapshot());
    _redoHistory.clear();
    _imageBlocks[index] = next;
    _contentRevision++;
    notifyListeners();
  }

  void clearSelection() {
    if (_selectedStrokeIds.isEmpty &&
        _selectedTextBlockIds.isEmpty &&
        _selectedImageBlockIds.isEmpty &&
        _lassoPoints == null &&
        _selectedImageId == null) {
      return;
    }
    _selectedStrokeIds.clear();
    _selectedTextBlockIds.clear();
    _selectedImageBlockIds.clear();
    _lassoPoints = null;
    _selectionDragStart = null;
    _selectedImageId = null;
    notifyListeners();
  }

  void deleteSelection() {
    if (!hasSelection) return;
    final _InkState before = _snapshot();
    _strokes.removeWhere(
      (InkStroke stroke) => _selectedStrokeIds.contains(stroke.id),
    );
    _textBlocks.removeWhere(
      (InkTextBlock block) => _selectedTextBlockIds.contains(block.id),
    );
    _imageBlocks.removeWhere(
      (InkImageBlock block) => _selectedImageBlockIds.contains(block.id),
    );
    _selectedStrokeIds.clear();
    _selectedTextBlockIds.clear();
    _selectedImageBlockIds.clear();
    _undoHistory.add(before);
    _redoHistory.clear();
    _contentRevision++;
    notifyListeners();
  }

  void duplicateSelection() {
    if (!canCreateObjects) return;
    _copiedGroups.clear();
    if (!hasSelection) return;
    final _InkState before = _snapshot();
    final List<InkStroke> next = <InkStroke>[];
    final Set<String> duplicateIds = <String>{};
    for (final InkStroke stroke in _strokes) {
      next.add(stroke);
      if (!_selectedStrokeIds.contains(stroke.id)) continue;
      final InkStroke duplicate = _translateStroke(
        stroke,
        const Offset(24, 24),
        id: _newStrokeId(),
      );
      next.add(duplicate);
      duplicateIds.add(duplicate.id);
    }
    _strokes
      ..clear()
      ..addAll(next);
    _selectedStrokeIds
      ..clear()
      ..addAll(duplicateIds);
    final Set<String> duplicateTextIds = <String>{};
    final List<InkTextBlock> duplicateTexts = <InkTextBlock>[];
    for (final InkTextBlock block in _textBlocks) {
      if (!_selectedTextBlockIds.contains(block.id)) continue;
      final InkTextBlock duplicate = _copyTextBlock(
        block,
        id: 'text-${DateTime.now().microsecondsSinceEpoch}-${_textSequence++}',
        delta: const Offset(24, 24),
      );
      duplicateTexts.add(duplicate);
      duplicateTextIds.add(duplicate.id);
    }
    _textBlocks.addAll(duplicateTexts);
    _selectedTextBlockIds
      ..clear()
      ..addAll(duplicateTextIds);
    final Set<String> duplicateImageIds = <String>{};
    final List<InkImageBlock> duplicateImages = <InkImageBlock>[];
    for (final InkImageBlock block in _imageBlocks) {
      if (!_selectedImageBlockIds.contains(block.id)) continue;
      final InkImageBlock duplicate = _copyImageBlock(
        block,
        id: 'image-${DateTime.now().microsecondsSinceEpoch}-${_imageSequence++}',
        delta: const Offset(24, 24),
      );
      duplicateImages.add(duplicate);
      duplicateImageIds.add(duplicate.id);
    }
    _imageBlocks.addAll(duplicateImages);
    _selectedImageBlockIds
      ..clear()
      ..addAll(duplicateImageIds);
    _undoHistory.add(before);
    _redoHistory.clear();
    _contentRevision++;
    notifyListeners();
  }

  void copySelection() {
    if (!hasSelection) return;
    _InkSelectionClipboard.payload = _InkSelectionPayload(
      strokes: _strokes
          .where((InkStroke stroke) => _selectedStrokeIds.contains(stroke.id))
          .toList(),
      textBlocks: _textBlocks
          .where(
            (InkTextBlock block) => _selectedTextBlockIds.contains(block.id),
          )
          .toList(),
      imageBlocks: _imageBlocks
          .where(
            (InkImageBlock block) => _selectedImageBlockIds.contains(block.id),
          )
          .toList(),
    );
    notifyListeners();
  }

  /// A durable, self-contained selection; it never changes the system clipboard.
  InkDocument? selectionFragment() {
    final bounds = selectionBounds;
    if (bounds == null || isDrawing) return null;
    final delta = -bounds.topLeft;
    return InkDocument(
      id: 'fragment',
      title: 'Trecho',
      updatedAt: DateTime.now().toUtc(),
      paperStyle: PaperStyle.blank,
      pageWidth: math.max(1, bounds.width),
      pageHeight: math.max(1, bounds.height),
      strokes: _strokes
          .where((s) => _selectedStrokeIds.contains(s.id))
          .map((s) => _translateStroke(s, delta))
          .toList(),
      textBlocks: _textBlocks
          .where((b) => _selectedTextBlockIds.contains(b.id))
          .map((b) => b.copyWith(dx: b.dx + delta.dx, dy: b.dy + delta.dy))
          .toList(),
      imageBlocks: _imageBlocks
          .where((b) => _selectedImageBlockIds.contains(b.id))
          .map((b) => b.copyWith(dx: b.dx + delta.dx, dy: b.dy + delta.dy))
          .toList(),
    );
  }

  bool insertFragment(InkDocument fragment) {
    if (!canCreateObjects ||
        isDrawing ||
        fragment.pageWidth <= 0 ||
        fragment.pageHeight <= 0 ||
        !fragment.pageWidth.isFinite ||
        !fragment.pageHeight.isFinite) {
      return false;
    }
    if (fragment.strokes.isEmpty &&
        fragment.textBlocks.isEmpty &&
        fragment.imageBlocks.isEmpty) {
      return false;
    }
    final scale = math.min(
        1.0,
        math.min((canvasSize.width - 48) / fragment.pageWidth,
            (canvasSize.height - 48) / fragment.pageHeight));
    if (scale <= 0) return false;
    final group = WorkspaceRecord.newId('group');
    final strokes = <InkStroke>[];
    final texts = <InkTextBlock>[];
    final images = <InkImageBlock>[];
    for (final s in fragment.strokes) {
      final copy = InkStroke(
          id: _newStrokeId(),
          colorValue: s.colorValue,
          width: s.width * scale,
          style: s.style,
          brush: s.brush,
          zIndex: s.zIndex,
          layerId: activeLayerId,
          groupId: group,
          points: s.points
              .map((p) => InkPoint(
                  dx: 24 + p.dx * scale,
                  dy: 24 + p.dy * scale,
                  pressure: p.pressure,
                  tilt: p.tilt,
                  timeMicros: p.timeMicros))
              .toList());
      strokes.add(copy);
    }
    for (final b in fragment.textBlocks) {
      final copy = InkTextBlock.fromJson({
        ...b.toJson(),
        'id': WorkspaceRecord.newId('text'),
        'layerId': activeLayerId,
        'groupId': group,
        'x': 24 + b.dx * scale,
        'y': 24 + b.dy * scale,
        'width': b.width * scale,
        'fontSize': b.fontSize * scale
      });
      texts.add(copy);
    }
    for (final b in fragment.imageBlocks) {
      final copy = InkImageBlock.fromJson({
        ...b.toJson(),
        'id': WorkspaceRecord.newId('image'),
        'layerId': activeLayerId,
        'groupId': group,
        'x': 24 + b.dx * scale,
        'y': 24 + b.dy * scale,
        'width': b.width * scale,
        'height': b.height * scale
      });
      images.add(copy);
    }
    // Ruled paper retains its line height even when the source text shrinks.
    // Validate the destination layout before changing any selection or content.
    bool fits(Rect bounds) =>
        bounds.isFinite &&
        bounds.left >= 0 &&
        bounds.top >= 0 &&
        bounds.right <= canvasSize.width &&
        bounds.bottom <= canvasSize.height;
    if (strokes.any((s) =>
            !s.width.isFinite ||
            s.width <= 0 ||
            s.points.any((p) =>
                !p.dx.isFinite ||
                !p.dy.isFinite ||
                p.dx < 0 ||
                p.dy < 0 ||
                p.dx > canvasSize.width ||
                p.dy > canvasSize.height)) ||
        texts.any((b) =>
            !b.width.isFinite ||
            b.width <= 0 ||
            !b.fontSize.isFinite ||
            b.fontSize <= 0 ||
            !fits(inkTextBlockBounds(b,
                alignedToPaper: paperAlignsTypedText(paperStyle),
                paper: paper))) ||
        images.any((b) =>
            b.width <= 0 || b.height <= 0 || !fits(rotatedImageBounds(b)))) {
      return false;
    }
    final before = _snapshot();
    _strokes.addAll(strokes);
    _textBlocks.addAll(texts);
    _imageBlocks.addAll(images);
    _selectedStrokeIds
      ..clear()
      ..addAll(strokes.map((s) => s.id));
    _selectedTextBlockIds
      ..clear()
      ..addAll(texts.map((b) => b.id));
    _selectedImageBlockIds
      ..clear()
      ..addAll(images.map((b) => b.id));
    _selectedImageId = null;
    tool = EditorTool.lasso;
    _recordSelectionEdit(before);
    return true;
  }

  /// Returns a useful refusal rather than clipping or splitting an object.
  String? insertVerticalSpace(double at, double amount) {
    if (isDrawing || pdfBackground != null) {
      return 'Use uma página sem fundo PDF.';
    }
    if (!at.isFinite ||
        !amount.isFinite ||
        at < 0 ||
        at > canvasSize.height ||
        amount <= 0) {
      return 'Escolha uma posição e um espaço válidos.';
    }
    final objects = <({String id, String layer, String? group, Rect rect})>[
      for (final s in _strokes.where((s) => s.points.isNotEmpty))
        (
          id: s.id,
          layer: s.layerId,
          group: s.groupId,
          rect: Rect.fromLTRB(
                  s.points.map((p) => p.dx).reduce(math.min),
                  s.points.map((p) => p.dy).reduce(math.min),
                  s.points.map((p) => p.dx).reduce(math.max),
                  s.points.map((p) => p.dy).reduce(math.max))
              .inflate(s.width)
        ),
      for (final b in _textBlocks)
        (
          id: b.id,
          layer: b.layerId,
          group: b.groupId,
          rect: inkTextBlockBounds(b,
              alignedToPaper: paperAlignsTypedText(paperStyle), paper: paper)
        ),
      for (final b in _imageBlocks)
        (
          id: b.id,
          layer: b.layerId,
          group: b.groupId,
          rect: rotatedImageBounds(b)
        ),
    ];
    if (objects.any((o) => o.rect.top < at && o.rect.bottom > at)) {
      return 'Escolha um intervalo vazio, sem atravessar texto, imagem ou traço.';
    }
    final moving = objects.where((o) => o.rect.top >= at).toList();
    if (moving.isEmpty) return 'Não há anotações abaixo desse ponto.';
    final groups = moving.map((o) => o.group).whereType<String>().toSet();
    if (objects.any((o) => o.rect.top < at && groups.contains(o.group))) {
      return 'Escolha um ponto antes ou depois do grupo inteiro.';
    }
    if (moving.any((o) => !layerEditable(o.layer))) {
      return 'Há conteúdo oculto ou bloqueado abaixo. Libere as camadas primeiro.';
    }
    if (moving.any((o) => o.rect.bottom + amount > canvasSize.height - 8)) {
      return 'Não cabe na folha. Aumente o tamanho da página ou escolha menos espaço.';
    }
    final before = _snapshot();
    final ids = moving.map((o) => o.id).toSet();
    for (int i = 0; i < _strokes.length; i++) {
      if (ids.contains(_strokes[i].id)) {
        _strokes[i] = _translateStroke(_strokes[i], Offset(0, amount));
      }
    }
    for (int i = 0; i < _textBlocks.length; i++) {
      final b = _textBlocks[i];
      if (ids.contains(b.id)) _textBlocks[i] = b.copyWith(dy: b.dy + amount);
    }
    for (int i = 0; i < _imageBlocks.length; i++) {
      final b = _imageBlocks[i];
      if (ids.contains(b.id)) _imageBlocks[i] = b.copyWith(dy: b.dy + amount);
    }
    _recordSelectionEdit(before);
    return null;
  }

  static Rect rotatedImageBounds(InkImageBlock b) {
    final w = b.width * math.cos(b.rotation).abs() +
        b.height * math.sin(b.rotation).abs();
    final h = b.width * math.sin(b.rotation).abs() +
        b.height * math.cos(b.rotation).abs();
    return Rect.fromCenter(center: b.bounds.center, width: w, height: h);
  }

  void pasteSelection() {
    if (!canCreateObjects) return;
    _copiedGroups.clear();
    final _InkSelectionPayload? payload = _InkSelectionClipboard.payload;
    if (payload == null || payload.isEmpty) return;
    final _InkState before = _snapshot();
    const Offset delta = Offset(24, 24);
    final Set<String> strokeIds = <String>{};
    final Set<String> textIds = <String>{};
    final Set<String> imageIds = <String>{};
    for (final InkStroke stroke in payload.strokes) {
      final InkStroke copy =
          _translateStroke(stroke, delta, id: _newStrokeId());
      _strokes.add(copy);
      strokeIds.add(copy.id);
    }
    for (final InkTextBlock block in payload.textBlocks) {
      final InkTextBlock copy = _copyTextBlock(
        block,
        id: 'text-${DateTime.now().microsecondsSinceEpoch}-${_textSequence++}',
        delta: delta,
      );
      _textBlocks.add(copy);
      textIds.add(copy.id);
    }
    for (final InkImageBlock block in payload.imageBlocks) {
      final InkImageBlock copy = _copyImageBlock(
        block,
        id: 'image-${DateTime.now().microsecondsSinceEpoch}-${_imageSequence++}',
        delta: delta,
      );
      _imageBlocks.add(copy);
      imageIds.add(copy.id);
    }
    _selectedStrokeIds
      ..clear()
      ..addAll(strokeIds);
    _selectedTextBlockIds
      ..clear()
      ..addAll(textIds);
    _selectedImageBlockIds
      ..clear()
      ..addAll(imageIds);
    _selectedImageId = null;
    tool = EditorTool.lasso;
    _undoHistory.add(before);
    _redoHistory.clear();
    _contentRevision++;
    notifyListeners();
  }

  void recolorSelection(Color color) {
    if (!hasSelection) return;
    final _InkState before = _snapshot();
    _strokes
      ..clear()
      ..addAll(before.strokes.map((InkStroke stroke) {
        if (!_selectedStrokeIds.contains(stroke.id)) return stroke;
        final int originalAlpha = (stroke.colorValue >> 24) & 0xFF;
        return InkStroke(
          id: stroke.id,
          colorValue: color.withAlpha(originalAlpha).toARGB32(),
          width: stroke.width,
          style: stroke.style,
          brush: stroke.brush,
          zIndex: stroke.zIndex,
          layerId: stroke.layerId,
          groupId: stroke.groupId,
          points: stroke.points,
        );
      }));
    for (int index = 0; index < _textBlocks.length; index++) {
      final InkTextBlock block = _textBlocks[index];
      if (_selectedTextBlockIds.contains(block.id)) {
        _textBlocks[index] = block.copyWith(colorValue: color.toARGB32());
      }
    }
    selectedColor = color;
    _recordSelectionEdit(before);
  }

  void scaleSelection(double factor) {
    final Rect? bounds = selectionBounds;
    if (bounds == null || factor <= 0) return;
    final _InkState before = _snapshot();
    final Offset center = bounds.center;
    _strokes
      ..clear()
      ..addAll(before.strokes.map((InkStroke stroke) {
        if (!_selectedStrokeIds.contains(stroke.id)) return stroke;
        return InkStroke(
          id: stroke.id,
          colorValue: stroke.colorValue,
          width: (stroke.width * factor).clamp(0.5, 48).toDouble(),
          style: stroke.style,
          brush: stroke.brush,
          zIndex: stroke.zIndex,
          layerId: stroke.layerId,
          groupId: stroke.groupId,
          points: stroke.points
              .map((InkPoint point) => InkPoint(
                    dx: center.dx + (point.dx - center.dx) * factor,
                    dy: center.dy + (point.dy - center.dy) * factor,
                    pressure: point.pressure,
                    tilt: point.tilt,
                    timeMicros: point.timeMicros,
                  ))
              .toList(),
        );
      }));
    for (int index = 0; index < _textBlocks.length; index++) {
      final InkTextBlock block = _textBlocks[index];
      if (!_selectedTextBlockIds.contains(block.id)) continue;
      _textBlocks[index] = block.copyWith(
        dx: center.dx + (block.dx - center.dx) * factor,
        dy: center.dy + (block.dy - center.dy) * factor,
        width: math.max(inkMinimumTextBlockWidth, block.width * factor),
        fontSize: (block.fontSize * factor).clamp(8, 160).toDouble(),
      );
    }
    for (int index = 0; index < _imageBlocks.length; index++) {
      final InkImageBlock block = _imageBlocks[index];
      if (!_selectedImageBlockIds.contains(block.id)) continue;
      final Offset nextCenter = Offset(
        center.dx + (block.bounds.center.dx - center.dx) * factor,
        center.dy + (block.bounds.center.dy - center.dy) * factor,
      );
      final double width = math.max(48, block.width * factor);
      final double height = math.max(48, block.height * factor);
      _imageBlocks[index] = block.copyWith(
        dx: nextCenter.dx - width / 2,
        dy: nextCenter.dy - height / 2,
        width: width,
        height: height,
      );
    }
    _recordSelectionEdit(before);
  }

  void rotateSelection(double degrees) {
    final Rect? bounds = selectionBounds;
    if (bounds == null || degrees == 0) return;
    final _InkState before = _snapshot();
    final Offset center = bounds.center;
    final double radians = degrees * math.pi / 180;
    final double cosine = math.cos(radians);
    final double sine = math.sin(radians);
    Offset rotatePoint(Offset point) {
      final double relativeX = point.dx - center.dx;
      final double relativeY = point.dy - center.dy;
      return Offset(
        center.dx + relativeX * cosine - relativeY * sine,
        center.dy + relativeX * sine + relativeY * cosine,
      );
    }

    _strokes
      ..clear()
      ..addAll(before.strokes.map((InkStroke stroke) {
        if (!_selectedStrokeIds.contains(stroke.id)) return stroke;
        return InkStroke(
          id: stroke.id,
          colorValue: stroke.colorValue,
          width: stroke.width,
          style: stroke.style,
          brush: stroke.brush,
          zIndex: stroke.zIndex,
          layerId: stroke.layerId,
          groupId: stroke.groupId,
          points: stroke.points.map((InkPoint point) {
            final Offset rotated = rotatePoint(point.offset);
            return InkPoint(
              dx: rotated.dx,
              dy: rotated.dy,
              pressure: point.pressure,
              tilt: point.tilt,
              timeMicros: point.timeMicros,
            );
          }).toList(),
        );
      }));
    for (int index = 0; index < _textBlocks.length; index++) {
      final InkTextBlock block = _textBlocks[index];
      if (!_selectedTextBlockIds.contains(block.id)) continue;
      final Offset rotated = rotatePoint(Offset(block.dx, block.dy));
      _textBlocks[index] = block.copyWith(dx: rotated.dx, dy: rotated.dy);
    }
    for (int index = 0; index < _imageBlocks.length; index++) {
      final InkImageBlock block = _imageBlocks[index];
      if (!_selectedImageBlockIds.contains(block.id)) continue;
      final Offset rotated = rotatePoint(block.bounds.center);
      _imageBlocks[index] = block.copyWith(
        dx: rotated.dx - block.width / 2,
        dy: rotated.dy - block.height / 2,
        rotation: block.rotation + radians,
      );
    }
    _recordSelectionEdit(before);
  }

  void _recordSelectionEdit(_InkState before) {
    _undoHistory.add(before);
    _redoHistory.clear();
    _contentRevision++;
    notifyListeners();
  }

  void begin(PointerDownEvent event) {
    if (!canCreateObjects &&
        tool != EditorTool.lasso &&
        tool != EditorTool.eraser &&
        !_isStylusEraserGesture(event)) {
      return;
    }
    final bool stylusEraser = _isStylusEraserGesture(event);
    if (((tool == EditorTool.hand ||
                tool == EditorTool.text ||
                tool == EditorTool.image) &&
            !stylusEraser) ||
        !_isDrawingDevice(event)) {
      return;
    }
    if (!_insideCanvas(event.localPosition)) return;
    _strokeResponse = effectivePenResponse;
    _leftCanvas = false;
    _gestureStart = List<InkStroke>.of(_strokes);
    _gestureTextBlocksStart = List<InkTextBlock>.of(_textBlocks);
    _gestureImageBlocksStart = List<InkImageBlock>.of(_imageBlocks);
    _selectionAtGestureStart = Set<String>.of(_selectedStrokeIds);
    _textSelectionAtGestureStart = Set<String>.of(_selectedTextBlockIds);
    _imageSelectionAtGestureStart = Set<String>.of(_selectedImageBlockIds);
    _gestureChanged = false;
    _gestureUsesStylusEraser = stylusEraser;

    if (tool == EditorTool.eraser || _gestureUsesStylusEraser) {
      _eraseAt(event.localPosition);
      return;
    }
    if (tool == EditorTool.lasso) {
      _beginLasso(event.localPosition);
      return;
    }

    final InkPoint firstPoint = _pointFromEvent(event);
    _rawDraftPoints = <InkPoint>[firstPoint];
    _draftPoints = <InkPoint>[firstPoint];
    _recognizedDraftPoints = null;
    _shapeMotionAnchor = event.position;
    _scheduleShapeRecognition();
    notifyListeners();
  }

  void update(PointerMoveEvent event) {
    if (_gestureStart == null || !_isDrawingDevice(event)) return;
    if (!_insideCanvas(event.localPosition)) {
      _leftCanvas = true;
      return;
    }
    if (_leftCanvas) return;
    if (tool == EditorTool.eraser || _gestureUsesStylusEraser) {
      _eraseAt(event.localPosition);
      return;
    }
    if (tool == EditorTool.lasso) {
      if (_selectionDragStart != null) {
        _moveSelection(event.localPosition);
      } else {
        _extendLasso(event.localPosition);
      }
      return;
    }

    final List<InkPoint>? points = _draftPoints;
    final List<InkPoint>? rawPoints = _rawDraftPoints;
    if (points == null || rawPoints == null) return;
    final InkPoint point = _pointFromEvent(event);
    final Offset? motionAnchor = _shapeMotionAnchor;
    if (motionAnchor == null ||
        (event.position - motionAnchor).distance >= _shapeMotionThreshold) {
      _shapeMotionAnchor = event.position;
      _recognizedDraftPoints = null;
      _scheduleShapeRecognition();
    }
    if ((point.offset - rawPoints.last.offset).distanceSquared < 0.7) return;
    rawPoints.add(point);
    points.add(_stabilizedPreviewPoint(point, points.last));
    _gestureChanged = true;
    notifyListeners();
  }

  void end(PointerUpEvent event) {
    // A palm lifting on the page must not finish a pen stroke in the zoom pane.
    if (!_isDrawingDevice(event)) return;
    final List<InkStroke>? before = _gestureStart;
    if (before == null) return;
    _shapeHoldTimer?.cancel();

    if (tool == EditorTool.lasso && !_gestureUsesStylusEraser) {
      if (_selectionDragStart == null) {
        _extendLasso(event.localPosition);
        _selectInsideLasso();
      }
      _completeGesture(before);
      return;
    }

    final List<InkPoint>? points = _draftPoints;
    if (points != null && points.isNotEmpty) {
      final bool smoothsStroke = tool == EditorTool.pen ||
          tool == EditorTool.highlighter ||
          tool == EditorTool.laser;
      final List<InkPoint>? rawPoints = _rawDraftPoints;
      if (smoothsStroke &&
          !_leftCanvas &&
          rawPoints != null &&
          rawPoints.isNotEmpty &&
          (event.localPosition - rawPoints.last.offset).distanceSquared > 0.7) {
        final InkPoint previous = rawPoints.last;
        rawPoints.add(InkPoint(
          dx: event.localPosition.dx,
          dy: event.localPosition.dy,
          pressure: previous.pressure,
          tilt: previous.tilt,
          timeMicros: event.timeStamp.inMicroseconds,
        ));
      }
      final bool highlighter = tool == EditorTool.highlighter;
      final bool recognizesShape = tool == EditorTool.shape;
      final bool isLaser = tool == EditorTool.laser;
      final List<InkPoint> sourcePoints = smoothsStroke && rawPoints != null
          ? _smoothStroke(rawPoints)
          : List<InkPoint>.of(points);
      if (sourcePoints.length == 1) {
        sourcePoints.add(InkPoint(
          dx: sourcePoints.first.dx + 0.01,
          dy: sourcePoints.first.dy + 0.01,
          pressure: sourcePoints.first.pressure,
          tilt: sourcePoints.first.tilt,
          timeMicros: sourcePoints.first.timeMicros + 1,
        ));
      }
      final List<InkPoint> finalPoints = _recognizedDraftPoints ??
          (recognizesShape
              ? _recognizeShape(sourcePoints) ?? sourcePoints
              : sourcePoints);
      final InkStroke finalStroke = InkStroke(
        brush: (_strokeResponse ?? effectivePenResponse).brush,
        layerId: activeLayerId,
        id: _newStrokeId(),
        colorValue: drawingColor.toARGB32(),
        width: highlighter ? penWidth * 4.5 : penWidth,
        style: highlighter
            ? InkStrokeStyle.highlighter
            : (isLaser ? InkStrokeStyle.laser : penStyle),
        points: finalPoints,
        zIndex: highlighter ? -1 : drawingLayer,
      );

      if (isLaser) {
        _laserStrokes.add(finalStroke);
        Future<void>.delayed(const Duration(seconds: 2), () {
          _laserStrokes.remove(finalStroke);
          notifyListeners();
        });
      } else {
        _strokes.add(finalStroke);
        _gestureChanged = true;
      }
    }
    _completeGesture(before);
  }

  void cancelPointer(PointerCancelEvent event) {
    if (_isDrawingDevice(event)) cancel();
  }

  void cancel() {
    _shapeHoldTimer?.cancel();
    final List<InkStroke>? before = _gestureStart;
    if (before != null) {
      _strokes
        ..clear()
        ..addAll(before);
    }
    final List<InkTextBlock>? textBefore = _gestureTextBlocksStart;
    if (textBefore != null) {
      _textBlocks
        ..clear()
        ..addAll(textBefore);
    }
    final List<InkImageBlock>? imagesBefore = _gestureImageBlocksStart;
    if (imagesBefore != null) {
      _imageBlocks
        ..clear()
        ..addAll(imagesBefore);
    }
    final Set<String>? selectedBefore = _selectionAtGestureStart;
    if (selectedBefore != null) {
      _selectedStrokeIds
        ..clear()
        ..addAll(selectedBefore);
    }
    final Set<String>? selectedTextBefore = _textSelectionAtGestureStart;
    if (selectedTextBefore != null) {
      _selectedTextBlockIds
        ..clear()
        ..addAll(selectedTextBefore);
    }
    final Set<String>? selectedImagesBefore = _imageSelectionAtGestureStart;
    if (selectedImagesBefore != null) {
      _selectedImageBlockIds
        ..clear()
        ..addAll(selectedImagesBefore);
    }
    _draftPoints = null;
    _rawDraftPoints = null;
    _recognizedDraftPoints = null;
    _lassoPoints = null;
    _gestureStart = null;
    _selectionAtGestureStart = null;
    _textSelectionAtGestureStart = null;
    _imageSelectionAtGestureStart = null;
    _gestureTextBlocksStart = null;
    _gestureImageBlocksStart = null;
    _selectionDragStart = null;
    _gestureChanged = false;
    _leftCanvas = false;
    _gestureUsesStylusEraser = false;
    _shapeMotionAnchor = null;
    notifyListeners();
  }

  void undo() {
    if (!canUndo) return;
    _redoHistory.add(_snapshot());
    _restore(_undoHistory.removeLast());
    _sanitizeSelection();
    _contentRevision++;
    notifyListeners();
  }

  void redo() {
    if (!canRedo) return;
    _undoHistory.add(_snapshot());
    _restore(_redoHistory.removeLast());
    _sanitizeSelection();
    _contentRevision++;
    notifyListeners();
  }

  void clear() {
    if (!_strokes.any((s) => layerEditable(s.layerId)) &&
        !_textBlocks.any((b) => layerEditable(b.layerId)) &&
        !_imageBlocks.any((b) => layerEditable(b.layerId))) {
      return;
    }
    _undoHistory.add(_snapshot());
    _redoHistory.clear();
    _strokes.removeWhere((s) => layerEditable(s.layerId));
    _textBlocks.removeWhere((b) => layerEditable(b.layerId));
    _imageBlocks.removeWhere((b) => layerEditable(b.layerId));
    _selectedStrokeIds.clear();
    _selectedTextBlockIds.clear();
    _selectedImageBlockIds.clear();
    _selectedImageId = null;
    _contentRevision++;
    notifyListeners();
  }

  void _completeGesture(List<InkStroke> before) {
    _shapeHoldTimer?.cancel();
    if (_gestureChanged) {
      _undoHistory.add(_snapshot(
        strokes: before,
        textBlocks: _gestureTextBlocksStart,
        imageBlocks: _gestureImageBlocksStart,
      ));
      _redoHistory.clear();
      _sanitizeSelection();
      _contentRevision++;
    }
    _draftPoints = null;
    _rawDraftPoints = null;
    _recognizedDraftPoints = null;
    _lassoPoints = null;
    _gestureStart = null;
    _selectionAtGestureStart = null;
    _textSelectionAtGestureStart = null;
    _imageSelectionAtGestureStart = null;
    _gestureTextBlocksStart = null;
    _gestureImageBlocksStart = null;
    _selectionDragStart = null;
    _gestureChanged = false;
    _leftCanvas = false;
    _gestureUsesStylusEraser = false;
    _shapeMotionAnchor = null;
    notifyListeners();
  }

  void _scheduleShapeRecognition() {
    _shapeHoldTimer?.cancel();
    if (tool != EditorTool.shape || _gestureStart == null) {
      return;
    }
    _shapeHoldTimer = Timer(
      const Duration(microseconds: _shapeHoldMicros),
      () {
        if (_gestureStart == null || tool != EditorTool.shape || _leftCanvas) {
          return;
        }
        final List<InkPoint>? raw = _draftPoints;
        if (raw == null || raw.length < 2) return;
        final List<InkPoint>? recognized = _recognizeShape(raw);
        if (recognized == null) return;
        _recognizedDraftPoints = recognized;
        notifyListeners();
      },
    );
  }

  List<InkPoint>? _recognizeShape(List<InkPoint> rawPoints) {
    if (rawPoints.length < 2) return null;
    final List<Offset> rawOffsets =
        rawPoints.map((InkPoint point) => point.offset).toList();
    final List<Offset> points = _resampleOffsets(rawOffsets, 64);
    double pathLength = 0;
    for (int index = 1; index < points.length; index++) {
      pathLength += (points[index] - points[index - 1]).distance;
    }
    final List<InkPoint>? arrow =
        _recognizeArrow(points, rawPoints, pathLength);
    if (arrow != null) return arrow;

    final Offset start = points.first;
    final Offset end = points.last;
    final double directDistance = (end - start).distance;
    double maximumLineError = 0;
    if (directDistance > 0) {
      final Offset direction = end - start;
      for (final Offset point in points) {
        final double error = ((point.dx - start.dx) * direction.dy -
                    (point.dy - start.dy) * direction.dx)
                .abs() /
            directDistance;
        maximumLineError = math.max(maximumLineError, error);
      }
    }
    if (directDistance >= 30 &&
        pathLength / directDistance <= 1.75 &&
        maximumLineError <= math.max(14, directDistance * 0.07)) {
      return _shapePoints(<Offset>[start, end], rawPoints);
    }

    final Rect bounds = _boundsOf(rawOffsets);
    final double diagonal = bounds.size.longestSide == 0
        ? 0
        : math
            .sqrt(bounds.width * bounds.width + bounds.height * bounds.height);
    if (bounds.width < 35 || bounds.height < 35) return null;

    final double shortSide = math.min(bounds.width, bounds.height);
    double rectangleError = 0;
    double ellipseError = 0;
    final Offset center = bounds.center;
    final double radiusX = bounds.width / 2;
    final double radiusY = bounds.height / 2;
    for (final Offset point in points) {
      final double edgeDistance = math.min(
        math.min(
            (point.dx - bounds.left).abs(), (point.dx - bounds.right).abs()),
        math.min(
            (point.dy - bounds.top).abs(), (point.dy - bounds.bottom).abs()),
      );
      rectangleError += edgeDistance / shortSide;
      final double normalizedX = (point.dx - center.dx) / radiusX;
      final double normalizedY = (point.dy - center.dy) / radiusY;
      ellipseError +=
          (math.sqrt(normalizedX * normalizedX + normalizedY * normalizedY) - 1)
              .abs();
    }
    rectangleError /= points.length;
    ellipseError /= points.length;
    final bool hasRectangleCorners = _hasRectangleCorners(points, bounds);

    if (hasRectangleCorners &&
        rectangleError <= 0.16 &&
        rectangleError <= ellipseError * 0.9) {
      return _rectangleShape(bounds, rawPoints);
    }

    final List<InkPoint>? circularArc =
        _recognizeCircularArc(points, rawPoints);
    if (circularArc != null) return circularArc;

    final bool closed =
        diagonal >= 35 && directDistance <= math.max(90, diagonal * 0.55);
    if (closed && ellipseError <= 0.4) {
      return _shapePoints(
        List<Offset>.generate(65, (int index) {
          final double angle = math.pi * 2 * index / 64;
          return Offset(
            center.dx + math.cos(angle) * radiusX,
            center.dy + math.sin(angle) * radiusY,
          );
        }),
        rawPoints,
      );
    }
    if (closed && hasRectangleCorners && rectangleError <= 0.22) {
      return _rectangleShape(bounds, rawPoints);
    }
    return null;
  }

  List<InkPoint> _rectangleShape(Rect bounds, List<InkPoint> rawPoints) =>
      _shapePoints(
        <Offset>[
          bounds.topLeft,
          bounds.topRight,
          bounds.bottomRight,
          bounds.bottomLeft,
          bounds.topLeft,
        ],
        rawPoints,
      );

  bool _hasRectangleCorners(List<Offset> points, Rect bounds) {
    final double tolerance =
        math.max(20, math.min(bounds.width, bounds.height) * 0.16);
    return <Offset>[
      bounds.topLeft,
      bounds.topRight,
      bounds.bottomRight,
      bounds.bottomLeft,
    ].every(
      (Offset corner) => points.any(
        (Offset point) => (point - corner).distance <= tolerance,
      ),
    );
  }

  List<InkPoint>? _recognizeCircularArc(
    List<Offset> points,
    List<InkPoint> rawPoints,
  ) {
    if (points.length < 6) return null;
    final Offset first = points.first;
    final Offset second = points[points.length ~/ 3];
    final Offset third = points[(points.length * 2) ~/ 3];
    final double determinant = 2 *
        (first.dx * (second.dy - third.dy) +
            second.dx * (third.dy - first.dy) +
            third.dx * (first.dy - second.dy));
    if (determinant.abs() < 1) return null;
    final double firstLength = first.dx * first.dx + first.dy * first.dy;
    final double secondLength = second.dx * second.dx + second.dy * second.dy;
    final double thirdLength = third.dx * third.dx + third.dy * third.dy;
    final Offset center = Offset(
      (firstLength * (second.dy - third.dy) +
              secondLength * (third.dy - first.dy) +
              thirdLength * (first.dy - second.dy)) /
          determinant,
      (firstLength * (third.dx - second.dx) +
              secondLength * (first.dx - third.dx) +
              thirdLength * (second.dx - first.dx)) /
          determinant,
    );
    final double radius = (first - center).distance;
    if (radius < 20 || !radius.isFinite) return null;

    double radialError = 0;
    double signedSweep = 0;
    double previousAngle =
        math.atan2(points.first.dy - center.dy, points.first.dx - center.dx);
    for (final Offset point in points) {
      radialError += ((point - center).distance - radius).abs() / radius;
      final double angle =
          math.atan2(point.dy - center.dy, point.dx - center.dx);
      double delta = angle - previousAngle;
      while (delta > math.pi) {
        delta -= math.pi * 2;
      }
      while (delta < -math.pi) {
        delta += math.pi * 2;
      }
      signedSweep += delta;
      previousAngle = angle;
    }
    radialError /= points.length;
    if (radialError > 0.12 || signedSweep.abs() < math.pi * 0.7) {
      return null;
    }
    return _shapePoints(
      List<Offset>.generate(65, (int index) {
        final double angle = math.pi * 2 * index / 64;
        return Offset(
          center.dx + math.cos(angle) * radius,
          center.dy + math.sin(angle) * radius,
        );
      }),
      rawPoints,
    );
  }

  List<InkPoint>? _recognizeArrow(
    List<Offset> points,
    List<InkPoint> rawPoints,
    double pathLength,
  ) {
    if (points.length < 5) return null;
    final Offset start = points.first;
    double shaftLength = 0;
    for (int index = 1; index < points.length; index++) {
      final double distance = (points[index] - start).distance;
      shaftLength = math.max(shaftLength, distance);
    }
    final int tipIndex = points.indexWhere(
      (Offset point) => (point - start).distance >= shaftLength * 0.98,
    );
    if (tipIndex >= 0) shaftLength = (points[tipIndex] - start).distance;
    if (shaftLength < 55 || tipIndex < 1 || tipIndex >= points.length - 2) {
      return null;
    }
    double shaftPath = 0;
    double shaftError = 0;
    final Offset tip = points[tipIndex];
    final Offset direction = (tip - start) / shaftLength;
    final Offset perpendicular = Offset(-direction.dy, direction.dx);
    for (int index = 1; index <= tipIndex; index++) {
      shaftPath += (points[index] - points[index - 1]).distance;
      shaftError = math.max(
        shaftError,
        ((points[index] - start).dx * direction.dy -
                (points[index] - start).dy * direction.dx)
            .abs(),
      );
    }
    final double headPath = pathLength - shaftPath;
    if (shaftPath / shaftLength > 1.4 ||
        shaftError > math.max(16, shaftLength * 0.09) ||
        headPath < shaftLength * 0.12 ||
        headPath > shaftLength * 1.5) {
      return null;
    }

    double positiveSide = 0;
    double negativeSide = 0;
    for (final Offset point in points.skip(tipIndex + 1)) {
      final Offset fromTip = point - tip;
      final double back =
          -(fromTip.dx * direction.dx + fromTip.dy * direction.dy);
      if (back < shaftLength * 0.04 || back > shaftLength * 0.7) continue;
      final double side =
          fromTip.dx * perpendicular.dx + fromTip.dy * perpendicular.dy;
      positiveSide = math.max(positiveSide, side);
      negativeSide = math.min(negativeSide, side);
    }
    final double minimumSide = math.max(7, shaftLength * 0.035);
    if (positiveSide < minimumSide || negativeSide > -minimumSide) {
      return null;
    }

    final Offset outputStart = rawPoints.first.offset;
    Offset outputTip = outputStart;
    double outputShaftLength = 0;
    for (final InkPoint point in rawPoints.skip(1)) {
      final double distance = (point.offset - outputStart).distance;
      if (distance > outputShaftLength + 0.5) {
        outputShaftLength = distance;
        outputTip = point.offset;
      }
    }
    final Offset outputDirection =
        (outputTip - outputStart) / outputShaftLength;
    final Offset outputPerpendicular =
        Offset(-outputDirection.dy, outputDirection.dx);
    final double headLength =
        (outputShaftLength * 0.24).clamp(24, 96).toDouble();
    final Offset headBase = outputTip - outputDirection * headLength;
    final Offset headOne = headBase + outputPerpendicular * headLength * 0.58;
    final Offset headTwo = headBase - outputPerpendicular * headLength * 0.58;
    return _shapePoints(
      <Offset>[outputStart, outputTip, headOne, outputTip, headTwo],
      rawPoints,
    );
  }

  List<Offset> _resampleOffsets(List<Offset> points, int count) {
    if (points.length < 2 || count <= 2) return List<Offset>.of(points);
    final List<Offset> filtered = <Offset>[points.first];
    for (final Offset point in points.skip(1)) {
      if ((point - filtered.last).distanceSquared >= 0.25) filtered.add(point);
    }
    if (filtered.length < 2) return filtered;
    final List<double> cumulative = <double>[0];
    for (int index = 1; index < filtered.length; index++) {
      cumulative.add(
        cumulative.last + (filtered[index] - filtered[index - 1]).distance,
      );
    }
    final double total = cumulative.last;
    if (total <= 0) return filtered;
    final List<Offset> result = <Offset>[];
    int segment = 1;
    for (int sample = 0; sample < count; sample++) {
      final double target = total * sample / (count - 1);
      while (segment < cumulative.length - 1 && cumulative[segment] < target) {
        segment++;
      }
      final double startDistance = cumulative[segment - 1];
      final double segmentLength = cumulative[segment] - startDistance;
      final double fraction =
          segmentLength <= 0 ? 0 : (target - startDistance) / segmentLength;
      result.add(
        Offset.lerp(filtered[segment - 1], filtered[segment], fraction)!,
      );
    }
    return result;
  }

  Rect _boundsOf(List<Offset> points) {
    double left = points.first.dx;
    double top = points.first.dy;
    double right = left;
    double bottom = top;
    for (final Offset point in points.skip(1)) {
      left = math.min(left, point.dx);
      top = math.min(top, point.dy);
      right = math.max(right, point.dx);
      bottom = math.max(bottom, point.dy);
    }
    return Rect.fromLTRB(left, top, right, bottom);
  }

  List<InkPoint> _shapePoints(
    List<Offset> offsets,
    List<InkPoint> source,
  ) {
    final double pressure = source
            .map((InkPoint point) => point.pressure)
            .reduce((double first, double second) => first + second) /
        source.length;
    final double tilt = source.last.tilt;
    final int firstTime = source.first.timeMicros;
    return List<InkPoint>.generate(offsets.length, (int index) {
      final Offset offset = offsets[index];
      return InkPoint(
        dx: offset.dx.clamp(0, _canvasSize.width).toDouble(),
        dy: offset.dy.clamp(0, _canvasSize.height).toDouble(),
        pressure: pressure,
        tilt: tilt,
        timeMicros: firstTime + index,
      );
    });
  }

  void _beginLasso(Offset position) {
    final Rect? bounds = selectionBounds;
    if (bounds != null && bounds.inflate(18).contains(position)) {
      _selectionDragStart = position;
      _lassoPoints = null;
    } else {
      _selectedStrokeIds.clear();
      _selectedTextBlockIds.clear();
      _selectedImageBlockIds.clear();
      _selectionDragStart = null;
      _lassoPoints = <Offset>[position];
    }
    notifyListeners();
  }

  void _extendLasso(Offset position) {
    final List<Offset>? points = _lassoPoints;
    if (points == null) return;
    if (points.isNotEmpty && (position - points.last).distanceSquared < 4) {
      return;
    }
    points.add(position);
    notifyListeners();
  }

  void _selectInsideLasso() {
    final List<Offset>? polygon = _lassoPoints;
    _selectedStrokeIds.clear();
    _selectedTextBlockIds.clear();
    _selectedImageBlockIds.clear();
    if (polygon == null || polygon.length < 3) return;
    for (final InkStroke stroke in _strokes) {
      if (!layerEditable(stroke.layerId)) continue;
      if (stroke.points.any(
        (InkPoint point) => _pointInPolygon(point.offset, polygon),
      )) {
        _selectedStrokeIds.add(stroke.id);
      }
    }
    final bool alignedToPaper =
        _pdfBackground == null && paperAlignsTypedText(_paperStyle);
    for (final InkTextBlock block in _textBlocks) {
      if (!layerEditable(block.layerId)) continue;
      final Rect bounds = inkTextBlockBounds(block,
          alignedToPaper: alignedToPaper, paper: paper);
      if (_polygonSelectsRect(bounds, polygon)) {
        _selectedTextBlockIds.add(block.id);
      }
    }
    for (final InkImageBlock block in _imageBlocks) {
      if (!layerEditable(block.layerId)) continue;
      if (_polygonSelectsRect(block.bounds, polygon)) {
        _selectedImageBlockIds.add(block.id);
      }
    }
    _expandSelectedGroups();
  }

  void _expandSelectedGroups() {
    final members = <({String id, String? group, String layer, int type})>[
      for (final s in _strokes)
        (id: s.id, group: s.groupId, layer: s.layerId, type: 0),
      for (final b in _textBlocks)
        (id: b.id, group: b.groupId, layer: b.layerId, type: 1),
      for (final b in _imageBlocks)
        (id: b.id, group: b.groupId, layer: b.layerId, type: 2),
    ];
    final selected = selectedObjectIds;
    final groups = members
        .where((m) => selected.contains(m.id))
        .map((m) => m.group)
        .whereType<String>()
        .toSet();
    final blocked = members
        .where((m) => !layerEditable(m.layer))
        .map((m) => m.group)
        .whereType<String>()
        .toSet();
    for (final m in members) {
      if (m.group == null || !groups.contains(m.group)) continue;
      if (blocked.contains(m.group)) {
        _selectedStrokeIds.remove(m.id);
        _selectedTextBlockIds.remove(m.id);
        _selectedImageBlockIds.remove(m.id);
      } else {
        if (m.type == 0) _selectedStrokeIds.add(m.id);
        if (m.type == 1) {
          _selectedTextBlockIds.add(m.id);
        }
        if (m.type == 2) {
          _selectedImageBlockIds.add(m.id);
        }
      }
    }
  }

  void _moveSelection(Offset position) {
    final Offset? start = _selectionDragStart;
    final List<InkStroke>? strokeBefore = _gestureStart;
    final List<InkTextBlock>? textBefore = _gestureTextBlocksStart;
    final List<InkImageBlock>? imageBefore = _gestureImageBlocksStart;
    if (start == null || strokeBefore == null || !hasSelection) return;
    final Offset delta = position - start;
    final bool moved = delta.distanceSquared >= 0.25;
    _strokes
      ..clear()
      ..addAll(strokeBefore.map(
        (InkStroke stroke) => moved && _selectedStrokeIds.contains(stroke.id)
            ? _translateStroke(stroke, delta)
            : stroke,
      ));
    if (textBefore != null) {
      _textBlocks
        ..clear()
        ..addAll(textBefore.map(
          (InkTextBlock block) =>
              moved && _selectedTextBlockIds.contains(block.id)
                  ? block.copyWith(
                      dx: block.dx + delta.dx,
                      dy: block.dy + delta.dy,
                    )
                  : block,
        ));
    }
    if (imageBefore != null) {
      _imageBlocks
        ..clear()
        ..addAll(imageBefore.map(
          (InkImageBlock block) =>
              moved && _selectedImageBlockIds.contains(block.id)
                  ? block.copyWith(
                      dx: block.dx + delta.dx,
                      dy: block.dy + delta.dy,
                    )
                  : block,
        ));
    }
    _gestureChanged = moved;
    notifyListeners();
  }

  InkStroke _translateStroke(
    InkStroke stroke,
    Offset delta, {
    String? id,
  }) =>
      InkStroke(
        id: id ?? stroke.id,
        colorValue: stroke.colorValue,
        width: stroke.width,
        style: stroke.style,
        brush: stroke.brush,
        zIndex: stroke.zIndex,
        layerId: id == null ? stroke.layerId : activeLayerId,
        groupId: id == null ? stroke.groupId : _copyGroup(stroke.groupId),
        points: stroke.points
            .map((InkPoint point) => InkPoint(
                  dx: point.dx + delta.dx,
                  dy: point.dy + delta.dy,
                  pressure: point.pressure,
                  tilt: point.tilt,
                  timeMicros: point.timeMicros,
                ))
            .toList(),
      );

  InkTextBlock _copyTextBlock(
    InkTextBlock block, {
    required String id,
    required Offset delta,
  }) =>
      InkTextBlock(
        layerId: activeLayerId,
        groupId: _copyGroup(block.groupId),
        id: id,
        text: block.text,
        dx: block.dx + delta.dx,
        dy: block.dy + delta.dy,
        width: block.width,
        fontSize: block.fontSize,
        colorValue: block.colorValue,
        fontFamily: block.fontFamily,
        bold: block.bold,
        italic: block.italic,
        alignment: block.alignment,
        backgroundColorValue: block.backgroundColorValue,
        hasBorder: block.hasBorder,
      );

  InkImageBlock _copyImageBlock(
    InkImageBlock block, {
    required String id,
    required Offset delta,
  }) =>
      InkImageBlock(
        layerId: activeLayerId,
        groupId: _copyGroup(block.groupId),
        id: id,
        assetId: block.assetId,
        sourceName: block.sourceName,
        formula: block.formula,
        dx: block.dx + delta.dx,
        dy: block.dy + delta.dy,
        width: block.width,
        height: block.height,
        rotation: block.rotation,
      );

  Rect? _calculateSelectionBounds() {
    if (!hasSelection) return null;
    Rect? combined;

    void include(Rect bounds) {
      combined = combined == null ? bounds : combined!.expandToInclude(bounds);
    }

    for (final InkStroke stroke in _strokes) {
      if (!_selectedStrokeIds.contains(stroke.id)) continue;
      double? left;
      double? top;
      double? right;
      double? bottom;
      for (final InkPoint point in stroke.points) {
        left = left == null || point.dx < left ? point.dx : left;
        top = top == null || point.dy < top ? point.dy : top;
        right = right == null || point.dx > right ? point.dx : right;
        bottom = bottom == null || point.dy > bottom ? point.dy : bottom;
      }
      if (left != null && top != null && right != null && bottom != null) {
        include(
          Rect.fromLTRB(left, top, right, bottom).inflate(stroke.width / 2 + 8),
        );
      }
    }
    final bool alignedToPaper =
        _pdfBackground == null && paperAlignsTypedText(_paperStyle);
    for (final InkTextBlock block in _textBlocks) {
      if (!_selectedTextBlockIds.contains(block.id)) continue;
      include(
        inkTextBlockBounds(block, alignedToPaper: alignedToPaper, paper: paper)
            .inflate(8),
      );
    }
    for (final InkImageBlock block in _imageBlocks) {
      if (_selectedImageBlockIds.contains(block.id)) {
        include(rotatedImageBounds(block).inflate(8));
      }
    }
    return combined;
  }

  bool _polygonSelectsRect(Rect bounds, List<Offset> polygon) {
    if (_pointInPolygon(bounds.center, polygon)) return true;
    if (polygon.any(bounds.contains)) return true;
    return <Offset>[
      bounds.topLeft,
      bounds.topRight,
      bounds.bottomLeft,
      bounds.bottomRight,
    ].any((Offset corner) => _pointInPolygon(corner, polygon));
  }

  bool _pointInPolygon(Offset point, List<Offset> polygon) {
    bool inside = false;
    int previousIndex = polygon.length - 1;
    for (int index = 0; index < polygon.length; index++) {
      final Offset current = polygon[index];
      final Offset previous = polygon[previousIndex];
      final bool crosses =
          (current.dy > point.dy) != (previous.dy > point.dy) &&
              point.dx <
                  (previous.dx - current.dx) *
                          (point.dy - current.dy) /
                          (previous.dy - current.dy) +
                      current.dx;
      if (crosses) inside = !inside;
      previousIndex = index;
    }
    return inside;
  }

  void _sanitizeSelection() {
    final Set<String> currentStrokeIds = _strokes
        .where((s) => layerEditable(s.layerId))
        .map((InkStroke stroke) => stroke.id)
        .toSet();
    _selectedStrokeIds.removeWhere(
      (String strokeId) => !currentStrokeIds.contains(strokeId),
    );
    final Set<String> currentTextIds = _textBlocks
        .where((b) => layerEditable(b.layerId))
        .map((InkTextBlock block) => block.id)
        .toSet();
    _selectedTextBlockIds.removeWhere(
      (String blockId) => !currentTextIds.contains(blockId),
    );
    final Set<String> currentImageIds = _imageBlocks
        .where((b) => layerEditable(b.layerId))
        .map((InkImageBlock block) => block.id)
        .toSet();
    _selectedImageBlockIds.removeWhere(
      (String blockId) => !currentImageIds.contains(blockId),
    );
  }

  bool _isDrawingDevice(PointerEvent event) {
    return event.kind == PointerDeviceKind.stylus ||
        event.kind == PointerDeviceKind.invertedStylus ||
        ((tool == EditorTool.lasso || allowMouseDrawing) &&
            event.kind == PointerDeviceKind.mouse);
  }

  bool _isStylusEraserGesture(PointerEvent event) {
    if (event.kind == PointerDeviceKind.invertedStylus) return true;
    if (event.kind != PointerDeviceKind.stylus) return false;
    const int stylusButtons = kPrimaryStylusButton | kSecondaryStylusButton;
    return event.buttons & stylusButtons != 0;
  }

  bool _insideCanvas(Offset position) =>
      position.dx >= 0 &&
      position.dy >= 0 &&
      position.dx <= _canvasSize.width &&
      position.dy <= _canvasSize.height;

  InkPoint _pointFromEvent(PointerEvent event) {
    final double range = event.pressureMax - event.pressureMin;
    final double normalized =
        range > 0.0001 ? (event.pressure - event.pressureMin) / range : 0.5;
    return _snapToRuler(InkPoint(
      dx: event.localPosition.dx,
      dy: event.localPosition.dy,
      pressure: event.kind == PointerDeviceKind.stylus
          ? (_strokeResponse?.map(normalized) ??
              normalized.clamp(.05, 1).toDouble())
          : normalized.clamp(.05, 1).toDouble(),
      tilt: event.tilt,
      timeMicros: event.timeStamp.inMicroseconds,
    ));
  }

  InkPoint _snapToRuler(InkPoint point) {
    if (!showRuler) return point;
    final double dx = point.dx - rulerPosition.dx;
    final double dy = point.dy - rulerPosition.dy;
    final double nx = -math.sin(rulerAngle);
    final double ny = math.cos(rulerAngle);
    final double dist = dx * nx + dy * ny;
    const double halfWidth = 80.0 / 2;
    const double snapDist = 45.0;

    double? targetDist;
    if ((dist - halfWidth).abs() < snapDist) {
      targetDist = halfWidth;
    } else if ((dist + halfWidth).abs() < snapDist) {
      targetDist = -halfWidth;
    }
    if (targetDist != null) {
      final double move = targetDist - dist;
      return InkPoint(
        dx: point.dx + move * nx,
        dy: point.dy + move * ny,
        pressure: point.pressure,
        tilt: point.tilt,
        timeMicros: point.timeMicros,
      );
    }
    return point;
  }

  InkPoint _stabilizedPreviewPoint(InkPoint raw, InkPoint previous) {
    final double baseAlpha = switch (_effectiveStabilization) {
      StrokeStabilization.off => 1,
      StrokeStabilization.light => 0.72,
      StrokeStabilization.medium => 0.5,
      StrokeStabilization.strong => 0.32,
    };
    if (baseAlpha == 1 ||
        (tool != EditorTool.pen && tool != EditorTool.highlighter)) {
      return raw;
    }
    final double distance = (raw.offset - previous.offset).distance;
    final double speedBoost = (distance / 28).clamp(0, 0.28).toDouble();
    final double alpha = (baseAlpha + speedBoost).clamp(0, 1).toDouble();
    return InkPoint(
      dx: previous.dx + (raw.dx - previous.dx) * alpha,
      dy: previous.dy + (raw.dy - previous.dy) * alpha,
      pressure: raw.pressure,
      tilt: raw.tilt,
      timeMicros: raw.timeMicros,
    );
  }

  List<InkPoint> _smoothStroke(List<InkPoint> rawPoints) {
    if (_effectiveStabilization == StrokeStabilization.off ||
        rawPoints.length < 3) {
      return List<InkPoint>.of(rawPoints);
    }
    final int radius = switch (_effectiveStabilization) {
      StrokeStabilization.off => 0,
      StrokeStabilization.light => 1,
      StrokeStabilization.medium => 2,
      StrokeStabilization.strong => 3,
    };
    final double blend = switch (_effectiveStabilization) {
      StrokeStabilization.off => 0,
      StrokeStabilization.light => 0.35,
      StrokeStabilization.medium => 0.58,
      StrokeStabilization.strong => 0.78,
    };
    final List<InkPoint> smoothed = <InkPoint>[rawPoints.first];
    for (int index = 1; index < rawPoints.length - 1; index++) {
      double dx = 0;
      double dy = 0;
      double totalWeight = 0;
      final int start = math.max(0, index - radius);
      final int end = math.min(rawPoints.length - 1, index + radius);
      for (int neighbor = start; neighbor <= end; neighbor++) {
        final double weight =
            (radius + 1 - (neighbor - index).abs()).toDouble();
        dx += rawPoints[neighbor].dx * weight;
        dy += rawPoints[neighbor].dy * weight;
        totalWeight += weight;
      }
      final InkPoint original = rawPoints[index];
      final double averageDx = dx / totalWeight;
      final double averageDy = dy / totalWeight;
      smoothed.add(InkPoint(
        dx: original.dx + (averageDx - original.dx) * blend,
        dy: original.dy + (averageDy - original.dy) * blend,
        pressure: original.pressure,
        tilt: original.tilt,
        timeMicros: original.timeMicros,
      ));
    }
    smoothed.add(rawPoints.last);
    return smoothed;
  }

  void _eraseAt(Offset position) {
    final List<InkStroke> next = <InkStroke>[];
    bool changed = false;
    for (final InkStroke stroke in _strokes) {
      final List<InkStroke>? fragments = _eraseStroke(stroke, position);
      if (fragments == null) {
        next.add(stroke);
      } else {
        changed = true;
        next.addAll(fragments);
      }
    }
    if (!changed) return;
    _strokes
      ..clear()
      ..addAll(next);
    _gestureChanged = true;
    notifyListeners();
  }

  List<InkStroke>? _eraseStroke(InkStroke stroke, Offset center) {
    if (!layerEditable(stroke.layerId)) return null;
    final double radius = eraserRadius + stroke.width / 2;
    final List<List<InkPoint>> sections = <List<InkPoint>>[];
    List<InkPoint> current = <InkPoint>[];
    bool removedPoint = false;

    void finishSection() {
      if (current.length >= 2) sections.add(current);
      current = <InkPoint>[];
    }

    for (final InkPoint point in stroke.points) {
      if ((point.offset - center).distance <= radius) {
        removedPoint = true;
        finishSection();
      } else {
        current.add(point);
      }
    }
    finishSection();
    if (!removedPoint) return null;

    return sections
        .map((List<InkPoint> points) => InkStroke(
              id: _newStrokeId(),
              colorValue: stroke.colorValue,
              width: stroke.width,
              style: stroke.style,
              brush: stroke.brush,
              zIndex: stroke.zIndex,
              layerId: stroke.layerId,
              groupId: stroke.groupId,
              points: points,
            ))
        .toList();
  }

  String _newStrokeId() =>
      '${DateTime.now().microsecondsSinceEpoch}-${_strokeSequence++}';

  _InkState _snapshot({
    List<InkStroke>? strokes,
    List<InkTextBlock>? textBlocks,
    List<InkImageBlock>? imageBlocks,
  }) =>
      _InkState(
        strokes: strokes ?? _strokes,
        paperStyle: _paperStyle,
        paperColorValue: _paperColorValue,
        paper: _paper,
        pdfBackground: _pdfBackground,
        textBlocks: textBlocks ?? _textBlocks,
        imageBlocks: imageBlocks ?? _imageBlocks,
      );

  void _restore(_InkState state) {
    _strokes
      ..clear()
      ..addAll(state.strokes);
    _paperStyle = state.paperStyle;
    _paperColorValue = state.paperColorValue;
    _paper = state.paper;
    _pdfBackground = state.pdfBackground;
    _textBlocks
      ..clear()
      ..addAll(state.textBlocks);
    _imageBlocks
      ..clear()
      ..addAll(state.imageBlocks);
    _selectedImageId = null;
  }

  bool _hasSameStrokeContent(
    List<InkStroke> first,
    List<InkStroke> second,
  ) {
    if (first.length != second.length) return false;
    for (int strokeIndex = 0; strokeIndex < first.length; strokeIndex++) {
      final InkStroke firstStroke = first[strokeIndex];
      final InkStroke secondStroke = second[strokeIndex];
      if (identical(firstStroke, secondStroke)) continue;
      if (firstStroke.id != secondStroke.id ||
          firstStroke.colorValue != secondStroke.colorValue ||
          firstStroke.width != secondStroke.width ||
          firstStroke.style != secondStroke.style ||
          firstStroke.brush != secondStroke.brush ||
          firstStroke.zIndex != secondStroke.zIndex ||
          firstStroke.layerId != secondStroke.layerId ||
          firstStroke.groupId != secondStroke.groupId ||
          firstStroke.points.length != secondStroke.points.length) {
        return false;
      }
      for (int pointIndex = 0;
          pointIndex < firstStroke.points.length;
          pointIndex++) {
        final InkPoint firstPoint = firstStroke.points[pointIndex];
        final InkPoint secondPoint = secondStroke.points[pointIndex];
        if (firstPoint.dx != secondPoint.dx ||
            firstPoint.dy != secondPoint.dy ||
            firstPoint.pressure != secondPoint.pressure ||
            firstPoint.tilt != secondPoint.tilt ||
            firstPoint.timeMicros != secondPoint.timeMicros) {
          return false;
        }
      }
    }
    return true;
  }

  bool _hasSameTextBlockContent(
    List<InkTextBlock> first,
    List<InkTextBlock> second,
  ) {
    if (first.length != second.length) return false;
    for (int index = 0; index < first.length; index++) {
      final InkTextBlock a = first[index];
      final InkTextBlock b = second[index];
      if (!_sameTextBlock(a, b)) {
        return false;
      }
    }
    return true;
  }

  bool _sameTextBlock(InkTextBlock a, InkTextBlock b) =>
      a.layerId == b.layerId &&
      a.groupId == b.groupId &&
      a.id == b.id &&
      a.text == b.text &&
      a.dx == b.dx &&
      a.dy == b.dy &&
      a.width == b.width &&
      a.fontSize == b.fontSize &&
      a.colorValue == b.colorValue &&
      a.fontFamily == b.fontFamily &&
      a.bold == b.bold &&
      a.italic == b.italic &&
      a.alignment == b.alignment &&
      a.backgroundColorValue == b.backgroundColorValue &&
      a.hasBorder == b.hasBorder;

  bool _hasSameImageBlockContent(
    List<InkImageBlock> first,
    List<InkImageBlock> second,
  ) {
    if (first.length != second.length) return false;
    for (int index = 0; index < first.length; index++) {
      final InkImageBlock a = first[index];
      final InkImageBlock b = second[index];
      if (a.id != b.id ||
          a.layerId != b.layerId ||
          a.groupId != b.groupId ||
          a.assetId != b.assetId ||
          a.sourceName != b.sourceName ||
          a.formula != b.formula ||
          a.dx != b.dx ||
          a.dy != b.dy ||
          a.width != b.width ||
          a.height != b.height ||
          a.rotation != b.rotation) {
        return false;
      }
    }
    return true;
  }

  @override
  void dispose() {
    _disposed = true;
    _shapeHoldTimer?.cancel();
    super.dispose();
  }
}

class _InkState {
  _InkState({
    required List<InkStroke> strokes,
    required this.paperStyle,
    required this.paperColorValue,
    required this.paper,
    required this.pdfBackground,
    required List<InkTextBlock> textBlocks,
    required List<InkImageBlock> imageBlocks,
  })  : strokes = List<InkStroke>.unmodifiable(strokes),
        textBlocks = List<InkTextBlock>.unmodifiable(textBlocks),
        imageBlocks = List<InkImageBlock>.unmodifiable(imageBlocks);

  final List<InkStroke> strokes;
  final PaperStyle paperStyle;
  final int paperColorValue;
  final PaperAppearance paper;
  final PdfPageBackground? pdfBackground;
  final List<InkTextBlock> textBlocks;
  final List<InkImageBlock> imageBlocks;
}

class _InkSelectionPayload {
  _InkSelectionPayload({
    required List<InkStroke> strokes,
    required List<InkTextBlock> textBlocks,
    required List<InkImageBlock> imageBlocks,
  })  : strokes = List<InkStroke>.unmodifiable(strokes),
        textBlocks = List<InkTextBlock>.unmodifiable(textBlocks),
        imageBlocks = List<InkImageBlock>.unmodifiable(imageBlocks);

  final List<InkStroke> strokes;
  final List<InkTextBlock> textBlocks;
  final List<InkImageBlock> imageBlocks;

  bool get isEmpty =>
      strokes.isEmpty && textBlocks.isEmpty && imageBlocks.isEmpty;
}

class _InkSelectionClipboard {
  static _InkSelectionPayload? payload;
}
