import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as image_lib;
import 'package:image_picker/image_picker.dart';

import '../model/ink_document.dart';
import '../library/page_bookmarks.dart';
import '../model/notebook_library.dart';
import '../pdf/pdf_page_background_view.dart';
import '../storage/notebook_storage.dart';
import '../sync/back4app_sync_service.dart';
import 'editor_toolbar.dart';
import 'android_editor_workspace.dart';
import 'android_editor_scope.dart';
import 'android_writing_mode.dart';
import '../workspace/page_tools.dart';
import '../workspace/notebook_tabs.dart';
import '../workspace/reading_position.dart';
import 'reading_tools.dart';
import 'desktop_text_entry_surface.dart';
import 'editor_zoom_controls.dart';
import 'ruler_widget.dart';
import 'clipboard_image_reader.dart';
import 'image_crop_dialog.dart';
import 'ink_canvas.dart';
import 'ink_controller.dart';
import 'ink_image_layer.dart';
import 'direct_image_gesture.dart';
import 'ink_text_block_view.dart';
import 'notebook_ink_editor_screen.dart';
import 'text_formatting_toolbar.dart';
import 'zoom_scroll_controller.dart';

enum _ContinuousSaveState { loading, saved, saving, error }

class ContinuousNotebookEditorScreen extends StatefulWidget {
  const ContinuousNotebookEditorScreen({
    required this.storage,
    required this.notebookId,
    required this.notebookTitle,
    required this.initialPageId,
    required this.onSaved,
    required this.onAutoSync,
    required this.onSwitchToSinglePage,
    this.folderId,
    this.pdfAssetId,
    this.rootPagesOnly = false,
    this.scopeTitle,
    super.key,
  });

  final NotebookStorage storage;
  final String notebookId;
  final String notebookTitle;
  final String initialPageId;
  final VoidCallback onSaved;
  final Future<SyncOutcome?> Function() onAutoSync;
  final Future<void> Function(String pageId) onSwitchToSinglePage;
  final String? folderId;
  final String? pdfAssetId;
  final bool rootPagesOnly;
  final String? scopeTitle;

  @override
  State<ContinuousNotebookEditorScreen> createState() =>
      _ContinuousNotebookEditorScreenState();
}

