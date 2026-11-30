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
import '../pdf/pdf_page_background_view.dart';
import '../storage/notebook_storage.dart';
import '../sync/back4app_sync_service.dart';
import 'editor_toolbar.dart';
import 'android_editor_workspace.dart';
import 'android_editor_scope.dart';
import 'android_writing_mode.dart';
import 'desktop_text_entry_surface.dart';
import 'ruler_widget.dart';
import 'image_crop_dialog.dart';
import 'ink_canvas.dart';
import 'clipboard_image_reader.dart';
import 'ink_controller.dart';
import 'ink_image_layer.dart';
import 'direct_image_gesture.dart';
import 'ink_text_block_view.dart';
import 'text_formatting_toolbar.dart';
import 'pdf_region_selector.dart';
import '../workspace/page_tools.dart';
import '../workspace/notebook_tabs.dart';
import '../workspace/reading_position.dart';
import 'reading_tools.dart';

enum NotebookSaveState { loading, saved, saving, error }

/// Lets a containing study screen save before replacing or closing its editor.
class NotebookEditorController {
  _NotebookInkEditorScreenState? _state;

  Future<bool> saveBeforeLeaving() async =>
      await _state?._saveForHost() ?? true;

  /// Inserts once. False means the image is kept in the editor but its local
  /// save failed; it must not be imported a second time or have its asset deleted.
  Future<bool> insertImageBytes(Uint8List bytes, String sourceName) async {
    final state = _state;
    if (state == null) throw StateError('Página de anotações indisponível.');
    return state._insertExternalImage(bytes, sourceName);
  }

  Future<void> refreshReadOnly() async {
    final state = _state;
    if (state != null && state.widget.readOnly) {
      await state._load(resetViewport: false);
    }
  }
}

typedef _EditorBaseline = ({
  List<InkStroke> strokes,
  PaperStyle paperStyle,
  int paperColorValue,
  PaperAppearance paper,
  List<InkTextBlock> textBlocks,
  List<InkImageBlock> imageBlocks,
});

class NotebookInkEditorScreen extends StatefulWidget {
  const NotebookInkEditorScreen({
    required this.storage,
    required this.notebookId,
    required this.notebookTitle,
    required this.pageId,
    required this.onSaved,
    required this.onAutoSync,
    this.onSwitchToContinuousPage,
    this.continuousEditorBuilder,
    this.embedded = false,
    this.readOnly = false,
    this.editorController,
    this.pdfSelectionController,
    super.key,
  }) : assert(
          (onSwitchToContinuousPage == null) ==
              (continuousEditorBuilder == null),
          'A ação e o construtor da rolagem contínua devem ser informados juntos.',
        );

  final NotebookStorage storage;
  final String notebookId;
  final String notebookTitle;
  final String pageId;
  final VoidCallback onSaved;
  final Future<SyncOutcome?> Function() onAutoSync;
  final Future<void> Function(String pageId)? onSwitchToContinuousPage;
  final Widget Function(String pageId)? continuousEditorBuilder;
  final bool embedded;
  final bool readOnly;
  final NotebookEditorController? editorController;
  final PdfRegionSelectionController? pdfSelectionController;

  @override
  State<NotebookInkEditorScreen> createState() =>
      _NotebookInkEditorScreenState();
}