class _ContinuousNotebookEditorScreenState
    extends State<ContinuousNotebookEditorScreen> with WidgetsBindingObserver {
  static const double _pageGap = 22;
  static const double _toolbarClearance = 112;
  static const double _autoAddFooterHeight = 78;
  static const double _autoAddPullThreshold = 72;

  final ZoomScrollController _scrollController = ZoomScrollController();
  final GlobalKey _zoomViewportKey = GlobalKey();
  late final _imageGesture = DirectImageGesture(() {
    if (mounted) setState(() {});
  });
  final Map<int, Offset> _touchPointers = <int, Offset>{};
  final List<_ContinuousPageSession> _sessions = <_ContinuousPageSession>[];
  final Map<String, double> _restoredHorizontalOffsets = <String, double>{};
  final ImagePicker _imagePicker = ImagePicker();
  final PageToolsController _pageTools = PageToolsController();
  WorkspaceTabSession? _tabSession;
  late final ReadingPosition _reading = ReadingPosition(widget.storage,
      'continuous:${widget.notebookId}:${widget.folderId ?? widget.pdfAssetId ?? "root"}');
  Future<void> _loadWithPosition() async {
    final saved = await _reading.load();
    if (!mounted) return;
    // Only restore offsets when opening the saved page; explicit navigation wins.
    if (saved['pageId'] == widget.initialPageId) {
      _zoom = ReadingPosition.number(saved, 'zoom', 1, .25, 4);
      _restoreScrollOffset =
          ReadingPosition.number(saved, 'offset', 0, 0, 10000000);
      final horizontal = saved['horizontal'];
      if (horizontal is Map) {
        for (final key in horizontal.keys.whereType<String>()) {
          final value = horizontal[key];
          if (value is num && value.isFinite) {
            _restoredHorizontalOffsets[key] = value.toDouble().clamp(0, 100000);
          }
        }
      }
    }
    await _load();
  }

  void _rememberView({bool updateTarget = true}) {
    if (_loading || _activeSession == null) return;
    final page = _activeSession!.document;
    if (updateTarget) {
      _tabSession?.visit(NotebookTarget(
          widget.notebookId, '${widget.notebookTitle} / ${page.title}',
          pageId: page.id));
    }
    _reading.update({
      'pageId': page.id,
      'zoom': _zoom,
      'offset': _scrollController.hasClients ? _scrollController.offset : 0,
      'horizontal': {
        for (final s in _sessions)
          if (s.horizontalController.hasClients)
            s.document.id: s.horizontalController.offset
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = WorkspaceTabScope.of(context)?.session;
    if (!identical(next, _tabSession)) {
      _tabSession?.unregister(this);
      _tabSession = next;
      next?.register(this, () async {
        if (_loading ||
            _autoSyncing ||
            _sessions.any((s) => s.controller.isDrawing)) {
          return false;
        }
        if (!await _pageTools.beforeLeave()) return false;
        return _flushAll();
      }, refresh: () async {
        _restoreScrollOffset =
            _scrollController.hasClients ? _scrollController.offset : null;
        _requestedPageId = _activeSession?.document.id;
        for (final session in _sessions) {
          if (session.horizontalController.hasClients) {
            _restoredHorizontalOffsets[session.document.id] =
                session.horizontalController.offset;
          }
        }
        await _load(preserveUnchanged: true);
      });
    }
  }

  bool _loading = true;
  bool _allowPop = false;
  bool _autoSyncing = false;
  bool _addingPage = false;
  bool _resizingPages = false;
  bool _controlPressed = false;
  Object? _error;
  int _activeIndex = 0;
  double _zoom = 1;
  double? _pinchStartDistance;
  double _pinchStartZoom = 1;
  _ContinuousZoomAnchor? _pinchAnchor;
  bool _pinchActive = false;
  bool _initialScrollScheduled = false;
  double? _restoreScrollOffset;
  String? _requestedPageId;
  Timer? _autoSyncTimer;
  double _autoAddPullDistance = 0;

  bool get _isWindows =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  bool get _canAutoAddPage =>
      widget.pdfAssetId == null &&
      (widget.rootPagesOnly || widget.folderId != null);

  _ContinuousPageSession? get _activeSession =>
      _sessions.isEmpty ? null : _sessions[_activeIndex];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    HardwareKeyboard.instance.addHandler(_handleKeyEvent);
    _scrollController.addListener(_rememberView);
    _requestedPageId = widget.initialPageId;
    _autoSyncTimer = Timer.periodic(
      const Duration(seconds: 10),
      (_) => _runAutoSync(),
    );
    _loadWithPosition();
  }

  bool _handleKeyEvent(KeyEvent event) {
    if (!WorkspaceTabScope.isActive(context)) return false;
    final bool pressed = HardwareKeyboard.instance.isControlPressed;
    if (pressed != _controlPressed && mounted) {
      setState(() => _controlPressed = pressed);
    }
    final _ContinuousPageSession? active = _activeSession;
    if (_isWindows &&
        active != null &&
        !active.textFocus.hasFocus &&
        ModalRoute.of(context)?.isCurrent != false &&
        active.controller.hasSelectedImage &&
        nudgeImageWithKey(active.controller, event)) {
      return true;
    }
    if (_isWindows &&
        event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape &&
        active?.activeTextBlockId != null) {
      _finishActiveTextBlock(active!);
      return true;
    }
    if (_isWindows &&
        event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.delete &&
        !(active?.textFocus.hasFocus ?? false) &&
        (active?.controller.hasSelectedImage ?? false)) {
      active!.controller.deleteSelectedImage();
      return true;
    }
    if (_isWindows &&
        event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.keyV &&
        pressed &&
        (!(_activeSession?.textFocus.hasFocus ?? false) ||
            HardwareKeyboard.instance.isShiftPressed)) {
      unawaited(_pasteImage());
      return true;
    }
    return false;
  }

  Future<void> _load({bool preserveUnchanged = false}) async {
    final before = List.of(_sessions);
    final revisions = before.map((s) => s.controller.contentRevision).toList();
    if (mounted && !preserveUnchanged) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final InkLibrary library = await widget.storage.loadLibrary();
      InkNotebook? notebook;
      for (final InkNotebook candidate in library.notebooks) {
        if (candidate.id == widget.notebookId) notebook = candidate;
      }
      if (notebook == null) throw StateError('Caderno não encontrado.');

      final List<_ContinuousPageSession> loaded = <_ContinuousPageSession>[];
      for (final InkPageSummary summary in notebook.pages) {
        final InkDocument document = await widget.storage.loadPage(summary.id);
        final bool included = widget.pdfAssetId != null
            ? document.pdfBackground?.assetId == widget.pdfAssetId
            : widget.folderId != null
                ? document.pdfBackground == null &&
                    summary.folderId == widget.folderId
                : widget.rootPagesOnly
                    ? document.pdfBackground == null && summary.folderId == null
                    : true;
        if (!included) continue;
        final InkController controller = InkController();
        controller.load(
          document.strokes,
          paperStyle: document.paperStyle,
          paperColorValue: document.paperColorValue,
          paper: document.paper,
          pdfBackground: document.pdfBackground,
          textBlocks: document.textBlocks,
          imageBlocks: document.imageBlocks,
          canvasSize: document.canvasSize(),
        );
        loaded.add(_ContinuousPageSession(
          document,
          controller,
          initialHorizontalOffset:
              _restoredHorizontalOffsets.remove(document.id) ?? 0,
        ));
      }
      if (!mounted) {
        for (final _ContinuousPageSession session in loaded) {
          session.dispose();
        }
        return;
      }
      if (preserveUnchanged &&
          (_pinchActive ||
              _sessions.length != before.length ||
              List.generate(
                      before.length,
                      (i) =>
                          !identical(before[i], _sessions[i]) ||
                          before[i].controller.isDrawing ||
                          before[i].dirty ||
                          before[i].controller.contentRevision != revisions[i])
                  .any((v) => v))) {
        for (final session in loaded) {
          session.dispose();
        }
        return; // A pen stroke/edit started during disk reads. Retry next sync.
      }
      if (preserveUnchanged &&
          loaded.length == _sessions.length &&
          List.generate(
                  loaded.length,
                  (i) =>
                      loaded[i].document.hasSameContent(_sessions[i].document))
              .every((same) => same)) {
        for (final session in loaded) {
          session.dispose();
        }
        _restoredHorizontalOffsets.clear();
        setState(() {
          _loading = false;
          _error = null;
        });
        return;
      }
      if (preserveUnchanged) {
        for (var i = 0; i < loaded.length; i++) {
          final old = _sessions
              .where((s) => s.document.id == loaded[i].document.id)
              .firstOrNull;
          if (old != null && old.document.hasSameContent(loaded[i].document)) {
            loaded[i].dispose();
            loaded[i] = old;
          }
        }
        for (final old in _sessions) {
          if (!loaded.contains(old)) old.dispose();
        }
        _sessions.clear();
      } else {
        _disposeSessions();
      }
      _sessions.addAll(loaded);
      for (final _ContinuousPageSession session in _sessions) {
        if (session.listener != null) continue;
        session.listener = () => _onControllerChanged(session);
        session.controller.addListener(session.listener!);
        session.horizontalController.addListener(_rememberView);
      }
      final int requestedIndex = _sessions.indexWhere(
        (_ContinuousPageSession session) =>
            session.document.id == _requestedPageId,
      );
      _activeIndex = requestedIndex < 0 ? 0 : requestedIndex;
      _initialScrollScheduled = false;
      setState(() {
        _loading = false;
        _error = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error;
      });
    }
  }

  void _onControllerChanged(_ContinuousPageSession session) {
    if (!mounted || _loading) return;
    if (session.controller.hasLiveDraft) return;
    setState(() {});
    if (session.controller.isDrawing ||
        session.handledRevision == session.controller.contentRevision) {
      return;
    }
    session.handledRevision = session.controller.contentRevision;
    session.dirty = true;
    session.error = false;
    session.saveDebounce?.cancel();
    session.saveDebounce = Timer(
      const Duration(milliseconds: 450),
      () => _saveSession(session),
    );
  }

  Future<bool> _saveSession(_ContinuousPageSession session) async {
    final Future<bool>? currentSave = session.saveOperation;
    if (currentSave != null) {
      await currentSave;
      if (!session.dirty) return !session.error;
    }
    if (!session.dirty) return !session.error;
    final Future<bool> operation = _performSave(session);
    session.saveOperation = operation;
    final bool saved = await operation;
    if (identical(session.saveOperation, operation)) {
      session.saveOperation = null;
    }
    if (mounted) setState(() {});
    return saved;
  }

  Future<bool> _performSave(_ContinuousPageSession session) async {
    session.dirty = false;
    session.error = false;
    if (mounted) setState(() {});
    final InkDocument current = session.document;
    final InkDocument next = InkDocument(
      id: current.id,
      title: current.title,
      strokes: session.controller.strokes,
      paperStyle: session.controller.paperStyle,
      paperColorValue: session.controller.paperColorValue,
      paper: session.controller.paper,
      pageWidth: current.pageWidth,
      pageHeight: current.pageHeight,
      pdfBackground: session.controller.pdfBackground,
      textBlocks: session.controller.textBlocks,
      imageBlocks: session.controller.imageBlocks,
      updatedAt: DateTime.now().toUtc(),
    );
    try {
      await widget.storage.savePage(widget.notebookId, next);
      session.document = next;
      widget.onSaved();
      if (session.dirty) {
        session.saveDebounce?.cancel();
        session.saveDebounce = Timer(
          const Duration(milliseconds: 150),
          () => _saveSession(session),
        );
      }
      if (mounted) setState(() {});
      return true;
    } catch (_) {
      session.dirty = true;
      session.error = true;
      if (mounted) setState(() {});
      return false;
    }
  }

  Future<bool> _flushAll() async {
    bool saved = true;
    for (final _ContinuousPageSession session in _sessions) {
      session.saveDebounce?.cancel();
      if (!await _saveSession(session)) saved = false;
    }
    return saved;
  }

  Future<void> _runAutoSync() async {
    if (!mounted || !WorkspaceTabScope.isActive(context)) return;
    if (!mounted || _loading || _autoSyncing || _addingPage || _resizingPages) {
      return;
    }
    _autoSyncing = true;
    final List<int> revisions = _sessions
        .map((_ContinuousPageSession session) =>
            session.controller.contentRevision)
        .toList();
    try {
      if (!await _flushAll()) return;
      final SyncOutcome? outcome = await widget.onAutoSync();
      final bool unchanged = _sessions.length == revisions.length &&
          !_sessions.any((_ContinuousPageSession session) =>
              session.controller.isDrawing || session.dirty) &&
          List<bool>.generate(
            revisions.length,
            (int index) =>
                _sessions[index].controller.contentRevision == revisions[index],
          ).every((bool value) => value);
      if (unchanged &&
          !_pinchActive &&
          (outcome == SyncOutcome.downloaded ||
              outcome == SyncOutcome.merged)) {
        _restoreScrollOffset =
            _scrollController.hasClients ? _scrollController.offset : null;
        for (final _ContinuousPageSession session in _sessions) {
          if (session.horizontalController.hasClients) {
            _restoredHorizontalOffsets[session.document.id] =
                session.horizontalController.offset;
          }
        }
        _requestedPageId = _activeSession?.document.id;
        await _load(preserveUnchanged: true);
      }
    } finally {
      _autoSyncing = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _rememberView();
      unawaited(_reading.flush());
    }
    if (state == AppLifecycleState.resumed) _runAutoSync();
  }

  _ContinuousSaveState get _saveState {
    if (_loading) return _ContinuousSaveState.loading;
    if (_sessions.any((_ContinuousPageSession session) => session.error)) {
      return _ContinuousSaveState.error;
    }
    if (_sessions.any((_ContinuousPageSession session) =>
        session.dirty || session.saveOperation != null)) {
      return _ContinuousSaveState.saving;
    }
    return _ContinuousSaveState.saved;
  }

  void _activateSession(int index) {
    if (index == _activeIndex || index < 0 || index >= _sessions.length) {
      return;
    }
    final InkController previous = _sessions[_activeIndex].controller;
    if (previous.isDrawing) return;
    if (previous.hasSelectedImage) {
      previous.selectImage(null, switchTool: false);
    }
    final InkController next = _sessions[index].controller;
    next
      ..selectTool(previous.tool)
      ..selectColor(previous.selectedColor)
      ..setPenStyle(previous.penStyle)
      ..setPenWidth(previous.penWidth)
      ..setPenResponse(previous.effectivePenResponse)
      ..setStrokeStabilization(previous.stabilization)
      ..setEraserRadius(previous.eraserRadius)
      ..setShapeRecognitionEnabled(previous.shapeRecognitionEnabled);
    setState(() => _activeIndex = index);
    _rememberView();
  }

  void _focusTextEditor(_ContinuousPageSession session) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || session.activeTextBlockId == null) return;
      session.textFocus.requestFocus();
    });
  }

  InkTextBlock? _activeTextBlockFor(_ContinuousPageSession session) {
    final String? id = session.activeTextBlockId;
    if (id == null) return null;
    for (final InkTextBlock block in session.controller.textBlocks) {
      if (block.id == id) return block;
    }
    return null;
  }

  void _activateTextBlock(
    _ContinuousPageSession session,
    int index,
    InkTextBlock block, {
    Offset? localPosition,
  }) {
    if (!session.controller.layerEditable(block.layerId)) return;
    if (session.activeTextBlockId != block.id) {
      _discardEmptyActiveTextBlock(session);
    }
    _activateSession(index);
    session.controller.selectTool(EditorTool.text);
    final bool alignedToPaper = session.controller.pdfBackground == null &&
        paperAlignsTypedText(session.controller.paperStyle);
    final InkTextBlock active = session.controller.resizeTextBlock(
      block.id,
      inkTextBlockMaximumWidth(block,
          existingBlocks: session.controller.textBlocks,
          existingImages: session.controller.imageBlocks,
          alignedToPaper: alignedToPaper,
          pageWidth: _sourceSize(session).width,
          paper: session.controller.paper),
    );
    setState(() {
      session.activeTextBlockId = active.id;
      session.textController.value = TextEditingValue(
        text: active.text,
        selection: TextSelection.collapsed(
          offset: localPosition == null
              ? active.text.length
              : inkTextOffsetAt(block, localPosition,
                  alignedToPaper: alignedToPaper,
                  paper: session.controller.paper),
        ),
      );
    });
    _focusTextEditor(session);
  }

  void _startTextAt(_ContinuousPageSession session, int index, Offset position,
      Size pageSize) {
    if (!_isWindows || !(Offset.zero & pageSize).contains(position)) return;
    final controller = session.controller;
    final bool aligned = controller.pdfBackground == null &&
        paperAlignsTypedText(controller.paperStyle);
    InkTextBlock? existing;
    for (final block in controller.visibleTextBlocks.reversed) {
      if (inkTextBlockBounds(block,
              alignedToPaper: aligned, paper: session.controller.paper)
          .contains(position)) {
        existing = block;
        break;
      }
    }
    if (existing == null &&
        controller.imageBlocks
            .any((image) => image.bounds.contains(position))) {
      return;
    }
    _activateSession(index);
    controller.selectTool(EditorTool.text);
    if (existing != null) {
      _activateTextBlock(session, index, existing,
          localPosition: position - Offset(existing.dx, existing.dy));
    } else {
      _createTextBlock(session, index, position, pageSize);
    }
  }

  void _createTextBlock(
    _ContinuousPageSession session,
    int index,
    Offset position,
    Size pageSize,
  ) {
    if (!_isWindows ||
        session.controller.tool != EditorTool.text ||
        !session.controller.canCreateObjects) {
      return;
    }
    _discardEmptyActiveTextBlock(session);
    final bool alignToPaper = session.controller.pdfBackground == null &&
        paperAlignsTypedText(session.controller.paperStyle);
    final InkTextPlacement? placement = findAvailableTextPlacement(
        desiredPosition: position,
        pageSize: pageSize,
        paperStyle: session.controller.paperStyle,
        alignedToPaper: alignToPaper,
        existingBlocks: session.controller.textBlocks,
        existingImages: session.controller.imageBlocks,
        paper: session.controller.paper);
    if (placement == null) {
      _showTextPlacementBlocked();
      return;
    }
    final InkTextBlock block = session.controller.addTextBlock(
      placement.position,
      pageWidth: pageSize.width,
      preferredWidth: placement.width,
    );
    _activateTextBlock(session, index, block);
  }

  void _discardEmptyActiveTextBlock(_ContinuousPageSession session) {
    final String? blockId = session.activeTextBlockId;
    if (blockId == null) return;
    InkTextBlock? active;
    for (final InkTextBlock block in session.controller.textBlocks) {
      if (block.id == blockId) active = block;
    }
    if (active == null || active.text.trim().isNotEmpty) return;
    session.activeTextBlockId = null;
    session.textController.clear();
    session.controller.removeTextBlock(blockId);
  }

  void _showTextPlacementBlocked({bool growing = false}) {
    if (!mounted) return;
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        duration: const Duration(seconds: 2),
        content: Text(
          growing
              ? 'Não há espaço para outra linha aqui. Escolha outro ponto.'
              : 'Esse espaço já tem texto. Escolha outro ponto ou edite o texto existente.',
        ),
      ));
  }

  void _updateActiveText(_ContinuousPageSession session, String text) {
    final String? blockId = session.activeTextBlockId;
    if (blockId == null) return;
    InkTextBlock? current;
    for (final InkTextBlock block in session.controller.textBlocks) {
      if (block.id == blockId) current = block;
    }
    if (current == null) return;
    final bool alignedToPaper = session.controller.pdfBackground == null &&
        paperAlignsTypedText(session.controller.paperStyle);
    final InkTextBlock candidate = current.copyWith(text: text);
    if (typedTextWouldOverlap(
        candidate: candidate,
        existingBlocks: session.controller.textBlocks,
        existingImages: session.controller.imageBlocks,
        alignedToPaper: alignedToPaper,
        paper: session.controller.paper)) {
      session.textController.value = TextEditingValue(
        text: current.text,
        selection: TextSelection.collapsed(offset: current.text.length),
      );
      _showTextPlacementBlocked(growing: true);
      return;
    }
    session.controller.updateTextBlock(blockId, text);
  }

  void _applyActiveTextFormatting(
    _ContinuousPageSession session,
    InkTextBlock candidate,
  ) {
    final InkTextBlock? current = _activeTextBlockFor(session);
    if (current == null || current.id != candidate.id) return;
    final bool alignedToPaper = session.controller.pdfBackground == null &&
        paperAlignsTypedText(session.controller.paperStyle);
    if (typedTextWouldOverlap(
        candidate: candidate,
        existingBlocks: session.controller.textBlocks,
        existingImages: session.controller.imageBlocks,
        alignedToPaper: alignedToPaper,
        paper: session.controller.paper)) {
      _showTextPlacementBlocked(growing: true);
      return;
    }
    session.controller.updateTextBlockFormatting(
      current.id,
      fontSize: candidate.fontSize,
      colorValue: candidate.colorValue,
      fontFamily: candidate.fontFamily,
      bold: candidate.bold,
      italic: candidate.italic,
      alignment: candidate.alignment,
      backgroundColorValue: candidate.backgroundColorValue,
      hasBorder: candidate.hasBorder,
    );
    _focusTextEditor(session);
  }

  void _resizeActiveTextBlock(
    _ContinuousPageSession session,
    double requestedWidth,
  ) {
    final InkTextBlock? current = _activeTextBlockFor(session);
    if (current == null) return;
    final bool alignedToPaper = session.controller.pdfBackground == null &&
        paperAlignsTypedText(session.controller.paperStyle);
    final double maximum = inkTextBlockMaximumWidth(current,
        existingBlocks: session.controller.textBlocks,
        existingImages: session.controller.imageBlocks,
        alignedToPaper: alignedToPaper,
        pageWidth: _sourceSize(session).width,
        paper: session.controller.paper);
    final double width =
        requestedWidth.clamp(inkMinimumTextBlockWidth, maximum).toDouble();
    session.controller.resizeTextBlock(current.id, width);
    _focusTextEditor(session);
  }

  void _applyListStyle(
    _ContinuousPageSession session,
    InkTextListStyle style,
  ) {
    if (_activeTextBlockFor(session) == null) return;
    final TextEditingValue next =
        applyInkTextListStyle(session.textController.value, style);
    session.textController.value = next;
    _updateActiveText(session, next.text);
    _focusTextEditor(session);
  }

  void _beginMoveTextBlock(
    _ContinuousPageSession session,
    InkTextBlock block,
  ) {
    if (session.activeTextBlockId != null &&
        session.activeTextBlockId != block.id) {
      _finishActiveTextBlock(session);
    }
    session.movingTextBlockId = block.id;
    session.textMoveOrigin = Offset(block.dx, block.dy);
    session.textMoveDelta = Offset.zero;
    session.controller.beginTextBlockTransform(block.id);
  }

  void _moveTextBlock(
    _ContinuousPageSession session,
    InkTextBlock original,
    Offset delta,
  ) {
    if (session.movingTextBlockId != original.id ||
        session.textMoveOrigin == null) {
      return;
    }
    session.textMoveDelta += delta;
    final Size pageSize = _sourceSize(session);
    final bool alignedToPaper = session.controller.pdfBackground == null &&
        paperAlignsTypedText(session.controller.paperStyle);
    final Offset raw = session.textMoveOrigin! + session.textMoveDelta;
    final double occupiedWidth = math.max(
        inkMinimumTextBlockWidth,
        inkTextBlockBounds(original,
                alignedToPaper: alignedToPaper, paper: session.controller.paper)
            .width);
    final double dx = raw.dx
        .clamp(24, math.max(24, pageSize.width - occupiedWidth - 24))
        .toDouble();
    final double dy = alignedToPaper
        ? snapTypedTextTopToPaper(raw.dy, session.controller.paperStyle,
            fontSize: original.fontSize,
            minTop: 24,
            maxTop: math.max(24, pageSize.height - 72),
            paper: session.controller.paper)
        : raw.dy.clamp(24, math.max(24, pageSize.height - 72)).toDouble();
    final InkTextBlock candidate = original.copyWith(
        dx: dx,
        dy: dy,
        width: math.min(original.width, pageSize.width - dx - 24));
    if (typedTextWouldOverlap(
        candidate: candidate,
        existingBlocks: session.controller.textBlocks,
        existingImages: session.controller.imageBlocks,
        alignedToPaper: alignedToPaper,
        paper: session.controller.paper)) {
      return;
    }
    session.controller
        .moveTextBlock(original.id, Offset(dx, dy), width: candidate.width);
  }

  void _endMoveTextBlock(_ContinuousPageSession session) {
    session
      ..movingTextBlockId = null
      ..textMoveOrigin = null
      ..textMoveDelta = Offset.zero;
    session.controller.endTextBlockTransform();
  }

  void _cancelMoveTextBlock(_ContinuousPageSession session) {
    session
      ..movingTextBlockId = null
      ..textMoveOrigin = null
      ..textMoveDelta = Offset.zero;
    session.controller.cancelTextBlockTransform();
  }

  void _deleteActiveTextBlock(_ContinuousPageSession session) {
    final String? blockId = session.activeTextBlockId;
    if (blockId == null) return;
    session.activeTextBlockId = null;
    session.textFocus.unfocus();
    session.textController.clear();
    session.controller.removeTextBlock(blockId);
  }

  void _finishActiveTextBlock(_ContinuousPageSession session) {
    final String? blockId = session.activeTextBlockId;
    if (blockId == null) return;
    InkTextBlock? block;
    for (final InkTextBlock candidate in session.controller.textBlocks) {
      if (candidate.id == blockId) block = candidate;
    }
    setState(() => session.activeTextBlockId = null);
    session.textFocus.unfocus();
    session.textController.clear();
    if (block != null && block.text.trim().isEmpty) {
      session.controller.removeTextBlock(blockId);
    }
  }

  Future<void> _confirmClear() async {
    final _ContinuousPageSession? session = _activeSession;
    if (session == null) return;
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('Limpar esta página?'),
        content: const Text(
          'Todos os traços e textos desta página serão removidos. Você ainda poderá usar Desfazer.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Limpar'),
          ),
        ],
      ),
    );
    if (confirmed ?? false) session.controller.clear();
  }

  Future<void> _flushAndPop() async {
    if (!await _pageTools.beforeLeave()) return;
    if (!await _flushAll() || !mounted) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Não foi possível salvar o caderno.')),
        );
      }
      return;
    }
    setState(() => _allowPop = true);
    Navigator.of(context).pop(true);
  }

  Future<void> _switchToSinglePage() async {
    if (!await _pageTools.beforeLeave()) return;
    final String? pageId = _activeSession?.document.id;
    if (pageId == null || !await _flushAll() || !mounted) return;
    final NotebookStorage storage = widget.storage;
    final String notebookId = widget.notebookId;
    final String notebookTitle = widget.notebookTitle;
    final VoidCallback onSaved = widget.onSaved;
    final Future<SyncOutcome?> Function() onAutoSync = widget.onAutoSync;
    final Future<void> Function(String pageId) onSwitchToSinglePage =
        widget.onSwitchToSinglePage;
    final String? folderId = widget.folderId;
    final String? pdfAssetId = widget.pdfAssetId;
    final bool rootPagesOnly = widget.rootPagesOnly;
    final String? scopeTitle = widget.scopeTitle;

    Widget buildContinuous(String targetPageId) =>
        ContinuousNotebookEditorScreen(
          storage: storage,
          notebookId: notebookId,
          notebookTitle: notebookTitle,
          initialPageId: targetPageId,
          onSaved: onSaved,
          onAutoSync: onAutoSync,
          onSwitchToSinglePage: onSwitchToSinglePage,
          folderId: folderId,
          pdfAssetId: pdfAssetId,
          rootPagesOnly: rootPagesOnly,
          scopeTitle: scopeTitle,
        );

    await widget.onSwitchToSinglePage(pageId);
    if (!mounted) return;
    setState(() => _allowPop = true);
    await Navigator.of(context).pushReplacement<void, void>(
      MaterialPageRoute<void>(
        builder: (BuildContext context) => NotebookInkEditorScreen(
          storage: widget.storage,
          notebookId: widget.notebookId,
          notebookTitle: widget.notebookTitle,
          pageId: pageId,
          onSaved: widget.onSaved,
          onAutoSync: widget.onAutoSync,
          onSwitchToContinuousPage: (String targetPageId) async {
            await storage.setNotebookViewMode(
              notebookId,
              NotebookViewMode.continuousVertical,
            );
            onSaved();
          },
          continuousEditorBuilder: buildContinuous,
        ),
      ),
    );
  }

  double _pageStart(int index, double viewportWidth, {double? zoom}) {
    double offset = 0;
    for (int pageIndex = 0; pageIndex < index; pageIndex++) {
      offset +=
          _displaySize(_sessions[pageIndex], viewportWidth, zoom: zoom).height +
              _pageGap +
              38;
    }
    return offset;
  }

  Future<void> _changePageSizes() async {
    final _ContinuousPageSession? active = _activeSession;
    if (active == null || active.document.pdfBackground != null) return;
    final List<_ContinuousResizePageOption> options = _sessions
        .where((_ContinuousPageSession session) =>
            session.document.pdfBackground == null)
        .map(
          (_ContinuousPageSession session) => _ContinuousResizePageOption(
            id: session.document.id,
            title: session.document.title,
            size: session.document.canvasSize(),
          ),
        )
        .toList();
    final _ContinuousResizeRequest? request =
        await showDialog<_ContinuousResizeRequest>(
      context: context,
      builder: (BuildContext context) => _ContinuousPageSizeDialog(
        pages: options,
        activePageId: active.document.id,
      ),
    );
    if (request == null || !mounted) return;

    setState(() => _resizingPages = true);
    if (!await _flushAll()) {
      if (!mounted) return;
      setState(() => _resizingPages = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Não foi possível salvar antes de alterar o tamanho.'),
        ),
      );
      return;
    }
    if (!mounted) return;

    final double viewportWidth = MediaQuery.sizeOf(context).width;
    final double oldOffset =
        _scrollController.hasClients ? _scrollController.offset : 0;
    final double positionInsideActive =
        oldOffset - _pageStart(_activeIndex, viewportWidth);
    final DateTime updatedAt = DateTime.now().toUtc();
    try {
      for (final _ContinuousPageSession session in _sessions) {
        if (!request.pageIds.contains(session.document.id)) continue;
        await widget.storage.resizePage(
          widget.notebookId,
          session.document.id,
          request.size.width,
          request.size.height,
        );
        final InkDocument current = session.document;
        final InkDocument resized = InkDocument(
          id: current.id,
          title: current.title,
          strokes: current.strokes,
          paperStyle: current.paperStyle,
          paperColorValue: current.paperColorValue,
          paper: current.paper,
          pageWidth: request.size.width,
          pageHeight: request.size.height,
          pdfBackground: current.pdfBackground,
          textBlocks: current.textBlocks,
          imageBlocks: current.imageBlocks,
          updatedAt: updatedAt,
        );
        session.document = resized;
        session.controller.load(
          resized.strokes,
          paperStyle: resized.paperStyle,
          paperColorValue: resized.paperColorValue,
          paper: resized.paper,
          pdfBackground: resized.pdfBackground,
          textBlocks: resized.textBlocks,
          imageBlocks: resized.imageBlocks,
          canvasSize: resized.canvasSize(),
        );
      }
      widget.onSaved();
      if (!mounted) return;
      setState(() => _resizingPages = false);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_scrollController.hasClients) return;
        final double target =
            _pageStart(_activeIndex, viewportWidth) + positionInsideActive;
        _scrollController.jumpTo(
          target
              .clamp(0, _scrollController.position.maxScrollExtent)
              .toDouble(),
        );
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _resizingPages = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Não foi possível alterar o tamanho.')),
      );
    }
  }

  _ContinuousZoomAnchor? _captureZoomAnchor(Offset focal, double width) {
    if (_sessions.isEmpty || !_scrollController.hasClients) return null;
    final contentY = _scrollController.anchorOffset + focal.dy;
    var index = 0;
    while (index + 1 < _sessions.length &&
        _pageStart(index + 1, width) <= contentY) {
      index++;
    }
    final size = _displaySize(_sessions[index], width);
    final horizontal = _sessions[index].horizontalController;
    final available = math.max(160.0, width - 36);
    final left =
        (width - available) / 2 + math.max(0.0, (available - size.width) / 2);
    return _ContinuousZoomAnchor(
        index,
        Offset(
          (focal.dx -
                  left +
                  (horizontal.hasClients ? horizontal.anchorOffset : 0)) /
              size.width,
          (contentY - _pageStart(index, width) - _pageGap / 2 - 38) /
              size.height,
        ));
  }

  void _setZoom(double value,
      {double? focalY, Offset? focalPoint, _ContinuousZoomAnchor? anchor}) {
    final box =
        _zoomViewportKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !_scrollController.hasClients) return;
    final double next = value.clamp(0.25, 3).toDouble();
    final focal =
        focalPoint ?? Offset(box.size.width / 2, focalY ?? box.size.height / 2);
    final target = anchor ?? _captureZoomAnchor(focal, box.size.width);
    if (target == null || target.index >= _sessions.length) return;
    final size =
        _displaySize(_sessions[target.index], box.size.width, zoom: next);
    final vertical = _pageStart(target.index, box.size.width, zoom: next) +
        _pageGap / 2 +
        38 +
        target.point.dy * size.height -
        focal.dy;
    final available = math.max(160.0, box.size.width - 36);
    final left = (box.size.width - available) / 2 +
        math.max(0.0, (available - size.width) / 2);
    final horizontal = target.point.dx * size.width + left - focal.dx;
    final horizontalController = _sessions[target.index].horizontalController;
    if (next == _zoom && !_scrollController.hasPendingZoom) {
      // Translation without resizing can use the current layout's limits.
      if (anchor != null) {
        _scrollController.jumpTo(vertical
            .clamp(0, _scrollController.position.maxScrollExtent)
            .toDouble());
        if (horizontalController.hasClients) {
          horizontalController.jumpTo(horizontal
              .clamp(0, horizontalController.position.maxScrollExtent)
              .toDouble());
        }
      }
      return;
    }
    _scrollController.queueZoomOffset(vertical);
    horizontalController.queueZoomOffset(horizontal);
    setState(() => _zoom = next);
    // Persist only after both offsets have been resolved by layout.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _rememberView();
    });
  }

  Offset? _pinchFocal() {
    final box =
        _zoomViewportKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || _touchPointers.length != 2) return null;
    final points = _touchPointers.values.toList();
    return box.globalToLocal((points[0] + points[1]) / 2);
  }

  void _startPinch() {
    final focal = _pinchFocal();
    final box =
        _zoomViewportKey.currentContext?.findRenderObject() as RenderBox?;
    if (focal == null || box == null) return;
    final points = _touchPointers.values.toList();
    _pinchStartDistance = (points[0] - points[1]).distance;
    _pinchStartZoom = _zoom;
    _pinchAnchor = _captureZoomAnchor(focal, box.size.width);
    _autoAddPullDistance = 0;
    _scrollController.position.hold(() {});
    for (final session in _sessions) {
      if (session.horizontalController.hasClients) {
        session.horizontalController.position.hold(() {});
      }
    }
    setState(() => _pinchActive = true);
  }

  void _handleOuterPointerDown(PointerDownEvent event) {
    _imageGesture.viewportDown(event);
    if (_pageTools.isPlacing) return;
    if (event.kind != PointerDeviceKind.touch) return;
    _touchPointers[event.pointer] = event.position;
    if (_touchPointers.length == 2) {
      _startPinch();
    }
  }

  void _handleOuterPointerMove(PointerMoveEvent event) {
    if (!_touchPointers.containsKey(event.pointer)) return;
    _touchPointers[event.pointer] = event.position;
    if (_touchPointers.length != 2 || _pinchStartDistance == null) return;
    final List<Offset> points = _touchPointers.values.toList();
    final double distance = (points[0] - points[1]).distance;
    if (_pinchStartDistance! < 1) return;
    final focal = _pinchFocal();
    if (focal == null || _pinchAnchor == null) return;
    _setZoom(
      _pinchStartZoom * distance / _pinchStartDistance!,
      focalPoint: focal,
      anchor: _pinchAnchor,
    );
  }

  void _handleOuterPointerEnd(PointerEvent event) {
    _imageGesture.viewportEnd(event);
    if (_touchPointers.remove(event.pointer) == null) return;
    if (_touchPointers.length < 2) {
      _pinchStartDistance = null;
      _pinchAnchor = null;
      if (_touchPointers.isEmpty && mounted) {
        setState(() => _pinchActive = false);
      }
    } else if (_touchPointers.length == 2) {
      _startPinch();
    }
  }

  void _handlePointerSignal(PointerSignalEvent event) {
    if (_pageTools.isPlacing) return;
    if (!_isWindows || event is! PointerScrollEvent) return;
    if (event.scrollDelta.dy == 0) return;
    if (HardwareKeyboard.instance.isControlPressed) {
      GestureBinding.instance.pointerSignalResolver.register(
        event,
        (PointerSignalEvent resolved) => _setZoom(
          _zoom * (event.scrollDelta.dy > 0 ? 0.9 : 1.1),
          focalY: event.localPosition.dy,
        ),
      );
    } else if (_scrollController.hasClients) {
      // ListView handles ordinary scrolling first. When image/lasso tools
      // disable touch dragging, keep the wheel usable through this fallback.
      GestureBinding.instance.pointerSignalResolver.register(event, (_) {
        if (!_scrollController.hasClients) return;
        final ScrollPosition position = _scrollController.position;
        final double next = (position.pixels + event.scrollDelta.dy)
            .clamp(position.minScrollExtent, position.maxScrollExtent)
            .toDouble();
        if (next != position.pixels) _scrollController.jumpTo(next);
      });
    }
  }

  bool _handleScrollNotification(ScrollNotification notification) {
    if (_pinchActive ||
        !_canAutoAddPage ||
        _addingPage ||
        notification.metrics.axis != Axis.vertical) {
      return false;
    }
    if (notification is OverscrollNotification &&
        notification.dragDetails != null &&
        notification.overscroll > 0 &&
        notification.metrics.extentAfter <= 0.5) {
      final double next = math.min(
        _autoAddPullThreshold + 28,
        _autoAddPullDistance + notification.overscroll,
      );
      if ((next - _autoAddPullDistance).abs() > 0.1 && mounted) {
        setState(() => _autoAddPullDistance = next);
      }
    } else if (notification is ScrollUpdateNotification &&
        notification.metrics.extentAfter > 1 &&
        _autoAddPullDistance > 0) {
      setState(() => _autoAddPullDistance = 0);
    } else if (notification is ScrollEndNotification &&
        _autoAddPullDistance > 0) {
      final bool shouldAdd = _autoAddPullDistance >= _autoAddPullThreshold;
      setState(() => _autoAddPullDistance = 0);
      if (shouldAdd) unawaited(_addPageAtEnd());
    }
    return false;
  }

  Future<void> _addPageAtEnd() async {
    if (!_canAutoAddPage || _addingPage || !mounted) return;
    final double previousMaxExtent = _scrollController.hasClients
        ? _scrollController.position.maxScrollExtent
        : 0;
    final double viewportDimension = _scrollController.hasClients
        ? _scrollController.position.viewportDimension
        : 0;
    setState(() => _addingPage = true);
    if (!await _flushAll()) {
      if (mounted) {
        setState(() => _addingPage = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Não foi possível salvar antes de criar a página.'),
          ),
        );
      }
      return;
    }
    try {
      final InkPageSummary summary = await widget.storage.createPage(
        widget.notebookId,
        folderId: widget.folderId,
      );
      final InkDocument document = await widget.storage.loadPage(summary.id);
      if (!mounted) return;

      final InkController controller = InkController();
      controller.load(
        document.strokes,
        paperStyle: document.paperStyle,
        paperColorValue: document.paperColorValue,
        paper: document.paper,
        pdfBackground: document.pdfBackground,
        textBlocks: document.textBlocks,
        imageBlocks: document.imageBlocks,
        canvasSize: document.canvasSize(),
      );
      final InkController? previous = _activeSession?.controller;
      if (previous != null) {
        controller
          ..selectTool(previous.tool)
          ..selectColor(previous.selectedColor)
          ..setPenStyle(previous.penStyle)
          ..setPenWidth(previous.penWidth)
          ..setPenResponse(previous.effectivePenResponse)
          ..setStrokeStabilization(previous.stabilization)
          ..setEraserRadius(previous.eraserRadius)
          ..setShapeRecognitionEnabled(previous.shapeRecognitionEnabled);
      }
      final _ContinuousPageSession session =
          _ContinuousPageSession(document, controller);
      session.listener = () => _onControllerChanged(session);
      controller.addListener(session.listener!);
      setState(() {
        _sessions.add(session);
        _activeIndex = _sessions.length - 1;
        _requestedPageId = document.id;
        _addingPage = false;
      });
      widget.onSaved();

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_scrollController.hasClients) return;
        final double pageStart = previousMaxExtent +
            math.max(
              0,
              viewportDimension - _autoAddFooterHeight - _toolbarClearance,
            );
        _scrollController.animateTo(
          pageStart
              .clamp(0, _scrollController.position.maxScrollExtent)
              .toDouble(),
          duration: const Duration(milliseconds: 320),
          curve: Curves.easeOutCubic,
        );
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _addingPage = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Não foi possível criar a nova página.')),
      );
    }
  }

  Widget _buildAutoAddFooter(BuildContext context) {
    final double progress =
        (_autoAddPullDistance / _autoAddPullThreshold).clamp(0, 1);
    final bool armed = progress >= 1;
    return SizedBox(
      key: const ValueKey<String>('continuous-auto-add-footer'),
      height: _autoAddFooterHeight,
      child: Center(
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 160),
          child: _addingPage
              ? const Row(
                  key: ValueKey<String>('continuous-auto-add-loading'),
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2.5),
                    ),
                    SizedBox(width: 10),
                    Text('Criando nova página…'),
                  ],
                )
              : Opacity(
                  key: ValueKey<bool>(armed),
                  opacity: 0.58 + (progress * 0.42),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(
                        armed ? Icons.add_circle : Icons.add_circle_outline,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        armed
                            ? 'Solte para adicionar uma página'
                            : 'Puxe para cima para adicionar uma página',
                      ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }

  Size _sourceSize(_ContinuousPageSession session) =>
      session.document.canvasSize();

  Size _displaySize(_ContinuousPageSession session, double viewportWidth,
      {double? zoom}) {
    final Size source = _sourceSize(session);
    final double available = math.max(160, viewportWidth - 36);
    final double fit = math.min(1, available / source.width);
    return source * (fit * (zoom ?? _zoom));
  }

  void _scheduleInitialScroll(double viewportWidth) {
    if (_initialScrollScheduled ||
        (_activeIndex == 0 && _restoreScrollOffset == null)) {
      return;
    }
    _initialScrollScheduled = true;
    final double? restoreOffset = _restoreScrollOffset;
    _restoreScrollOffset = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      double offset = restoreOffset ?? 0;
      if (restoreOffset == null) {
        for (int index = 0; index < _activeIndex; index++) {
          offset += _displaySize(_sessions[index], viewportWidth).height +
              _pageGap +
              38;
        }
      }
      _scrollController.jumpTo(
        offset.clamp(0, _scrollController.position.maxScrollExtent).toDouble(),
      );
    });
  }

  List<Widget> _buildTextBlocks(
    _ContinuousPageSession session,
    int index,
  ) {
    final InkController controller = session.controller;
    final bool textMode = _isWindows &&
        index == _activeIndex &&
        controller.tool == EditorTool.text;
    final bool alignedToPaper = controller.pdfBackground == null &&
        paperAlignsTypedText(controller.paperStyle);
    return controller.visibleTextBlocks.map((InkTextBlock block) {
      final bool editing = textMode &&
          session.activeTextBlockId == block.id &&
          controller.layerEditable(block.layerId);
      return Positioned(
        left: block.dx,
        top: block.dy,
        width: inkTextBlockVisibleWidth(block,
            alignedToPaper: alignedToPaper,
            editing: editing,
            paper: session.controller.paper),
        child: InkTextBlockView(
            key: ValueKey<String>(block.id),
            block: block,
            editing: editing,
            interactive: false,
            alignedToPaper: alignedToPaper,
            selected: controller.selectedTextBlockIds.contains(block.id),
            controller: session.textController,
            focusNode: session.textFocus,
            onTap: () => _activateTextBlock(session, index, block),
            onTapPosition: (Offset position) => _activateTextBlock(
                session, index, block, localPosition: position),
            onChanged: (String text) => _updateActiveText(session, text),
            onMoveStart: () => _beginMoveTextBlock(session, block),
            onMoveUpdate: (Offset delta) =>
                _moveTextBlock(session, block, delta),
            onMoveEnd: () => _endMoveTextBlock(session),
            onMoveCancel: () => _cancelMoveTextBlock(session),
            paper: session.controller.paper),
      );
    }).toList();
  }

  Future<void> _insertImage() async {
    final _ContinuousPageSession? session = _activeSession;
    if (session == null) return;
    ImportedImageAsset? imported;
    try {
      final FilePickerResult? result = await FilePicker.pickFiles(
        type: FileType.image,
        allowMultiple: false,
      );
      if (result == null || !mounted) return;
      final PlatformFile picked = result.files.single;
      final String? path = picked.path;
      if (path == null) {
        throw const FileSystemException('O seletor não forneceu o arquivo.');
      }
      imported = await widget.storage.importImageAsset(
        source: File(path),
        sourceName: picked.name,
      );
      await _addImportedImage(session, imported);
    } catch (_) {
      if (imported != null) {
        await widget.storage.discardImageAsset(imported.id);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Não foi possível inserir esta imagem.')),
      );
    }
  }

  Future<void> _takePhoto() async {
    final _ContinuousPageSession? session = _activeSession;
    if (session == null) return;
    ImportedImageAsset? imported;
    try {
      final XFile? photo = await _imagePicker.pickImage(
        source: ImageSource.camera,
        imageQuality: 92,
        requestFullMetadata: false,
      );
      if (photo == null || !mounted) return;
      imported = await widget.storage.importImageAsset(
        source: File(photo.path),
        sourceName: photo.name,
      );
      await _addImportedImage(session, imported);
    } catch (_) {
      if (imported != null) {
        await widget.storage.discardImageAsset(imported.id);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Não foi possível usar esta foto.')),
      );
    }
  }

  Future<void> _pasteImage() async {
    final _ContinuousPageSession? session = _activeSession;
    if (session == null) return;
    ImportedImageAsset? imported;
    try {
      final ClipboardImageData? clipboardImage =
          await const ClipboardImageReader().read();
      if (clipboardImage == null || clipboardImage.bytes.isEmpty) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('A área de transferência não contém uma imagem.'),
          ),
        );
        return;
      }
      imported = await widget.storage.importImageBytes(
        bytes: clipboardImage.bytes,
        sourceName: clipboardImage.sourceName,
      );
      await _addImportedImage(session, imported);
    } catch (_) {
      if (imported != null) {
        await widget.storage.discardImageAsset(imported.id);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Não foi possível colar esta imagem.')),
      );
    }
  }

  Future<void> _addImportedImage(
    _ContinuousPageSession session,
    ImportedImageAsset imported,
  ) async {
    if (!_sessions.contains(session)) throw StateError('Página indisponível.');
    final image_lib.Image? decoded =
        image_lib.decodeImage(await imported.file.readAsBytes());
    if (decoded == null || decoded.width <= 0 || decoded.height <= 0) {
      throw const FormatException('Formato de imagem não reconhecido.');
    }
    final Size pageSize = session.document.canvasSize();
    final double scale = math.min(
      1.0,
      math.min(
        pageSize.width * 0.65 / decoded.width,
        pageSize.height * 0.65 / decoded.height,
      ),
    );
    final double width = math.max(80, decoded.width * scale).toDouble();
    final double height = math.max(80, decoded.height * scale).toDouble();
    session.controller.addImageBlock(
      assetId: imported.id,
      sourceName: imported.sourceName,
      width: width,
      height: height,
      position: Offset(
        math.max(0, (pageSize.width - width) / 2),
        math.max(0, (pageSize.height - height) / 2),
      ),
    );
  }

  Future<void> _cropSelectedImage() async {
    final _ContinuousPageSession? session = _activeSession;
    final InkImageBlock? selected = session?.controller.selectedImage;
    if (session == null || selected == null) return;
    ImportedImageAsset? imported;
    try {
      final File? source =
          await widget.storage.findImageAsset(selected.assetId);
      if (source == null) throw const FileSystemException('Imagem ausente.');
      final Uint8List sourceBytes = await source.readAsBytes();
      if (!mounted) return;
      final Uint8List? cropped = await showDialog<Uint8List>(
        context: context,
        barrierDismissible: false,
        builder: (BuildContext context) =>
            ImageCropDialog(imageData: sourceBytes),
      );
      if (cropped == null || !mounted) return;
      final image_lib.Image? decoded = image_lib.decodeImage(cropped);
      if (decoded == null || decoded.width <= 0 || decoded.height <= 0) {
        throw const FormatException('Recorte inválido.');
      }
      imported = await widget.storage.importImageBytes(
        bytes: cropped,
        sourceName: 'Recorte de ${selected.sourceName}',
      );
      if (!_sessions.contains(session) ||
          session.controller.selectedImage?.id != selected.id) {
        await widget.storage.discardImageAsset(imported.id);
        return;
      }
      session.controller.replaceSelectedImageAsset(
        assetId: imported.id,
        sourceName: imported.sourceName,
        pixelWidth: decoded.width.toDouble(),
        pixelHeight: decoded.height.toDouble(),
      );
    } catch (_) {
      if (imported != null) {
        await widget.storage.discardImageAsset(imported.id);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Não foi possível recortar a imagem.')),
      );
    }
  }

  Widget _buildPage(
    BuildContext context,
    _ContinuousPageSession session,
    int index,
    double viewportWidth,
  ) {
    final InkController controller = session.controller;
    final PdfPageBackground? pdfBackground = controller.pdfBackground;
    final Size sourceSize = _sourceSize(session);
    final Size displaySize = _displaySize(session, viewportWidth);
    final double availableWidth = math.max(160, viewportWidth - 36);
    final bool active = index == _activeIndex;
    final Color outline = active
        ? Theme.of(context).colorScheme.primary
        : Theme.of(context).colorScheme.outlineVariant;

    final Widget page = Container(
      width: displaySize.width,
      height: displaySize.height,
      decoration: BoxDecoration(
        color: pdfBackground == null ? controller.paperColor : Colors.white,
        border: Border.all(color: outline, width: active ? 3 : 1),
        borderRadius: BorderRadius.circular(5),
        boxShadow: const <BoxShadow>[
          BoxShadow(
            color: Color(0x26000000),
            blurRadius: 18,
            offset: Offset(0, 7),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: FittedBox(
        fit: BoxFit.fill,
        child: SizedBox.fromSize(
          size: sourceSize,
          child: Listener(
            key: ValueKey<String>('continuous-page-ink-${session.document.id}'),
            behavior: HitTestBehavior.opaque,
            onPointerDown: (PointerDownEvent event) {
              if (_activeSession?.controller.isDrawing == true &&
                  _activeIndex != index) {
                return;
              }
              AndroidEditorScope.maybeOf(context)
                  ?.onPageInteraction(controller);
              _activateSession(index);
              if (PageToolsScope.blocksInk(
                  context, session.document.id, event.localPosition,
                  pageSize: controller.canvasSize)) {
                return;
              }
              if (AndroidEditorScope.placeWindow(
                  context, controller, event.localPosition)) {
                return;
              }
              _imageGesture.pageDown(controller, event);
            },
            onPointerMove: (event) => _imageGesture.pageMove(controller, event),
            onPointerUp: (event) => _imageGesture.pageUp(controller, event),
            onPointerCancel: (event) =>
                _imageGesture.pageCancel(controller, event),
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                if (pdfBackground == null)
                  InkCanvasLayer(
                    key: ValueKey<String>(
                      'continuous-paper-layer-${session.document.id}',
                    ),
                    painter: InkCanvasPainter(
                      strokes: const <InkStroke>[],
                      laserStrokes: const <InkStroke>[],
                      draftPoints: const <InkPoint>[],
                      draftColor: Colors.transparent,
                      draftWidth: 0,
                      paperStyle: controller.paperStyle,
                      paperColor: controller.paperColor,
                      paper: controller.paper,
                      paintInk: false,
                    ),
                  ),
                if (pdfBackground != null)
                  PdfPageBackgroundView(
                    storage: widget.storage,
                    background: pdfBackground,
                  ),
                IgnorePointer(
                  child: InkCanvasLayer(
                    draftRepaint: controller,
                    draftPainter: () => controller.livePainterForLayer(-1),
                    painter: InkCanvasPainter(
                      strokes: controller.backgroundStrokes,
                      laserStrokes: const <InkStroke>[],
                      draftPoints: (controller.drawingLayer == -1 ||
                              controller.tool == EditorTool.highlighter)
                          ? controller.draftPoints
                          : const <InkPoint>[],
                      paperStyle: controller.paperStyle,
                      paperColor: controller.paperColor,
                      paper: controller.paper,
                      paintPaper: false,
                      paintInk: controller.backgroundStrokes.isNotEmpty ||
                          controller.drawingLayer == -1 ||
                          controller.tool == EditorTool.highlighter,
                      draftColor: controller.tool == EditorTool.highlighter
                          ? controller.selectedColor.withAlpha(90)
                          : controller.selectedColor,
                      draftWidth: controller.tool == EditorTool.highlighter
                          ? controller.penWidth * 4.5
                          : controller.penWidth,
                      draftStyle: controller.tool == EditorTool.highlighter
                          ? InkStrokeStyle.highlighter
                          : controller.penStyle,
                      selectedStrokeIds: controller.selectedStrokeIds,
                    ),
                  ),
                ),
                DesktopTextEntrySurface(
                  key: ValueKey<String>(
                      'continuous-desktop-text-${session.document.id}'),
                  enabled: _isWindows,
                  onDoubleClick: (position) =>
                      _startTextAt(session, index, position, sourceSize),
                ),
                InkImageLayer(
                  directGesture: _imageGesture,
                  enabled: !_pageTools.isPlacing &&
                      AndroidEditorScope.maybeOf(context)?.window?.picking !=
                          true,
                  storage: widget.storage,
                  controller: controller,
                ),
                IgnorePointer(
                  child: InkCanvasLayer(
                    draftRepaint: controller,
                    draftPainter: () => controller.livePainterForLayer(0),
                    painter: InkCanvasPainter(
                      strokes: controller.normalStrokes,
                      laserStrokes: controller.laserStrokes,
                      draftPoints: (controller.drawingLayer == 0 &&
                              controller.tool != EditorTool.highlighter)
                          ? controller.draftPoints
                          : const <InkPoint>[],
                      paperStyle: controller.paperStyle,
                      paperColor: controller.paperColor,
                      paper: controller.paper,
                      paintPaper: false,
                      draftColor: controller.selectedColor,
                      draftWidth: controller.penWidth,
                      draftStyle: controller.penStyle,
                      selectedStrokeIds: controller.selectedStrokeIds,
                      lassoPoints: controller.lassoPoints,
                      selectionBounds: controller.selectionBounds,
                    ),
                  ),
                ),
                VirtualRulerWidget(controller: controller),
                ..._buildTextBlocks(session, index),
                IgnorePointer(
                  child: InkCanvasLayer(
                    draftRepaint: controller,
                    draftPainter: () => controller.livePainterForLayer(1),
                    painter: InkCanvasPainter(
                      strokes: controller.foregroundStrokes,
                      laserStrokes: const <InkStroke>[],
                      draftPoints: (controller.drawingLayer == 1 &&
                              controller.tool != EditorTool.highlighter)
                          ? controller.draftPoints
                          : const <InkPoint>[],
                      paperStyle: controller.paperStyle,
                      paperColor: controller.paperColor,
                      paper: controller.paper,
                      paintPaper: false,
                      draftColor: controller.selectedColor,
                      draftWidth: controller.penWidth,
                      draftStyle: controller.penStyle,
                    ),
                  ),
                ),
                WritingRegionOverlay(controller: controller),
                PageToolsOverlay(
                    ink: controller,
                    pageId: session.document.id,
                    pageSize: sourceSize),
              ],
            ),
          ),
        ),
      ),
    );

    return Padding(
      key: ValueKey<String>('continuous-page-${session.document.id}'),
      padding: const EdgeInsets.symmetric(vertical: _pageGap / 2),
      child: Column(
        children: <Widget>[
          SizedBox(
            height: 38,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                if (active)
                  Icon(
                    Icons.edit_outlined,
                    size: 16,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                if (active) const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    session.document.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(
            width: availableWidth,
            height: displaySize.height,
            child: ScrollConfiguration(
              behavior: const _ContinuousScrollBehavior(),
              child: SingleChildScrollView(
                controller: session.horizontalController,
                scrollDirection: Axis.horizontal,
                physics: _pinchActive ||
                        _imageGesture.blocksNavigation ||
                        PageToolsScope.of(context)?.tools.placing != null
                    ? const NeverScrollableScrollPhysics()
                    : const ClampingScrollPhysics(),
                child: SizedBox(
                  width: math.max(availableWidth, displaySize.width),
                  child: Center(child: page),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _disposeSessions() {
    for (final _ContinuousPageSession session in _sessions) {
      session.dispose();
    }
    _sessions.clear();
  }

  @override
  void dispose() {
    _rememberView(updateTarget: false);
    _reading.dispose();
    _scrollController.removeListener(_rememberView);
    _tabSession?.unregister(this);
    WidgetsBinding.instance.removeObserver(this);
    HardwareKeyboard.instance.removeHandler(_handleKeyEvent);
    _autoSyncTimer?.cancel();
    _disposeSessions();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final _ContinuousPageSession? active = _activeSession;
    return PopScope<Object?>(
      canPop: _allowPop,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (!didPop) _flushAndPop();
      },
      child: AndroidEditorScaffold(
        appBar: AppBar(
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(widget.scopeTitle ?? 'Rolagem contínua'),
              Text(
                widget.notebookTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.normal,
                ),
              ),
            ],
          ),
          actions: <Widget>[
            const AndroidWritingModeButton(),
            ReadingOptionsButton(storage: widget.storage),
            if (active != null)
              PageBookmarkButton(
                storage: widget.storage,
                notebookId: widget.notebookId,
                pageId: active.document.id,
                onChanged: widget.onSaved,
              ),
            EditorZoomControls(zoom: _zoom, onChanged: _setZoom),
            IconButton(
              tooltip: 'Usar página única',
              onPressed:
                  active == null || _resizingPages ? null : _switchToSinglePage,
              icon: const Icon(Icons.crop_portrait_outlined),
            ),
            if (active != null && active.document.pdfBackground == null)
              IconButton(
                tooltip: 'Tamanho das páginas',
                onPressed: _resizingPages ? null : _changePageSizes,
                icon: const Icon(Icons.aspect_ratio_outlined),
              ),
            _ContinuousSaveIndicator(state: _saveState),
            const SizedBox(width: 10),
          ],
        ),
        body: PageToolsHost(
          storage: widget.storage,
          notebookId: widget.notebookId,
          document: !_loading && _error == null ? active?.document : null,
          ink: !_loading && _error == null ? active?.controller : null,
          controller: _pageTools,
          onSaved: widget.onSaved,
          saveInk: _flushAll,
          child: AndroidEditorWorkspace(
            controller: !_loading && _error == null ? active?.controller : null,
            pageId: active?.document.id,
            storage: widget.storage,
            child: Stack(
              children: <Widget>[
                EditorCanvasPosition(
                  child: _loading
                      ? const Center(child: CircularProgressIndicator())
                      : _error != null
                          ? Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  const Icon(Icons.error_outline, size: 44),
                                  const SizedBox(height: 12),
                                  const Text(
                                    'Não foi possível abrir as páginas do caderno.',
                                  ),
                                  const SizedBox(height: 12),
                                  FilledButton.tonalIcon(
                                    onPressed: _load,
                                    icon: const Icon(Icons.refresh),
                                    label: const Text('Tentar novamente'),
                                  ),
                                ],
                              ),
                            )
                          : _sessions.isEmpty
                              ? const Center(
                                  child:
                                      Text('Este caderno não possui páginas.'),
                                )
                              : LayoutBuilder(
                                  builder: (
                                    BuildContext context,
                                    BoxConstraints constraints,
                                  ) {
                                    _scheduleInitialScroll(
                                        constraints.maxWidth);
                                    final size = constraints.biggest;
                                    final current = _activeSession!;
                                    final source = _sourceSize(current);
                                    final display =
                                        _displaySize(current, size.width);
                                    final scale = display.width / source.width;
                                    final horizontal =
                                        current.horizontalController;
                                    return ReadingNavigationOverlay(
                                        storage: widget.storage,
                                        ink: current.controller,
                                        navigation: Listenable.merge(
                                            [_scrollController, horizontal]),
                                        visibleRect: () => Rect.fromLTWH(
                                            ((horizontal.hasClients
                                                        ? horizontal.offset
                                                        : 0) -
                                                    math.max(
                                                        0,
                                                        (size.width -
                                                                36 -
                                                                display.width) /
                                                            2)) /
                                                scale,
                                            ((_scrollController.hasClients
                                                        ? _scrollController
                                                            .offset
                                                        : 0) -
                                                    _pageStart(_activeIndex,
                                                        size.width) -
                                                    _pageGap / 2 -
                                                    38) /
                                                scale,
                                            (size.width - 36) / scale,
                                            size.height / scale),
                                        onNavigate: (point) {
                                          if (_sessions.any(
                                              (s) => s.controller.isDrawing)) {
                                            return;
                                          }
                                          if (_scrollController.hasClients) {
                                            _scrollController.jumpTo(
                                                (_pageStart(_activeIndex,
                                                            size.width) +
                                                        _pageGap / 2 +
                                                        38 +
                                                        point.dy * scale -
                                                        size.height / 2)
                                                    .clamp(
                                                        0,
                                                        _scrollController
                                                            .position
                                                            .maxScrollExtent));
                                          }
                                          if (horizontal.hasClients) {
                                            horizontal.jumpTo(
                                                (point.dx * scale -
                                                        (size.width - 36) / 2)
                                                    .clamp(
                                                        0,
                                                        horizontal.position
                                                            .maxScrollExtent));
                                          }
                                        },
                                        child: NightReadingSurface(
                                            storage: widget.storage,
                                            child: Listener(
                                              key: _zoomViewportKey,
                                              behavior: HitTestBehavior.opaque,
                                              onPointerDown:
                                                  _handleOuterPointerDown,
                                              onPointerMove:
                                                  _handleOuterPointerMove,
                                              onPointerUp:
                                                  _handleOuterPointerEnd,
                                              onPointerCancel:
                                                  _handleOuterPointerEnd,
                                              onPointerSignal:
                                                  _handlePointerSignal,
                                              child: NotificationListener<
                                                  ScrollNotification>(
                                                onNotification:
                                                    _handleScrollNotification,
                                                child: ScrollConfiguration(
                                                  behavior:
                                                      const _ContinuousScrollBehavior(),
                                                  child: ListView.builder(
                                                    key: const ValueKey<String>(
                                                      'continuous-page-list',
                                                    ),
                                                    controller:
                                                        _scrollController,
                                                    physics: PageToolsScope.of(
                                                                        context)
                                                                    ?.tools
                                                                    .placing !=
                                                                null ||
                                                            _pinchActive ||
                                                            _controlPressed ||
                                                            _imageGesture
                                                                .blocksNavigation ||
                                                            active?.controller
                                                                    .tool ==
                                                                EditorTool.lasso
                                                        ? const NeverScrollableScrollPhysics()
                                                        : const ClampingScrollPhysics(),
                                                    padding:
                                                        const EdgeInsets.only(
                                                      bottom: _toolbarClearance,
                                                    ),
                                                    itemCount:
                                                        _sessions.length +
                                                            (_canAutoAddPage
                                                                ? 1
                                                                : 0),
                                                    itemExtentBuilder: (index, _) => index ==
                                                            _sessions.length
                                                        ? _autoAddFooterHeight
                                                        : _displaySize(
                                                                    _sessions[
                                                                        index],
                                                                    constraints
                                                                        .maxWidth)
                                                                .height +
                                                            _pageGap +
                                                            38,
                                                    itemBuilder: (
                                                      BuildContext context,
                                                      int index,
                                                    ) =>
                                                        index ==
                                                                _sessions.length
                                                            ? _buildAutoAddFooter(
                                                                context)
                                                            : _buildPage(
                                                                context,
                                                                _sessions[
                                                                    index],
                                                                index,
                                                                constraints
                                                                    .maxWidth,
                                                              ),
                                                  ),
                                                ),
                                              ),
                                            )));
                                  },
                                ),
                ),
                if (!_loading && active != null)
                  EditorToolbarDock(
                    child: SafeArea(
                      top: false,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          if (_activeTextBlockFor(active)
                              case final InkTextBlock block) ...<Widget>[
                            SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: TextFormattingToolbar(
                                block: block,
                                onFontFamilyChanged: (String value) =>
                                    _applyActiveTextFormatting(
                                  active,
                                  block.copyWith(fontFamily: value),
                                ),
                                onFontSizeChanged: (double value) =>
                                    _applyActiveTextFormatting(
                                  active,
                                  block.copyWith(fontSize: value),
                                ),
                                onBoldChanged: (bool value) =>
                                    _applyActiveTextFormatting(
                                  active,
                                  block.copyWith(bold: value),
                                ),
                                onItalicChanged: (bool value) =>
                                    _applyActiveTextFormatting(
                                  active,
                                  block.copyWith(italic: value),
                                ),
                                onAlignmentChanged: (InkTextAlignment value) =>
                                    _applyActiveTextFormatting(
                                  active,
                                  block.copyWith(alignment: value),
                                ),
                                onTextColorChanged: (int value) =>
                                    _applyActiveTextFormatting(
                                  active,
                                  block.copyWith(colorValue: value),
                                ),
                                onBackgroundColorChanged: (int? value) =>
                                    _applyActiveTextFormatting(
                                  active,
                                  block.copyWith(backgroundColorValue: value),
                                ),
                                onBorderChanged: (bool value) =>
                                    _applyActiveTextFormatting(
                                  active,
                                  block.copyWith(hasBorder: value),
                                ),
                                onWidthChanged: (double value) =>
                                    _resizeActiveTextBlock(active, value),
                                onListStyle: (InkTextListStyle style) =>
                                    _applyListStyle(active, style),
                              ),
                            ),
                            const SizedBox(height: 6),
                          ],
                          EditorToolbarSlot(
                              child: EditorToolbar(
                            controller: active.controller,
                            onClear: _confirmClear,
                            onFinishText: active.activeTextBlockId == null
                                ? null
                                : () => _finishActiveTextBlock(active),
                            onDeleteText: active.activeTextBlockId == null
                                ? null
                                : () => _deleteActiveTextBlock(active),
                            onInsertImage: _insertImage,
                            onTakePhoto: _isAndroid ? _takePhoto : null,
                            onPasteImage: _isWindows ? _pasteImage : null,
                            onCropImage: _cropSelectedImage,
                          )),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ContinuousZoomAnchor {
  const _ContinuousZoomAnchor(this.index, this.point);
  final int index;
  final Offset point;
}

class _ContinuousPageSession {
  _ContinuousPageSession(
    this.document,
    this.controller, {
    double initialHorizontalOffset = 0,
  })  : horizontalController = ZoomScrollController(
          initialScrollOffset: initialHorizontalOffset,
        ),
        handledRevision = controller.contentRevision;

  InkDocument document;
  final InkController controller;
  final ZoomScrollController horizontalController;
  final TextEditingController textController = TextEditingController();
  final FocusNode textFocus = FocusNode();
  String? activeTextBlockId;
  String? movingTextBlockId;
  Offset? textMoveOrigin;
  Offset textMoveDelta = Offset.zero;
  VoidCallback? listener;
  Timer? saveDebounce;
  Future<bool>? saveOperation;
  int handledRevision;
  bool dirty = false;
  bool error = false;

  void dispose() {
    saveDebounce?.cancel();
    final VoidCallback? activeListener = listener;
    if (activeListener != null) controller.removeListener(activeListener);
    controller.dispose();
    horizontalController.dispose();
    textController.dispose();
    textFocus.dispose();
  }
}

class _ContinuousResizePageOption {
  const _ContinuousResizePageOption({
    required this.id,
    required this.title,
    required this.size,
  });

  final String id;
  final String title;
  final Size size;
}

class _ContinuousResizeRequest {
  const _ContinuousResizeRequest({
    required this.pageIds,
    required this.size,
  });

  final Set<String> pageIds;
  final Size size;
}

class _ContinuousPageSizeDialog extends StatefulWidget {
  const _ContinuousPageSizeDialog({
    required this.pages,
    required this.activePageId,
  });

  final List<_ContinuousResizePageOption> pages;
  final String activePageId;

  @override
  State<_ContinuousPageSizeDialog> createState() =>
      _ContinuousPageSizeDialogState();
}

class _ContinuousPageSizeDialogState extends State<_ContinuousPageSizeDialog> {
  late final TextEditingController _widthController;
  late final TextEditingController _heightController;
  late Set<String> _selectedPageIds;
  String? _error;

  @override
  void initState() {
    super.initState();
    final _ContinuousResizePageOption active = widget.pages.firstWhere(
      (_ContinuousResizePageOption page) => page.id == widget.activePageId,
      orElse: () => widget.pages.first,
    );
    _widthController =
        TextEditingController(text: active.size.width.round().toString());
    _heightController =
        TextEditingController(text: active.size.height.round().toString());
    _selectedPageIds = <String>{active.id};
  }

  @override
  void dispose() {
    _widthController.dispose();
    _heightController.dispose();
    super.dispose();
  }

  void _apply() {
    final double? width = double.tryParse(
      _widthController.text.trim().replaceAll(',', '.'),
    );
    final double? height = double.tryParse(
      _heightController.text.trim().replaceAll(',', '.'),
    );
    if (_selectedPageIds.isEmpty) {
      setState(() => _error = 'Selecione pelo menos uma página.');
      return;
    }
    if (width == null ||
        height == null ||
        width < 300 ||
        height < 300 ||
        width > 10000 ||
        height > 10000) {
      setState(() => _error = 'Use valores entre 300 e 10.000.');
      return;
    }
    Navigator.pop(
      context,
      _ContinuousResizeRequest(
        pageIds: Set<String>.of(_selectedPageIds),
        size: Size(width, height),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Tamanho das páginas'),
        content: SizedBox(
          width: 500,
          height: math.min(MediaQuery.sizeOf(context).height * 0.68, 540),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text(
                'Defina o novo tamanho e marque somente as páginas que deseja alterar.',
              ),
              const SizedBox(height: 14),
              Row(
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      key: const ValueKey<String>('continuous-size-width'),
                      controller: _widthController,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Largura',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      key: const ValueKey<String>('continuous-size-height'),
                      controller: _heightController,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Altura',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                children: <Widget>[
                  TextButton(
                    onPressed: () => setState(() {
                      _selectedPageIds = widget.pages
                          .map((_ContinuousResizePageOption page) => page.id)
                          .toSet();
                    }),
                    child: const Text('Selecionar todas'),
                  ),
                  TextButton(
                    onPressed: () => setState(() {
                      _selectedPageIds = <String>{widget.activePageId};
                    }),
                    child: const Text('Somente a atual'),
                  ),
                ],
              ),
              Text(
                '${_selectedPageIds.length} página(s) selecionada(s)',
                style: Theme.of(context).textTheme.labelLarge,
              ),
              const Divider(),
              Expanded(
                child: ListView.builder(
                  itemCount: widget.pages.length,
                  itemBuilder: (BuildContext context, int index) {
                    final _ContinuousResizePageOption page =
                        widget.pages[index];
                    return CheckboxListTile(
                      key: ValueKey<String>('continuous-size-page-${page.id}'),
                      value: _selectedPageIds.contains(page.id),
                      onChanged: (bool? selected) => setState(() {
                        if (selected ?? false) {
                          _selectedPageIds.add(page.id);
                        } else {
                          _selectedPageIds.remove(page.id);
                        }
                      }),
                      title: Text(page.title),
                      subtitle: Text(
                        '${page.size.width.round()} × ${page.size.height.round()}',
                      ),
                      controlAffinity: ListTileControlAffinity.leading,
                      dense: true,
                    );
                  },
                ),
              ),
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: _apply,
            child: const Text('Aplicar'),
          ),
        ],
      );
}

class _ContinuousScrollBehavior extends MaterialScrollBehavior {
  const _ContinuousScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => const <PointerDeviceKind>{
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
      };
}

class _ContinuousSaveIndicator extends StatelessWidget {
  const _ContinuousSaveIndicator({required this.state});

  final _ContinuousSaveState state;

  @override
  Widget build(BuildContext context) {
    final (IconData, String, Color) display = switch (state) {
      _ContinuousSaveState.loading => (
          Icons.hourglass_empty,
          'Carregando',
          Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      _ContinuousSaveState.saving => (
          Icons.sync,
          'Salvando',
          Theme.of(context).colorScheme.primary,
        ),
      _ContinuousSaveState.saved => (
          Icons.save_outlined,
          'Salvo localmente',
          const Color(0xFF188038),
        ),
      _ContinuousSaveState.error => (
          Icons.error_outline,
          'Erro ao salvar',
          Theme.of(context).colorScheme.error,
        ),
    };
    return Tooltip(
      message: display.$2,
      child: Icon(display.$1, color: display.$3, size: 21),
    );
  }
}