class _NotebookInkEditorScreenState extends State<NotebookInkEditorScreen>
    with WidgetsBindingObserver {
  static const Size _pageSize = Size(1400, 1900);
  static const double _pageMargin = 48;
  static const double _toolbarClearance = 88;
  double get _visibleToolbarClearance =>
      widget.readOnly ? 0 : _toolbarClearance;
  static const double _minimumVisiblePageEdge = 120;

  final InkController _controller = InkController();
  final TransformationController _transformation = TransformationController();
  late final _imageGesture = DirectImageGesture(() {
    if (mounted) setState(() {});
  });
  final TextEditingController _textController = TextEditingController();
  final FocusNode _textFocus = FocusNode();
  final ImagePicker _imagePicker = ImagePicker();
  final PageToolsController _pageTools = PageToolsController();
  WorkspaceTabSession? _tabSession;
  late final ReadingPosition _reading =
      ReadingPosition(widget.storage, 'single:${widget.pageId}');
  Map<String, Object?>? _restoreView;
  void _rememberView() {
    if (!_loaded || _restoreView != null) return;
    final m = _transformation.value;
    _reading.update({
      'scale': m.entry(0, 0),
      'x': m.entry(0, 3),
      'y': m.entry(1, 3),
      'unlocked': _navigationUnlocked
    });
  }

  Future<void> _loadWithPosition() async {
    final saved = await _reading.load();
    if (!mounted) return;
    _restoreView = saved.isEmpty ? null : saved;
    await _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = WorkspaceTabScope.of(context)?.session;
    if (!identical(next, _tabSession)) {
      _tabSession?.unregister(this);
      _tabSession = next;
      next?.register(this, _saveForHost, refresh: () async {
        final document = await widget.storage.loadPage(widget.pageId);
        if (_document == null || !document.hasSameContent(_document!)) {
          await _load(resetViewport: false);
        }
      });
    }
  }

  InkDocument? _document;
  NotebookSaveState _saveState = NotebookSaveState.loading;
  Timer? _saveDebounce;
  Future<bool>? _saveOperation;
  bool _loaded = false;
  bool _dirty = false;
  bool _allowPop = false;
  bool _autoSyncing = false;
  bool _applyingDownloadedPage = false;
  _EditorBaseline? _pendingDownloadedBaseline;
  Timer? _autoSyncTimer;
  int _handledContentRevision = 0;
  Size? _editorViewport;
  Size? _editorPageSize;
  String? _lastAutoFitKey;
  Size? _lastAutoFitViewport;
  bool _fitScheduled = false;
  double _navigationMinScale = 0.05;
  String? _activeTextBlockId;
  String? _movingTextBlockId;
  Offset? _textMoveOrigin;
  Offset _textMoveDelta = Offset.zero;
  double _navigationStartScale = 1;
  Offset _navigationStartFocal = Offset.zero;
  Offset _navigationStartTranslation = Offset.zero;
  int? _mouseNavigationPointer;
  bool _navigationUnlocked = false;
  bool _manualTextPlacement = false;
  bool _savingForHost = false;
  Completer<void>? _syncFinished;
  Completer<void>? _downloadFinished;

  bool get _isWindows =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  void initState() {
    super.initState();
    widget.editorController?._state = this;
    _navigationUnlocked = widget.readOnly || _isWindows;
    WidgetsBinding.instance.addObserver(this);
    if (!widget.readOnly) HardwareKeyboard.instance.addHandler(_handleKeyEvent);
    _controller.addListener(_onControllerChanged);
    _transformation.addListener(_rememberView);
    if (!widget.readOnly) {
      _autoSyncTimer = Timer.periodic(
        const Duration(seconds: 10),
        (_) => _runAutoSync(),
      );
    }
    _loadWithPosition();
  }

  bool _handleKeyEvent(KeyEvent event) {
    if (!WorkspaceTabScope.isActive(context)) return false;
    if (_isWindows &&
        !widget.readOnly &&
        !_textFocus.hasFocus &&
        ModalRoute.of(context)?.isCurrent != false &&
        _controller.hasSelectedImage &&
        nudgeImageWithKey(_controller, event)) {
      return true;
    }
    if (!_isWindows || event is! KeyDownEvent) return false;
    if (event.logicalKey == LogicalKeyboardKey.escape &&
        _activeTextBlockId != null) {
      _finishActiveTextBlock();
      return true;
    }
    if (event.logicalKey == LogicalKeyboardKey.delete &&
        !_textFocus.hasFocus &&
        _controller.hasSelectedImage) {
      _controller.deleteSelectedImage();
      return true;
    }
    if (event.logicalKey == LogicalKeyboardKey.keyV &&
        HardwareKeyboard.instance.isControlPressed &&
        (!_textFocus.hasFocus || HardwareKeyboard.instance.isShiftPressed)) {
      unawaited(_pasteImage());
      return true;
    }
    return false;
  }

  Future<void> _load({bool resetViewport = true}) async {
    try {
      final InkDocument document = await widget.storage.loadPage(widget.pageId);
      if (!mounted) return;
      if (!resetViewport &&
          _loaded &&
          !_dirty &&
          _document != null &&
          document.hasSameContent(_document!)) {
        return;
      }
      _loaded = false;
      _document = document;
      if (!widget.embedded) {
        _tabSession?.visit(NotebookTarget(
            widget.notebookId, '${widget.notebookTitle} / ${document.title}',
            pageId: widget.pageId));
      }
      _controller.load(
        document.strokes,
        paperStyle: document.paperStyle,
        paperColorValue: document.paperColorValue,
        paper: document.paper,
        pdfBackground: document.pdfBackground,
        textBlocks: document.textBlocks,
        imageBlocks: document.imageBlocks,
        canvasSize: document.canvasSize(),
      );
      _activeTextBlockId = null;
      _textController.clear();
      if (_isWindows) _controller.selectTool(EditorTool.text);
      if (resetViewport) {
        _lastAutoFitKey = null;
        _lastAutoFitViewport = null;
      }
      setState(() {
        _loaded = true;
        _dirty = false;
        _saveState = NotebookSaveState.saved;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loaded = true;
        _saveState = NotebookSaveState.error;
      });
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

  Future<void> _runAutoSync() async {
    if (!mounted || !WorkspaceTabScope.isActive(context)) return;
    if (!mounted ||
        widget.readOnly ||
        _savingForHost ||
        !_loaded ||
        _autoSyncing ||
        _applyingDownloadedPage ||
        _pendingDownloadedBaseline != null) {
      return;
    }
    _autoSyncing = true;
    final Completer<void> finished = Completer<void>();
    _syncFinished = finished;
    final _EditorBaseline baseline = (
      strokes: _controller.strokes,
      paperStyle: _controller.paperStyle,
      paperColorValue: _controller.paperColorValue,
      paper: _controller.paper,
      textBlocks: _controller.textBlocks,
      imageBlocks: _controller.imageBlocks,
    );
    try {
      _saveDebounce?.cancel();
      if (!await _saveCurrent()) return;
      final SyncOutcome? outcome = await widget.onAutoSync();
      if ((outcome == SyncOutcome.downloaded ||
              outcome == SyncOutcome.merged) &&
          mounted) {
        await _applyDownloadedPage(baseline);
      }
    } finally {
      _autoSyncing = false;
      finished.complete();
      if (identical(_syncFinished, finished)) _syncFinished = null;
    }
  }

  Future<bool> _saveForHost() async {
    if (!await _pageTools.beforeLeave()) return false;
    if (widget.readOnly) return true;
    if (!_loaded || _document == null || _controller.isDrawing) return false;
    _savingForHost = true;
    try {
      await _syncFinished?.future;
      // A merge deferred until the pen is lifted may outlive the sync call.
      // Do not dispose this editor while that merge is still applying.
      await _downloadFinished?.future;
      if (!mounted) return false;
      _saveDebounce?.cancel();
      _finishActiveTextBlock();
      do {
        if (!await _saveCurrent()) return false;
      } while (_dirty && mounted);
      return mounted;
    } finally {
      _savingForHost = false;
    }
  }

  Future<void> _applyDownloadedPage(_EditorBaseline baseline) async {
    if (_applyingDownloadedPage) return;
    if (_controller.isDrawing) {
      _pendingDownloadedBaseline = baseline;
      return;
    }

    _applyingDownloadedPage = true;
    final Completer<void> finished = Completer<void>();
    _downloadFinished = finished;
    try {
      final InkDocument remote = await widget.storage.loadPage(widget.pageId);
      if (!mounted) return;
      if (_controller.isDrawing) {
        _pendingDownloadedBaseline = baseline;
        return;
      }

      final List<InkStroke> current = _controller.strokes;
      final Set<String> baselineIds =
          baseline.strokes.map((InkStroke stroke) => stroke.id).toSet();
      final Set<String> currentIds =
          current.map((InkStroke stroke) => stroke.id).toSet();
      final Set<String> locallyDeleted = baselineIds.difference(currentIds);
      final List<InkStroke> locallyAdded = current
          .where((InkStroke stroke) => !baselineIds.contains(stroke.id))
          .toList();
      final List<InkStroke> merged = remote.strokes
          .where((InkStroke stroke) => !locallyDeleted.contains(stroke.id))
          .toList();
      final Set<String> mergedIds =
          merged.map((InkStroke stroke) => stroke.id).toSet();
      for (final InkStroke stroke in locallyAdded) {
        if (mergedIds.add(stroke.id)) merged.add(stroke);
      }

      final bool hasLocalPaperChanges =
          _controller.paperStyle != baseline.paperStyle ||
              _controller.paperColorValue != baseline.paperColorValue ||
              _controller.paper != baseline.paper;
      final bool hasLocalTextChanges =
          !_sameTextBlocks(_controller.textBlocks, baseline.textBlocks);
      final bool hasLocalImageChanges =
          !_sameImageBlocks(_controller.imageBlocks, baseline.imageBlocks);
      final List<InkImageBlock> mergedImages = hasLocalImageChanges
          ? _mergeImageBlocks(
              baseline.imageBlocks,
              _controller.imageBlocks,
              remote.imageBlocks,
            )
          : remote.imageBlocks;
      final bool hasLocalChanges = locallyDeleted.isNotEmpty ||
          locallyAdded.isNotEmpty ||
          hasLocalPaperChanges ||
          hasLocalTextChanges ||
          hasLocalImageChanges;
      final InkDocument next = hasLocalChanges
          ? InkDocument(
              id: remote.id,
              title: remote.title,
              strokes: merged,
              paperStyle: hasLocalPaperChanges
                  ? _controller.paperStyle
                  : remote.paperStyle,
              paper: hasLocalPaperChanges ? _controller.paper : remote.paper,
              paperColorValue: hasLocalPaperChanges
                  ? _controller.paperColorValue
                  : remote.paperColorValue,
              pageWidth: remote.pageWidth,
              pageHeight: remote.pageHeight,
              pdfBackground: remote.pdfBackground,
              textBlocks: hasLocalTextChanges
                  ? _controller.textBlocks
                  : remote.textBlocks,
              imageBlocks: mergedImages,
              updatedAt: DateTime.now().toUtc(),
            )
          : remote;

      _pendingDownloadedBaseline = null;
      final currentDocument = InkDocument(
          id: _document!.id,
          title: _document!.title,
          strokes: _controller.strokes,
          updatedAt: _document!.updatedAt,
          paperStyle: _controller.paperStyle,
          paperColorValue: _controller.paperColorValue,
          paper: _controller.paper,
          pageWidth: _document!.pageWidth,
          pageHeight: _document!.pageHeight,
          pdfBackground: _controller.pdfBackground,
          textBlocks: _controller.textBlocks,
          imageBlocks: _controller.imageBlocks);
      if (next.hasSameContent(currentDocument)) {
        _document = next;
        return;
      }
      _loaded = false;
      _document = next;
      _controller.load(
        next.strokes,
        paperStyle: next.paperStyle,
        paperColorValue: next.paperColorValue,
        paper: next.paper,
        pdfBackground: next.pdfBackground,
        textBlocks: next.textBlocks,
        imageBlocks: next.imageBlocks,
        canvasSize: next.canvasSize(),
      );
      _syncTextController();
      setState(() {
        _loaded = true;
        _dirty = hasLocalChanges;
        _saveState = hasLocalChanges
            ? NotebookSaveState.saving
            : NotebookSaveState.saved;
      });
      if (hasLocalChanges) await _saveCurrent();
    } catch (_) {
      _pendingDownloadedBaseline = null;
      if (_dirty) {
        _saveDebounce?.cancel();
        _saveDebounce = Timer(
          const Duration(milliseconds: 150),
          _saveCurrent,
        );
      }
    } finally {
      _applyingDownloadedPage = false;
      finished.complete();
      if (identical(_downloadFinished, finished)) _downloadFinished = null;
    }
  }

  void _onControllerChanged() {
    if (!_loaded || widget.readOnly) return;
    // Pointer samples repaint only the live ink layer; UI updates on pen-up.
    if (_controller.hasLiveDraft) return;
    _syncTextController();
    if (mounted) setState(() {});
    if (_controller.isDrawing) return;
    if (_handledContentRevision == _controller.contentRevision) return;
    _handledContentRevision = _controller.contentRevision;
    _dirty = true;
    _saveDebounce?.cancel();
    final _EditorBaseline? pendingBaseline = _pendingDownloadedBaseline;
    if (pendingBaseline != null && !_applyingDownloadedPage) {
      unawaited(_applyDownloadedPage(pendingBaseline));
      return;
    }
    _saveDebounce = Timer(const Duration(milliseconds: 450), _saveCurrent);
  }

  void _syncTextController() {
    final String? blockId = _activeTextBlockId;
    if (blockId == null) return;
    InkTextBlock? active;
    for (final InkTextBlock block in _controller.textBlocks) {
      if (block.id == blockId) active = block;
    }
    if (active == null) {
      _activeTextBlockId = null;
      if (!_manualTextPlacement && _isWindows) _navigationUnlocked = true;
      _textController.clear();
      _textFocus.unfocus();
      return;
    }
    final String text = active.text;
    if (_textController.text == text) return;
    final int oldOffset = _textController.selection.extentOffset;
    final int offset =
        oldOffset < 0 ? text.length : oldOffset.clamp(0, text.length);
    _textController.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: offset),
    );
  }

  void _focusTextEditor() {
    if (_activeTextBlockId == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _textFocus.requestFocus();
    });
  }

  InkTextBlock? get _activeTextBlock {
    final String? id = _activeTextBlockId;
    if (id == null) return null;
    for (final InkTextBlock block in _controller.textBlocks) {
      if (block.id == id) return block;
    }
    return null;
  }

  bool _sameTextBlocks(
    List<InkTextBlock> first,
    List<InkTextBlock> second,
  ) {
    if (first.length != second.length) return false;
    for (int index = 0; index < first.length; index++) {
      final InkTextBlock a = first[index];
      final InkTextBlock b = second[index];
      if (a.id != b.id ||
          a.text != b.text ||
          a.dx != b.dx ||
          a.dy != b.dy ||
          a.width != b.width ||
          a.fontSize != b.fontSize ||
          a.colorValue != b.colorValue ||
          a.fontFamily != b.fontFamily ||
          a.bold != b.bold ||
          a.italic != b.italic ||
          a.alignment != b.alignment ||
          a.backgroundColorValue != b.backgroundColorValue ||
          a.hasBorder != b.hasBorder) {
        return false;
      }
    }
    return true;
  }

  bool _sameImageBlocks(
    List<InkImageBlock> first,
    List<InkImageBlock> second,
  ) {
    if (first.length != second.length) return false;
    for (int index = 0; index < first.length; index++) {
      if (!_sameImageBlock(first[index], second[index])) return false;
    }
    return true;
  }

  bool _sameImageBlock(InkImageBlock? first, InkImageBlock? second) {
    if (first == null || second == null) return first == second;
    return first.id == second.id &&
        first.assetId == second.assetId &&
        first.sourceName == second.sourceName &&
        first.formula == second.formula &&
        first.dx == second.dx &&
        first.dy == second.dy &&
        first.width == second.width &&
        first.height == second.height &&
        first.rotation == second.rotation;
  }

  List<InkImageBlock> _mergeImageBlocks(
    List<InkImageBlock> baseline,
    List<InkImageBlock> local,
    List<InkImageBlock> remote,
  ) {
    final Map<String, InkImageBlock> baseById = <String, InkImageBlock>{
      for (final InkImageBlock block in baseline) block.id: block,
    };
    final Map<String, InkImageBlock> localById = <String, InkImageBlock>{
      for (final InkImageBlock block in local) block.id: block,
    };
    final Map<String, InkImageBlock> remoteById = <String, InkImageBlock>{
      for (final InkImageBlock block in remote) block.id: block,
    };
    final List<String> ids = <String>[
      ...local.map((InkImageBlock block) => block.id),
      ...remote
          .map((InkImageBlock block) => block.id)
          .where((String id) => !localById.containsKey(id)),
    ];
    final List<InkImageBlock> merged = <InkImageBlock>[];
    for (final String id in ids) {
      final InkImageBlock? base = baseById[id];
      final InkImageBlock? localBlock = localById[id];
      final InkImageBlock? remoteBlock = remoteById[id];
      if (_sameImageBlock(localBlock, base)) {
        if (remoteBlock != null) merged.add(remoteBlock);
      } else if (_sameImageBlock(remoteBlock, base)) {
        if (localBlock != null) merged.add(localBlock);
      } else if (localBlock != null) {
        merged.add(localBlock);
      } else if (remoteBlock != null && base == null) {
        merged.add(remoteBlock);
      }
    }
    return merged;
  }

  Future<void> _insertImage() async {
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
      await _addImportedImage(imported);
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
      await _addImportedImage(imported);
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
      await _addImportedImage(imported);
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

  Future<bool> _insertExternalImage(Uint8List bytes, String sourceName) async {
    if (widget.readOnly || !await _saveForHost()) {
      throw StateError('A página não está pronta para receber o recorte.');
    }
    _savingForHost = true;
    ImportedImageAsset? imported;
    bool attached = false;
    try {
      imported = await widget.storage
          .importImageBytes(bytes: bytes, sourceName: sourceName);
      if (!mounted) throw StateError('A página foi fechada.');
      await _addImportedImage(imported, placeInViewport: true);
      attached = true;
      _saveDebounce?.cancel();
      return await _saveCurrent();
    } catch (_) {
      if (!attached && imported != null) {
        await widget.storage.discardImageAsset(imported.id);
      }
      rethrow;
    } finally {
      _savingForHost = false;
    }
  }

  Future<void> _addImportedImage(ImportedImageAsset imported,
      {bool placeInViewport = false}) async {
    final InkDocument? document = _document;
    if (document == null) throw StateError('Página indisponível.');
    final image_lib.Image? decoded =
        image_lib.decodeImage(await imported.file.readAsBytes());
    if (decoded == null || decoded.width <= 0 || decoded.height <= 0) {
      throw const FormatException('Formato de imagem não reconhecido.');
    }
    if (!mounted) throw StateError('A página foi fechada.');
    final Size pageSize = document.canvasSize();
    final Size? viewport = placeInViewport ? _editorViewport : null;
    final double zoom = _currentNavigationScale(_transformation.value);
    final double widthLimit = math.min(pageSize.width * 0.65,
        viewport == null ? pageSize.width : viewport.width / zoom * 0.8);
    final double heightLimit = math.min(
        pageSize.height * 0.65,
        viewport == null
            ? pageSize.height
            : math.max(24, viewport.height - _toolbarClearance) / zoom * 0.7);
    final double scale = math.min(
      1,
      math.min(
        widthLimit / decoded.width,
        heightLimit / decoded.height,
      ),
    );
    final double width = math.max(1, decoded.width * scale).toDouble();
    final double height = math.max(1, decoded.height * scale).toDouble();
    final Offset center = viewport == null
        ? Offset(pageSize.width / 2, pageSize.height / 2)
        : _transformation.toScene(Offset(viewport.width / 2,
                math.max(24, viewport.height - _toolbarClearance) / 2)) -
            const Offset(_pageMargin, _pageMargin);
    _controller.addImageBlock(
      assetId: imported.id,
      sourceName: imported.sourceName,
      width: width,
      height: height,
      position: Offset(
        (center.dx - width / 2).clamp(0, pageSize.width - width),
        (center.dy - height / 2).clamp(0, pageSize.height - height),
      ),
    );
  }

  Future<void> _cropSelectedImage() async {
    final InkImageBlock? selected = _controller.selectedImage;
    if (selected == null) return;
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
      if (_controller.selectedImage?.id != selected.id) {
        await widget.storage.discardImageAsset(imported.id);
        return;
      }
      _controller.replaceSelectedImageAsset(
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

  void _activateTextBlock(InkTextBlock block, {Offset? localPosition}) {
    if (!_controller.layerEditable(block.layerId)) return;
    if (_activeTextBlockId != block.id) _discardEmptyActiveTextBlock();
    final bool alignedToPaper = _controller.pdfBackground == null &&
        paperAlignsTypedText(_controller.paperStyle);
    final double pageWidth = _document?.canvasSize().width ?? _pageSize.width;
    final InkTextBlock active = _controller.resizeTextBlock(
      block.id,
      inkTextBlockMaximumWidth(block,
          existingBlocks: _controller.textBlocks,
          existingImages: _controller.imageBlocks,
          alignedToPaper: alignedToPaper,
          pageWidth: pageWidth,
          paper: _controller.paper),
    );
    setState(() {
      _activeTextBlockId = active.id;
      _textController.value = TextEditingValue(
        text: active.text,
        selection: TextSelection.collapsed(
          offset: localPosition == null
              ? active.text.length
              : inkTextOffsetAt(block, localPosition,
                  alignedToPaper: alignedToPaper, paper: _controller.paper),
        ),
      );
    });
    _focusTextEditor();
  }

  void _startTextAt(Offset position, Size pageSize) {
    if (!_isWindows ||
        widget.readOnly ||
        !_loaded ||
        !(Offset.zero & pageSize).contains(position)) {
      return;
    }
    final bool aligned = _controller.pdfBackground == null &&
        paperAlignsTypedText(_controller.paperStyle);
    InkTextBlock? existing;
    for (final block in _controller.visibleTextBlocks.reversed) {
      if (inkTextBlockBounds(block,
              alignedToPaper: aligned, paper: _controller.paper)
          .contains(position)) {
        existing = block;
        break;
      }
    }
    if (existing == null &&
        _controller.imageBlocks
            .any((image) => image.bounds.contains(position))) {
      return;
    }
    setState(() {
      _manualTextPlacement = false;
      _navigationUnlocked = false;
    });
    _controller.selectTool(EditorTool.text);
    if (existing != null) {
      _activateTextBlock(existing,
          localPosition: position - Offset(existing.dx, existing.dy));
    } else {
      _createTextBlock(position, pageSize);
    }
  }

  void _createTextBlock(Offset position, Size pageSize) {
    if (!_controller.canCreateObjects) return;
    if (!_isWindows ||
        _navigationUnlocked ||
        _controller.tool != EditorTool.text) {
      return;
    }
    _discardEmptyActiveTextBlock();
    final bool alignToPaper = _controller.pdfBackground == null &&
        paperAlignsTypedText(_controller.paperStyle);
    final InkTextPlacement? placement = findAvailableTextPlacement(
        desiredPosition: position,
        pageSize: pageSize,
        paperStyle: _controller.paperStyle,
        alignedToPaper: alignToPaper,
        existingBlocks: _controller.textBlocks,
        existingImages: _controller.imageBlocks,
        paper: _controller.paper);
    if (placement == null) {
      if (!_manualTextPlacement) setState(() => _navigationUnlocked = true);
      _showTextPlacementBlocked();
      return;
    }
    final InkTextBlock block = _controller.addTextBlock(
      placement.position,
      pageWidth: pageSize.width,
      preferredWidth: placement.width,
    );
    _activateTextBlock(block);
  }

  void _discardEmptyActiveTextBlock() {
    final String? blockId = _activeTextBlockId;
    if (blockId == null) return;
    InkTextBlock? active;
    for (final InkTextBlock block in _controller.textBlocks) {
      if (block.id == blockId) active = block;
    }
    if (active == null || active.text.trim().isNotEmpty) return;
    _activeTextBlockId = null;
    _textController.clear();
    _controller.removeTextBlock(blockId);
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

  void _updateActiveText(String text) {
    final String? blockId = _activeTextBlockId;
    if (blockId == null) return;
    InkTextBlock? current;
    for (final InkTextBlock block in _controller.textBlocks) {
      if (block.id == blockId) current = block;
    }
    if (current == null) return;
    final bool alignedToPaper = _controller.pdfBackground == null &&
        paperAlignsTypedText(_controller.paperStyle);
    final InkTextBlock candidate = current.copyWith(text: text);
    if (typedTextWouldOverlap(
        candidate: candidate,
        existingBlocks: _controller.textBlocks,
        existingImages: _controller.imageBlocks,
        alignedToPaper: alignedToPaper,
        paper: _controller.paper)) {
      _textController.value = TextEditingValue(
        text: current.text,
        selection: TextSelection.collapsed(offset: current.text.length),
      );
      _showTextPlacementBlocked(growing: true);
      return;
    }
    _controller.updateTextBlock(blockId, text);
  }

  void _applyActiveTextFormatting(InkTextBlock candidate) {
    final InkTextBlock? current = _activeTextBlock;
    if (current == null || current.id != candidate.id) return;
    final bool alignedToPaper = _controller.pdfBackground == null &&
        paperAlignsTypedText(_controller.paperStyle);
    if (typedTextWouldOverlap(
        candidate: candidate,
        existingBlocks: _controller.textBlocks,
        existingImages: _controller.imageBlocks,
        alignedToPaper: alignedToPaper,
        paper: _controller.paper)) {
      _showTextPlacementBlocked(growing: true);
      return;
    }
    _controller.updateTextBlockFormatting(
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
    _focusTextEditor();
  }

  void _resizeActiveTextBlock(double requestedWidth) {
    final InkTextBlock? current = _activeTextBlock;
    if (current == null) return;
    final bool alignedToPaper = _controller.pdfBackground == null &&
        paperAlignsTypedText(_controller.paperStyle);
    final double pageWidth = _document?.canvasSize().width ?? _pageSize.width;
    final double maximum = inkTextBlockMaximumWidth(current,
        existingBlocks: _controller.textBlocks,
        existingImages: _controller.imageBlocks,
        alignedToPaper: alignedToPaper,
        pageWidth: pageWidth,
        paper: _controller.paper);
    final double width =
        requestedWidth.clamp(inkMinimumTextBlockWidth, maximum).toDouble();
    _controller.resizeTextBlock(current.id, width);
    _focusTextEditor();
  }

  void _applyListStyle(InkTextListStyle style) {
    if (_activeTextBlock == null) return;
    final TextEditingValue next =
        applyInkTextListStyle(_textController.value, style);
    _textController.value = next;
    _updateActiveText(next.text);
    _focusTextEditor();
  }

  void _beginMoveTextBlock(InkTextBlock block) {
    if (_activeTextBlockId != null && _activeTextBlockId != block.id) {
      _finishActiveTextBlock();
    }
    _movingTextBlockId = block.id;
    _textMoveOrigin = Offset(block.dx, block.dy);
    _textMoveDelta = Offset.zero;
    _controller.beginTextBlockTransform(block.id);
  }

  void _moveTextBlock(InkTextBlock original, Offset delta) {
    if (_movingTextBlockId != original.id || _textMoveOrigin == null) return;
    _textMoveDelta += delta;
    final Size pageSize = _document?.canvasSize() ?? _pageSize;
    final bool alignedToPaper = _controller.pdfBackground == null &&
        paperAlignsTypedText(_controller.paperStyle);
    final Offset raw = _textMoveOrigin! + _textMoveDelta;
    final double occupiedWidth = math.max(
        inkMinimumTextBlockWidth,
        inkTextBlockBounds(original,
                alignedToPaper: alignedToPaper, paper: _controller.paper)
            .width);
    final double dx = raw.dx
        .clamp(24, math.max(24, pageSize.width - occupiedWidth - 24))
        .toDouble();
    final double dy = alignedToPaper
        ? snapTypedTextTopToPaper(raw.dy, _controller.paperStyle,
            fontSize: original.fontSize,
            minTop: 24,
            maxTop: math.max(24, pageSize.height - 72),
            paper: _controller.paper)
        : raw.dy.clamp(24, math.max(24, pageSize.height - 72)).toDouble();
    final InkTextBlock candidate = original.copyWith(
        dx: dx,
        dy: dy,
        width: math.min(original.width, pageSize.width - dx - 24));
    if (typedTextWouldOverlap(
        candidate: candidate,
        existingBlocks: _controller.textBlocks,
        existingImages: _controller.imageBlocks,
        alignedToPaper: alignedToPaper,
        paper: _controller.paper)) {
      return;
    }
    _controller.moveTextBlock(original.id, Offset(dx, dy),
        width: candidate.width);
  }

  void _endMoveTextBlock() {
    _movingTextBlockId = null;
    _textMoveOrigin = null;
    _textMoveDelta = Offset.zero;
    _controller.endTextBlockTransform();
  }

  void _cancelMoveTextBlock() {
    _movingTextBlockId = null;
    _textMoveOrigin = null;
    _textMoveDelta = Offset.zero;
    _controller.cancelTextBlockTransform();
  }

  void _deleteActiveTextBlock() {
    final String? blockId = _activeTextBlockId;
    if (blockId == null) return;
    _activeTextBlockId = null;
    if (!_manualTextPlacement) _navigationUnlocked = true;
    _textFocus.unfocus();
    _textController.clear();
    _controller.removeTextBlock(blockId);
  }

  void _finishActiveTextBlock() {
    final String? blockId = _activeTextBlockId;
    if (blockId == null) return;
    InkTextBlock? block;
    for (final InkTextBlock candidate in _controller.textBlocks) {
      if (candidate.id == blockId) block = candidate;
    }
    setState(() {
      _activeTextBlockId = null;
      if (!_manualTextPlacement && _isWindows) _navigationUnlocked = true;
    });
    _textFocus.unfocus();
    _textController.clear();
    if (block != null && block.text.trim().isEmpty) {
      _controller.removeTextBlock(blockId);
    }
  }

  List<Widget> _buildTextBlocks() {
    final bool textMode = !widget.readOnly &&
        _isWindows &&
        !_navigationUnlocked &&
        _controller.tool == EditorTool.text;
    final bool alignedToPaper = _controller.pdfBackground == null &&
        paperAlignsTypedText(_controller.paperStyle);
    return _controller.visibleTextBlocks.map((InkTextBlock block) {
      final bool editing = textMode &&
          _activeTextBlockId == block.id &&
          _controller.layerEditable(block.layerId);
      return Positioned(
        left: block.dx,
        top: block.dy,
        width: inkTextBlockVisibleWidth(block,
            alignedToPaper: alignedToPaper,
            editing: editing,
            paper: _controller.paper),
        child: InkTextBlockView(
            key: ValueKey<String>(block.id),
            block: block,
            editing: editing,
            interactive: textMode &&
                _manualTextPlacement &&
                _controller.layerEditable(block.layerId),
            alignedToPaper: alignedToPaper,
            selected: _controller.selectedTextBlockIds.contains(block.id),
            controller: _textController,
            focusNode: _textFocus,
            onTap: () => _activateTextBlock(block),
            onTapPosition: (Offset position) =>
                _activateTextBlock(block, localPosition: position),
            onChanged: _updateActiveText,
            onMoveStart: () => _beginMoveTextBlock(block),
            onMoveUpdate: (Offset delta) => _moveTextBlock(block, delta),
            onMoveEnd: _endMoveTextBlock,
            onMoveCancel: _cancelMoveTextBlock,
            paper: _controller.paper),
      );
    }).toList();
  }

  Future<bool> _saveCurrent() async {
    final Future<bool>? activeSave = _saveOperation;
    if (activeSave != null) {
      await activeSave;
      if (!_dirty) return true;
    }
    if (!_loaded || !_dirty || _document == null) return true;

    final Future<bool> operation = _performSave();
    _saveOperation = operation;
    final bool result = await operation;
    if (identical(_saveOperation, operation)) _saveOperation = null;
    return result;
  }

  Future<bool> _performSave() async {
    if (mounted) setState(() => _saveState = NotebookSaveState.saving);
    _dirty = false;
    final InkDocument current = _document!;
    final InkDocument next = InkDocument(
      id: current.id,
      title: current.title,
      strokes: _controller.strokes,
      paperStyle: _controller.paperStyle,
      paperColorValue: _controller.paperColorValue,
      paper: _controller.paper,
      pageWidth: current.pageWidth,
      pageHeight: current.pageHeight,
      pdfBackground: _controller.pdfBackground,
      textBlocks: _controller.textBlocks,
      imageBlocks: _controller.imageBlocks,
      updatedAt: DateTime.now().toUtc(),
    );
    try {
      await widget.storage.savePage(widget.notebookId, next);
      _document = next;
      widget.onSaved();
      if (mounted) {
        setState(() {
          _saveState =
              _dirty ? NotebookSaveState.saving : NotebookSaveState.saved;
        });
      }
      if (_dirty) {
        _saveDebounce?.cancel();
        _saveDebounce = Timer(const Duration(milliseconds: 150), _saveCurrent);
      }
      return true;
    } catch (_) {
      _dirty = true;
      if (mounted) setState(() => _saveState = NotebookSaveState.error);
      return false;
    }
  }

  Future<void> _flushAndPop() async {
    if (!await _pageTools.beforeLeave()) return;
    _saveDebounce?.cancel();
    final bool saved = await _saveCurrent();
    if (!mounted) return;
    if (!saved) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Não foi possível salvar esta página.')),
      );
      return;
    }
    setState(() => _allowPop = true);
    Navigator.of(context).pop(true);
  }

  Future<void> _confirmClear() async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('Limpar esta página?'),
        content: const Text(
          'Todos os traços e o texto serão removidos. Você ainda poderá usar Desfazer.',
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
    if (confirmed ?? false) _controller.clear();
  }

  Future<void> _switchToContinuousPage() async {
    if (!await _pageTools.beforeLeave()) return;
    final Future<void> Function(String pageId)? switchMode =
        widget.onSwitchToContinuousPage;
    final Widget Function(String pageId)? buildContinuous =
        widget.continuousEditorBuilder;
    if (switchMode == null || buildContinuous == null || _document == null) {
      return;
    }
    _saveDebounce?.cancel();
    if (!await _saveCurrent() || !mounted) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Não foi possível salvar antes de trocar o modo.'),
          ),
        );
      }
      return;
    }
    try {
      await switchMode(widget.pageId);
      if (!mounted) return;
      setState(() => _allowPop = true);
      await Navigator.of(context).pushReplacement<void, void>(
        MaterialPageRoute<void>(
          builder: (BuildContext context) => buildContinuous(widget.pageId),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Não foi possível trocar o modo de página.')),
      );
    }
  }

  Future<void> _changePageSize() async {
    final InkDocument? document = _document;
    if (document == null || document.pdfBackground != null) return;
    final TextEditingController widthController = TextEditingController(
      text: document.pageWidth.round().toString(),
    );
    final TextEditingController heightController = TextEditingController(
      text: document.pageHeight.round().toString(),
    );
    String? error;
    final Size? chosen = await showDialog<Size>(
      context: context,
      builder: (BuildContext context) => StatefulBuilder(
        builder: (BuildContext context, StateSetter setDialogState) =>
            AlertDialog(
          title: const Text('Tamanho da página'),
          content: SizedBox(
            width: 430,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Text(
                  'Escolha qualquer tamanho entre 300 e 10.000. A largura e a altura usam a mesma escala dos traços.',
                ),
                const SizedBox(height: 16),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: TextField(
                        controller: widthController,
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
                        controller: heightController,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Altura',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                  ],
                ),
                if (error != null) ...<Widget>[
                  const SizedBox(height: 10),
                  Text(
                    error!,
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
                ],
              ],
            ),
          ),
          actions: <Widget>[
            ReadingOptionsButton(storage: widget.storage),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () {
                final double? width = double.tryParse(
                  widthController.text.trim().replaceAll(',', '.'),
                );
                final double? height = double.tryParse(
                  heightController.text.trim().replaceAll(',', '.'),
                );
                if (width == null ||
                    height == null ||
                    width < 300 ||
                    height < 300 ||
                    width > 10000 ||
                    height > 10000) {
                  setDialogState(() {
                    error = 'Use valores entre 300 e 10.000.';
                  });
                  return;
                }
                Navigator.pop(context, Size(width, height));
              },
              child: const Text('Aplicar'),
            ),
          ],
        ),
      ),
    );
    widthController.dispose();
    heightController.dispose();
    if (chosen == null || !mounted) return;
    _saveDebounce?.cancel();
    if (!await _saveCurrent()) return;
    await widget.storage.resizePage(
      widget.notebookId,
      widget.pageId,
      chosen.width,
      chosen.height,
    );
    widget.onSaved();
    _transformation.value = Matrix4.identity();
    await _load();
  }

  double _pdfFitScale(Size viewport, Size pageSize) {
    final double availableHeight =
        viewport.height > _visibleToolbarClearance + 24
            ? viewport.height - _visibleToolbarClearance
            : viewport.height;
    final double totalWidth = pageSize.width + (_pageMargin * 2);
    final double totalHeight = pageSize.height + (_pageMargin * 2);
    final double widthScale = viewport.width / totalWidth;
    final double heightScale = availableHeight / totalHeight;
    final double fitted = widthScale < heightScale ? widthScale : heightScale;
    return fitted > 1 ? 1 : fitted;
  }

  void _schedulePdfFit(
    Size viewport,
    Size pageSize,
    PdfPageBackground? background,
  ) {
    _editorViewport = viewport;
    _editorPageSize = pageSize;
    final String key =
        '${widget.pageId}:${background?.assetId}:${background?.pageNumber}';
    if (widget.embedded && _lastAutoFitKey == key) return;
    if (_lastAutoFitKey == key && _lastAutoFitViewport == viewport) return;
    _lastAutoFitKey = key;
    _lastAutoFitViewport = viewport;
    if (_fitScheduled) return;
    _fitScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _fitScheduled = false;
      if (!mounted) return;
      final saved = _restoreView;
      _restoreView = null;
      if (saved == null) {
        _fitPdfToScreen();
      } else {
        final scale = ReadingPosition.number(saved, 'scale', 1, .05, 8);
        _navigationUnlocked = saved['unlocked'] == true;
        _transformation.value = Matrix4.identity()
          ..setEntry(0, 0, scale)
          ..setEntry(1, 1, scale)
          ..setTranslationRaw(
              ReadingPosition.number(saved, 'x', 0, -100000, 100000),
              ReadingPosition.number(saved, 'y', 0, -100000, 100000),
              0);
      }
    });
  }

  void _fitPdfToScreen() {
    final Size? viewport = _editorViewport;
    final Size? pageSize = _editorPageSize;
    if (viewport == null || pageSize == null) return;
    final double scale = _pdfFitScale(viewport, pageSize);
    final double availableHeight =
        viewport.height > _visibleToolbarClearance + 24
            ? viewport.height - _visibleToolbarClearance
            : viewport.height;
    final double totalWidth = pageSize.width + (_pageMargin * 2);
    final double totalHeight = pageSize.height + (_pageMargin * 2);
    final double offsetX = (viewport.width - totalWidth * scale) / 2;
    final double offsetY = (availableHeight - totalHeight * scale) / 2;
    final Matrix4 fitted = Matrix4.identity()
      ..setEntry(0, 0, scale)
      ..setEntry(1, 1, scale)
      ..setTranslationRaw(offsetX, offsetY, 0);
    _transformation.value = fitted;
  }

  Offset _clampNavigation(double scale, Offset proposed) {
    final Size? viewport = _editorViewport;
    final Size? pageSize = _editorPageSize;
    if (viewport == null || pageSize == null) return proposed;
    final double availableHeight =
        viewport.height > _visibleToolbarClearance + 24
            ? viewport.height - _visibleToolbarClearance
            : viewport.height;
    final double pageWidth = pageSize.width * scale;
    final double pageHeight = pageSize.height * scale;
    final double margin = _pageMargin * scale;
    final double visibleX = math.min(_minimumVisiblePageEdge, pageWidth / 2);
    final double visibleY = math.min(_minimumVisiblePageEdge, pageHeight / 2);
    final double minX = visibleX - margin - pageWidth;
    final double maxX = viewport.width - visibleX - margin;
    final double minY = visibleY - margin - pageHeight;
    final double maxY = availableHeight - visibleY - margin;
    final double x = proposed.dx.clamp(minX, maxX).toDouble();
    final double y = proposed.dy.clamp(minY, maxY).toDouble();
    return Offset(x, y);
  }

  double _currentNavigationScale(Matrix4 matrix) => matrix.storage[0].abs();

  void _handleNavigationScaleStart(ScaleStartDetails details) {
    if (_pageTools.isPlacing) return;
    final Matrix4 current = _transformation.value;
    final translation = current.getTranslation();
    _navigationStartScale = _currentNavigationScale(current);
    _navigationStartFocal = details.localFocalPoint;
    _navigationStartTranslation = Offset(translation.x, translation.y);
  }

  void _handleNavigationScaleUpdate(ScaleUpdateDetails details) {
    if (_imageGesture.blocksNavigation && details.pointerCount < 2) return;
    if (_pageTools.isPlacing) return;
    final double nextScale = (_navigationStartScale * details.scale)
        .clamp(_navigationMinScale, 5)
        .toDouble();
    final double ratio = nextScale / _navigationStartScale;
    final Offset proposed = Offset(
      details.localFocalPoint.dx -
          (_navigationStartFocal.dx - _navigationStartTranslation.dx) * ratio,
      details.localFocalPoint.dy -
          (_navigationStartFocal.dy - _navigationStartTranslation.dy) * ratio,
    );
    final Offset clamped = _clampNavigation(nextScale, proposed);
    _transformation.value = Matrix4.identity()
      ..setEntry(0, 0, nextScale)
      ..setEntry(1, 1, nextScale)
      ..setTranslationRaw(clamped.dx, clamped.dy, 0);
  }

  void _handleNavigationPointerDown(PointerDownEvent event) {
    _imageGesture.viewportDown(event);
    if (_pageTools.isPlacing ||
        !_isWindows ||
        widget.pdfSelectionController?.enabled == true ||
        !_navigationUnlocked ||
        _imageGesture.owns(event.pointer) ||
        _controller.tool == EditorTool.lasso ||
        event.kind != PointerDeviceKind.mouse) {
      return;
    }
    _mouseNavigationPointer = event.pointer;
  }

  void _handleNavigationPointerMove(PointerMoveEvent event) {
    if (event.pointer != _mouseNavigationPointer ||
        event.kind != PointerDeviceKind.mouse) {
      return;
    }
    final Matrix4 current = _transformation.value;
    final double scale = _currentNavigationScale(current);
    final translation = current.getTranslation();
    final Offset proposed = Offset(translation.x, translation.y) + event.delta;
    final Offset clamped = _clampNavigation(scale, proposed);
    _transformation.value = Matrix4.identity()
      ..setEntry(0, 0, scale)
      ..setEntry(1, 1, scale)
      ..setTranslationRaw(clamped.dx, clamped.dy, 0);
  }

  void _handleNavigationPointerEnd(PointerEvent event) {
    _imageGesture.viewportEnd(event);
    if (event.pointer == _mouseNavigationPointer) {
      _mouseNavigationPointer = null;
    }
  }

  void _handleNavigationPointerSignal(PointerSignalEvent event) {
    if (_pageTools.isPlacing) return;
    if (!_isWindows || event is! PointerScrollEvent) return;
    // The navigation lock governs mouse dragging, not the wheel. Scrolling
    // must remain available while typing or manipulating an image.
    GestureBinding.instance.pointerSignalResolver.register(
      event,
      (PointerSignalEvent resolved) {
        final PointerScrollEvent scroll = resolved as PointerScrollEvent;
        final Matrix4 current = _transformation.value;
        final double oldScale = _currentNavigationScale(current);
        final translation = current.getTranslation();
        if (!HardwareKeyboard.instance.isControlPressed) {
          final Offset proposed = Offset(
            translation.x - scroll.scrollDelta.dx,
            translation.y - scroll.scrollDelta.dy,
          );
          final Offset clamped = _clampNavigation(oldScale, proposed);
          _transformation.value = Matrix4.identity()
            ..setEntry(0, 0, oldScale)
            ..setEntry(1, 1, oldScale)
            ..setTranslationRaw(clamped.dx, clamped.dy, 0);
          return;
        }
        if (scroll.scrollDelta.dy == 0) return;
        final double factor = scroll.scrollDelta.dy > 0 ? 0.9 : 1.1;
        final double nextScale =
            (oldScale * factor).clamp(_navigationMinScale, 5).toDouble();
        if (nextScale == oldScale) return;
        final double ratio = nextScale / oldScale;
        final Offset focal = scroll.localPosition;
        final Offset proposed = Offset(
          focal.dx - (focal.dx - translation.x) * ratio,
          focal.dy - (focal.dy - translation.y) * ratio,
        );
        final Offset clamped = _clampNavigation(nextScale, proposed);
        _transformation.value = Matrix4.identity()
          ..setEntry(0, 0, nextScale)
          ..setEntry(1, 1, nextScale)
          ..setTranslationRaw(clamped.dx, clamped.dy, 0);
      },
    );
  }

  void _toggleNavigationLock() {
    setState(() => _navigationUnlocked = !_navigationUnlocked);
    _manualTextPlacement = !_navigationUnlocked;
    if (_navigationUnlocked) {
      _finishActiveTextBlock();
    } else if (_isWindows) {
      _controller.selectTool(EditorTool.text);
    }
  }

  @override
  void dispose() {
    _rememberView();
    _reading.dispose();
    _transformation.removeListener(_rememberView);
    _tabSession?.unregister(this);
    if (identical(widget.editorController?._state, this)) {
      widget.editorController?._state = null;
    }
    WidgetsBinding.instance.removeObserver(this);
    if (!widget.readOnly) {
      HardwareKeyboard.instance.removeHandler(_handleKeyEvent);
    }
    _autoSyncTimer?.cancel();
    _saveDebounce?.cancel();
    _controller.removeListener(_onControllerChanged);
    _controller.dispose();
    _transformation.dispose();
    _textController.dispose();
    _textFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final InkDocument? document = _document;
    final PdfPageBackground? pdfBackground = _controller.pdfBackground;
    final Size pageSize = document?.canvasSize() ?? _pageSize;
    return PopScope<Object?>(
      canPop: widget.embedded || _allowPop,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (!didPop && !widget.embedded) _flushAndPop();
      },
      child: AndroidEditorScaffold(
        appBar: AppBar(
          automaticallyImplyLeading: !widget.embedded,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(document?.title ?? 'Página',
                  maxLines: 1, overflow: TextOverflow.ellipsis),
              if (!widget.embedded)
                Text(
                  widget.notebookTitle,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.normal,
                  ),
                ),
            ],
          ),
          actions: <Widget>[
            const AndroidWritingModeButton(),
            if (_loaded && document != null)
              PageBookmarkButton(
                storage: widget.storage,
                notebookId: widget.notebookId,
                pageId: document.id,
                onChanged: widget.onSaved,
              ),
            if (_isWindows && !widget.readOnly)
              IconButton(
                tooltip: _navigationUnlocked
                    ? 'Prender tela para escrever'
                    : 'Desbloquear tela para mover',
                onPressed: _toggleNavigationLock,
                icon: Icon(
                  _navigationUnlocked ? Icons.lock_open : Icons.lock_outline,
                ),
              ),
            if (widget.continuousEditorBuilder != null)
              IconButton(
                tooltip: 'Usar rolagem contínua',
                onPressed: _loaded ? _switchToContinuousPage : null,
                icon: const Icon(Icons.view_agenda_outlined),
              ),
            if (!widget.readOnly && document != null && pdfBackground == null)
              IconButton(
                tooltip: 'Tamanho da página',
                onPressed: _changePageSize,
                icon: const Icon(Icons.aspect_ratio_outlined),
              ),
            if (pdfBackground != null || widget.embedded)
              IconButton(
                tooltip: 'Ajustar página inteira',
                onPressed: _fitPdfToScreen,
                icon: const Icon(Icons.fit_screen_outlined),
              ),
            if (!widget.readOnly) _SaveIndicator(state: _saveState),
            const SizedBox(width: 12),
          ],
        ),
        body: PageToolsHost(
          storage: widget.storage,
          notebookId: widget.notebookId,
          document: !widget.readOnly && _loaded ? document : null,
          ink: !widget.readOnly && _loaded ? _controller : null,
          controller: _pageTools,
          onSaved: widget.onSaved,
          saveInk: _saveCurrent,
          child: AndroidEditorWorkspace(
            controller: !widget.readOnly && _loaded && document != null
                ? _controller
                : null,
            pageId: document?.id,
            storage: widget.storage,
            child: Stack(
              children: <Widget>[
                EditorCanvasPosition(
                  child: _loaded && document != null
                      ? LayoutBuilder(
                          builder: (
                            BuildContext context,
                            BoxConstraints constraints,
                          ) {
                            final Size viewport = constraints.biggest;
                            _editorViewport = viewport;
                            _editorPageSize = pageSize;
                            if (_restoreView != null ||
                                pdfBackground != null ||
                                widget.embedded) {
                              _schedulePdfFit(
                                viewport,
                                pageSize,
                                pdfBackground,
                              );
                            }
                            final double fitScale =
                                _pdfFitScale(viewport, pageSize);
                            final double minScale =
                                (fitScale * 0.45).clamp(0.05, 1).toDouble();
                            _navigationMinScale = minScale;
                            return ReadingNavigationOverlay(
                                storage: widget.storage,
                                ink: _controller,
                                navigation: _transformation,
                                visibleRect: () {
                                  final scale =
                                      _transformation.value.entry(0, 0);
                                  final translation =
                                      _transformation.value.getTranslation();
                                  return Rect.fromLTWH(
                                      -translation.x / scale - _pageMargin,
                                      -translation.y / scale - _pageMargin,
                                      viewport.width / scale,
                                      viewport.height / scale);
                                },
                                onNavigate: (point) {
                                  final scale =
                                      _transformation.value.entry(0, 0);
                                  _transformation.value = Matrix4.identity()
                                    ..translateByDouble(
                                        viewport.width / 2 -
                                            (point.dx + _pageMargin) * scale,
                                        viewport.height / 2 -
                                            (point.dy + _pageMargin) * scale,
                                        0,
                                        1)
                                    ..scaleByDouble(scale, scale, 1, 1);
                                },
                                child: NightReadingSurface(
                                    storage: widget.storage,
                                    child: Listener(
                                      behavior: HitTestBehavior.opaque,
                                      onPointerDown:
                                          _handleNavigationPointerDown,
                                      onPointerMove:
                                          _handleNavigationPointerMove,
                                      onPointerUp: _handleNavigationPointerEnd,
                                      onPointerCancel:
                                          _handleNavigationPointerEnd,
                                      onPointerSignal:
                                          _handleNavigationPointerSignal,
                                      child: GestureDetector(
                                        key: const ValueKey<String>(
                                          'editor-navigation-surface',
                                        ),
                                        behavior: HitTestBehavior.opaque,
                                        supportedDevices: const <PointerDeviceKind>{
                                          PointerDeviceKind.touch,
                                        },
                                        onScaleStart:
                                            _handleNavigationScaleStart,
                                        onScaleUpdate:
                                            _handleNavigationScaleUpdate,
                                        child: ClipRect(
                                          child: OverflowBox(
                                            alignment: Alignment.topLeft,
                                            minWidth: pageSize.width +
                                                (_pageMargin * 2),
                                            maxWidth: pageSize.width +
                                                (_pageMargin * 2),
                                            minHeight: pageSize.height +
                                                (_pageMargin * 2),
                                            maxHeight: pageSize.height +
                                                (_pageMargin * 2),
                                            child: AnimatedBuilder(
                                              animation: _transformation,
                                              builder: (
                                                BuildContext context,
                                                Widget? child,
                                              ) =>
                                                  Transform(
                                                key: const ValueKey<String>(
                                                  'editor-page-transform',
                                                ),
                                                alignment: Alignment.topLeft,
                                                transform:
                                                    _transformation.value,
                                                transformHitTests: true,
                                                child: child,
                                              ),
                                              child: Padding(
                                                padding: const EdgeInsets.all(
                                                    _pageMargin),
                                                child: DecoratedBox(
                                                  decoration: BoxDecoration(
                                                    color: pdfBackground == null
                                                        ? _controller.paperColor
                                                        : Colors.white,
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            4),
                                                    boxShadow: const <BoxShadow>[
                                                      BoxShadow(
                                                        color:
                                                            Color(0x24000000),
                                                        blurRadius: 22,
                                                        offset: Offset(0, 8),
                                                      ),
                                                    ],
                                                  ),
                                                  child: SizedBox.fromSize(
                                                    size: pageSize,
                                                    child: Listener(
                                                      behavior: HitTestBehavior
                                                          .opaque,
                                                      onPointerDown: widget
                                                              .readOnly
                                                          ? null
                                                          : (PointerDownEvent
                                                              event) {
                                                              if (PageToolsScope.blocksInk(
                                                                  context,
                                                                  document.id,
                                                                  event
                                                                      .localPosition,
                                                                  pageSize:
                                                                      _controller
                                                                          .canvasSize)) {
                                                                return;
                                                              }
                                                              if (AndroidEditorScope
                                                                  .placeWindow(
                                                                      context,
                                                                      _controller,
                                                                      event
                                                                          .localPosition)) {
                                                                return;
                                                              }
                                                              _imageGesture
                                                                  .pageDown(
                                                                      _controller,
                                                                      event);
                                                            },
                                                      onPointerMove: widget
                                                              .readOnly
                                                          ? null
                                                          : (event) =>
                                                              _imageGesture
                                                                  .pageMove(
                                                                      _controller,
                                                                      event),
                                                      onPointerUp: widget
                                                              .readOnly
                                                          ? null
                                                          : (event) =>
                                                              _imageGesture
                                                                  .pageUp(
                                                                      _controller,
                                                                      event),
                                                      onPointerCancel: widget
                                                              .readOnly
                                                          ? null
                                                          : (event) =>
                                                              _imageGesture
                                                                  .pageCancel(
                                                                      _controller,
                                                                      event),
                                                      child: Stack(
                                                        fit: StackFit.expand,
                                                        children: <Widget>[
                                                          if (pdfBackground ==
                                                              null)
                                                            InkCanvasLayer(
                                                              key:
                                                                  const ValueKey<
                                                                      String>(
                                                                'ink-paper-layer',
                                                              ),
                                                              painter:
                                                                  InkCanvasPainter(
                                                                strokes: const <InkStroke>[],
                                                                laserStrokes: const <InkStroke>[],
                                                                draftPoints: const <InkPoint>[],
                                                                draftColor: Colors
                                                                    .transparent,
                                                                draftWidth: 0,
                                                                paperStyle:
                                                                    _controller
                                                                        .paperStyle,
                                                                paperColor:
                                                                    _controller
                                                                        .paperColor,
                                                                paper:
                                                                    _controller
                                                                        .paper,
                                                                paintInk: false,
                                                              ),
                                                            ),
                                                          if (pdfBackground !=
                                                              null)
                                                            PdfPageBackgroundView(
                                                              storage: widget
                                                                  .storage,
                                                              background:
                                                                  pdfBackground,
                                                            ),
                                                          IgnorePointer(
                                                            child:
                                                                InkCanvasLayer(
                                                              draftRepaint:
                                                                  _controller,
                                                              draftPainter: () =>
                                                                  _controller
                                                                      .livePainterForLayer(
                                                                          -1),
                                                              painter:
                                                                  InkCanvasPainter(
                                                                strokes: _controller
                                                                    .backgroundStrokes,
                                                                laserStrokes: const <InkStroke>[],
                                                                draftPoints: (_controller.drawingLayer ==
                                                                            -1 ||
                                                                        _controller.tool ==
                                                                            EditorTool
                                                                                .highlighter)
                                                                    ? _controller
                                                                        .draftPoints
                                                                    : const <InkPoint>[],
                                                                paperStyle:
                                                                    _controller
                                                                        .paperStyle,
                                                                paperColor:
                                                                    _controller
                                                                        .paperColor,
                                                                paper:
                                                                    _controller
                                                                        .paper,
                                                                paintPaper:
                                                                    false,
                                                                paintInk: _controller
                                                                        .backgroundStrokes
                                                                        .isNotEmpty ||
                                                                    _controller
                                                                            .drawingLayer ==
                                                                        -1 ||
                                                                    _controller
                                                                            .tool ==
                                                                        EditorTool
                                                                            .highlighter,
                                                                draftColor: _controller
                                                                            .tool ==
                                                                        EditorTool
                                                                            .highlighter
                                                                    ? _controller
                                                                        .selectedColor
                                                                        .withAlpha(
                                                                            90)
                                                                    : _controller
                                                                        .selectedColor,
                                                                draftWidth: _controller.tool ==
                                                                        EditorTool
                                                                            .highlighter
                                                                    ? _controller
                                                                            .penWidth *
                                                                        4.5
                                                                    : _controller
                                                                        .penWidth,
                                                                draftStyle: _controller
                                                                            .tool ==
                                                                        EditorTool
                                                                            .highlighter
                                                                    ? InkStrokeStyle
                                                                        .highlighter
                                                                    : _controller
                                                                        .penStyle,
                                                                selectedStrokeIds:
                                                                    _controller
                                                                        .selectedStrokeIds,
                                                              ),
                                                            ),
                                                          ),
                                                          DesktopTextEntrySurface(
                                                            key: const ValueKey<
                                                                    String>(
                                                                'editor-desktop-text-surface'),
                                                            enabled: _isWindows &&
                                                                !widget
                                                                    .readOnly &&
                                                                (!_manualTextPlacement ||
                                                                    _controller
                                                                            .tool !=
                                                                        EditorTool
                                                                            .text),
                                                            onDoubleClick:
                                                                (position) =>
                                                                    _startTextAt(
                                                                        position,
                                                                        pageSize),
                                                          ),
                                                          InkImageLayer(
                                                            directGesture:
                                                                _imageGesture,
                                                            enabled: !widget.readOnly &&
                                                                !_pageTools
                                                                    .isPlacing &&
                                                                widget.pdfSelectionController
                                                                        ?.enabled !=
                                                                    true &&
                                                                AndroidEditorScope.maybeOf(
                                                                            context)
                                                                        ?.window
                                                                        ?.picking !=
                                                                    true,
                                                            storage:
                                                                widget.storage,
                                                            controller:
                                                                _controller,
                                                          ),
                                                          IgnorePointer(
                                                            child:
                                                                InkCanvasLayer(
                                                              draftRepaint:
                                                                  _controller,
                                                              draftPainter: () =>
                                                                  _controller
                                                                      .livePainterForLayer(
                                                                          0),
                                                              painter:
                                                                  InkCanvasPainter(
                                                                strokes: _controller
                                                                    .normalStrokes,
                                                                laserStrokes:
                                                                    _controller
                                                                        .laserStrokes,
                                                                draftPoints: (_controller.drawingLayer ==
                                                                            0 &&
                                                                        _controller.tool !=
                                                                            EditorTool
                                                                                .highlighter)
                                                                    ? _controller
                                                                        .draftPoints
                                                                    : const <InkPoint>[],
                                                                paperStyle:
                                                                    _controller
                                                                        .paperStyle,
                                                                paperColor:
                                                                    _controller
                                                                        .paperColor,
                                                                paper:
                                                                    _controller
                                                                        .paper,
                                                                paintPaper:
                                                                    false,
                                                                draftColor:
                                                                    _controller
                                                                        .selectedColor,
                                                                draftWidth:
                                                                    _controller
                                                                        .penWidth,
                                                                draftStyle:
                                                                    _controller
                                                                        .penStyle,
                                                                selectedStrokeIds:
                                                                    _controller
                                                                        .selectedStrokeIds,
                                                                lassoPoints:
                                                                    _controller
                                                                        .lassoPoints,
                                                                selectionBounds:
                                                                    _controller
                                                                        .selectionBounds,
                                                              ),
                                                            ),
                                                          ),
                                                          VirtualRulerWidget(
                                                              controller:
                                                                  _controller),
                                                          if (_isWindows &&
                                                              !widget
                                                                  .readOnly &&
                                                              _manualTextPlacement &&
                                                              !_navigationUnlocked &&
                                                              _controller
                                                                      .tool ==
                                                                  EditorTool
                                                                      .text)
                                                            Positioned.fill(
                                                              child:
                                                                  GestureDetector(
                                                                key:
                                                                    const ValueKey<
                                                                        String>(
                                                                  'editor-text-placement-surface',
                                                                ),
                                                                behavior:
                                                                    HitTestBehavior
                                                                        .opaque,
                                                                onTapUp: (TapUpDetails
                                                                        details) =>
                                                                    _createTextBlock(
                                                                  details
                                                                      .localPosition,
                                                                  pageSize,
                                                                ),
                                                              ),
                                                            ),
                                                          ..._buildTextBlocks(),
                                                          IgnorePointer(
                                                            child:
                                                                InkCanvasLayer(
                                                              draftRepaint:
                                                                  _controller,
                                                              draftPainter: () =>
                                                                  _controller
                                                                      .livePainterForLayer(
                                                                          1),
                                                              painter:
                                                                  InkCanvasPainter(
                                                                strokes: _controller
                                                                    .foregroundStrokes,
                                                                laserStrokes: const <InkStroke>[],
                                                                draftPoints: (_controller.drawingLayer ==
                                                                            1 &&
                                                                        _controller.tool !=
                                                                            EditorTool
                                                                                .highlighter)
                                                                    ? _controller
                                                                        .draftPoints
                                                                    : const <InkPoint>[],
                                                                paperStyle:
                                                                    _controller
                                                                        .paperStyle,
                                                                paperColor:
                                                                    _controller
                                                                        .paperColor,
                                                                paper:
                                                                    _controller
                                                                        .paper,
                                                                paintPaper:
                                                                    false,
                                                                draftColor:
                                                                    _controller
                                                                        .selectedColor,
                                                                draftWidth:
                                                                    _controller
                                                                        .penWidth,
                                                                draftStyle:
                                                                    _controller
                                                                        .penStyle,
                                                              ),
                                                            ),
                                                          ),
                                                          WritingRegionOverlay(
                                                              controller:
                                                                  _controller),
                                                          if (!widget.readOnly)
                                                            PageToolsOverlay(
                                                                ink:
                                                                    _controller,
                                                                pageId:
                                                                    document.id,
                                                                pageSize:
                                                                    pageSize),
                                                          if (widget.readOnly &&
                                                              pdfBackground !=
                                                                  null &&
                                                              widget.pdfSelectionController !=
                                                                  null)
                                                            PdfRegionSelector(
                                                                controller: widget
                                                                    .pdfSelectionController!,
                                                                pageSize:
                                                                    pageSize),
                                                        ],
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    )));
                          },
                        )
                      : _loaded && widget.embedded
                          ? Center(
                              child: TextButton(
                              onPressed: _load,
                              child: const Text(
                                  'Não foi possível abrir a página. Tentar novamente'),
                            ))
                          : const Center(child: CircularProgressIndicator()),
                ),
                if (!widget.readOnly)
                  EditorToolbarDock(
                    child: SafeArea(
                      top: false,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          if (_activeTextBlock
                              case final InkTextBlock block) ...<Widget>[
                            SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: TextFormattingToolbar(
                                block: block,
                                onFontFamilyChanged: (String value) =>
                                    _applyActiveTextFormatting(
                                  block.copyWith(fontFamily: value),
                                ),
                                onFontSizeChanged: (double value) =>
                                    _applyActiveTextFormatting(
                                  block.copyWith(fontSize: value),
                                ),
                                onBoldChanged: (bool value) =>
                                    _applyActiveTextFormatting(
                                  block.copyWith(bold: value),
                                ),
                                onItalicChanged: (bool value) =>
                                    _applyActiveTextFormatting(
                                  block.copyWith(italic: value),
                                ),
                                onAlignmentChanged: (InkTextAlignment value) =>
                                    _applyActiveTextFormatting(
                                  block.copyWith(alignment: value),
                                ),
                                onTextColorChanged: (int value) =>
                                    _applyActiveTextFormatting(
                                  block.copyWith(colorValue: value),
                                ),
                                onBackgroundColorChanged: (int? value) =>
                                    _applyActiveTextFormatting(
                                  block.copyWith(backgroundColorValue: value),
                                ),
                                onBorderChanged: (bool value) =>
                                    _applyActiveTextFormatting(
                                  block.copyWith(hasBorder: value),
                                ),
                                onWidthChanged: _resizeActiveTextBlock,
                                onListStyle: _applyListStyle,
                              ),
                            ),
                            const SizedBox(height: 6),
                          ],
                          EditorToolbarSlot(
                              child: EditorToolbar(
                            controller: _controller,
                            onClear: _confirmClear,
                            onFinishText: _activeTextBlockId == null
                                ? null
                                : _finishActiveTextBlock,
                            onDeleteText: _activeTextBlockId == null
                                ? null
                                : _deleteActiveTextBlock,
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

class _SaveIndicator extends StatelessWidget {
  const _SaveIndicator({required this.state});

  final NotebookSaveState state;

  @override
  Widget build(BuildContext context) {
    final (IconData, String, Color) display = switch (state) {
      NotebookSaveState.loading => (
          Icons.hourglass_empty,
          'Carregando',
          Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      NotebookSaveState.saving => (
          Icons.sync,
          'Salvando',
          Theme.of(context).colorScheme.primary,
        ),
      NotebookSaveState.saved => (
          Icons.save_outlined,
          'Salvo localmente',
          const Color(0xFF188038),
        ),
      NotebookSaveState.error => (
          Icons.error_outline,
          'Erro ao salvar',
          Theme.of(context).colorScheme.error,
        ),
    };

    return Semantics(
      label: display.$2,
      child: Row(
        children: <Widget>[
          Icon(display.$1, size: 18, color: display.$3),
          const SizedBox(width: 6),
          Text(display.$2, style: TextStyle(color: display.$3, fontSize: 12)),
        ],
      ),
    );
  }
}
