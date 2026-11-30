import '../interface/library_collection.dart';
import '../interface/library_cover.dart';
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:parse_server_sdk_flutter/parse_server_sdk_flutter.dart';

import '../auth/back4app_auth_service.dart';
import '../drive/google_drive_asset_service.dart';
import '../drive/google_drive_auth_service.dart';
import '../editor/continuous_notebook_editor_screen.dart';
import '../editor/ink_canvas.dart';
import '../editor/notebook_ink_editor_screen.dart';
import '../editor/study_mode_screen.dart';
import '../model/ink_document.dart';
import '../model/notebook_library.dart';
import '../pdf/notebook_pdf_export_service.dart';
import '../pdf/pdf_import_service.dart';
import '../pdf/pdf_page_background_view.dart';
import '../search/notebook_search_service.dart';
import '../storage/notebook_storage.dart';
import '../storage/offline_storage_screen.dart';
import '../sync/back4app_sync_service.dart';
import '../sync/sync_diagnostics.dart';
import 'page_bookmarks.dart';
import '../workspace/notebook_tabs.dart';
import '../workspace/study_access.dart';
import '../model/workspace_record.dart';
import '../workspace/page_tags.dart';
import '../sharing/shared_inbox.dart';

const Duration _automaticSyncInterval = Duration(seconds: 10);

class NotebookLibraryScreen extends StatefulWidget {
  const NotebookLibraryScreen({
    required this.storage,
    required this.user,
    required this.userEmail,
    required this.onSignOut,
    super.key,
  });

  final NotebookStorage storage;
  final ParseUser user;
  final String userEmail;
  final Future<void> Function() onSignOut;

  @override
  State<NotebookLibraryScreen> createState() => _NotebookLibraryScreenState();
}

class _NotebookLibraryScreenState extends State<NotebookLibraryScreen>
    with WidgetsBindingObserver {
  static const List<int> _notebookColors = <int>[
    0xFF6750A4,
    0xFF2563EB,
    0xFF0F766E,
    0xFFC2410C,
    0xFFBE123C,
    0xFF4D7C0F,
  ];

  InkLibrary? _library;
  Object? _error;
  bool _loading = true;
  bool _syncing = false;
  bool _syncedOnce = false;
  bool _syncError = false;
  bool _syncNeedsAttention = false;
  bool _notebookOpen = false;
  bool _managingStorage = false;
  bool _inboxOpen = false;
  int _receivedFiles = 0;

  Future<void> _checkInbox() async {
    try {
      final items = await SharedInboxService.pending();
      if (!mounted) return;
      final increased = items.length > _receivedFiles;
      setState(() => _receivedFiles = items.length);
      if (increased && !_inboxOpen) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content:
                Text('${items.length} arquivo(s) recebido(s) para importar.'),
            action:
                SnackBarAction(label: 'Abrir', onPressed: _openSharedInbox)));
      }
    } catch (_) {/* Inbox remains accessible from its explicit button. */}
  }

  Future<void> _openSharedInbox() async {
    if (!mounted || _inboxOpen || _syncing || _managingStorage) return;
    setState(() {
      _inboxOpen = true;
      _managingStorage = true;
    });
    try {
      await Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => SharedInboxScreen(
              storage: widget.storage, onSaved: _scheduleLocalSync)));
      await _reload(showLoading: false);
      await _checkInbox();
    } finally {
      if (mounted) {
        setState(() {
          _inboxOpen = false;
          _managingStorage = false;
        });
        _scheduleLocalSync();
      }
    }
  }

  String? _exportingNotebookId;
  final _externalTabs = NotebookTabsController();
  bool _handlingStudyAccess = false;
  bool _studyAccessDeferred = false;
  Future<void> _validateStudyTargets() async {
    try {
      await StudyAccess.validate(widget.storage);
    } catch (_) {/* Retry on resume. */}
  }

  void _studyAccessChanged() {
    unawaited(_handleStudyAccess());
  }

  Future<bool> _handleStudyAccess() async {
    if (!StudyAccess.supported ||
        _handlingStudyAccess ||
        _loading ||
        !mounted) {
      return false;
    }
    if (_syncing) {
      _studyAccessDeferred = true;
      return false;
    }
    _handlingStudyAccess = true;
    try {
      final pending = await StudyAccess.pending();
      if (pending == null || !mounted) return false;
      final id = pending['id'] as String;
      if (pending['owner'] != (widget.user.objectId ?? widget.userEmail)) {
        await StudyAccess.acknowledge(id);
        if (!mounted) return false;
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text(
                'Este atalho pertence a outra conta. Configure-o novamente nesta conta.')));
        return false;
      }
      if (_notebookOpen && !await _externalTabs.prepare()) return false;
      if (!mounted) return false;
      if (!_notebookOpen && ModalRoute.of(context)?.isCurrent != true) {
        return false;
      }
      final library = await widget.storage.loadLibrary();
      final notebook = library.notebooks
          .where((n) => n.id == pending['notebookId'])
          .firstOrNull;
      String? pageId = pending['pageId'] as String?;
      if (notebook == null ||
          (pageId != null && !notebook.pages.any((p) => p.id == pageId))) {
        await StudyAccess.acknowledge(id);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text(
                  'Destino indisponível. Sincronize ou configure o widget em Estudo e organização.')));
        }
        return false;
      }
      if (pending['create'] == true) {
        // Replaying the same launch after a crash must not create a second page.
        final page = await widget.storage.createPageFromTemplate(
            notebook.id,
            WorkspaceRecord(
                id: 'quick-template',
                kind: 'template',
                title: 'Anotação rápida',
                updatedAt: DateTime.now().toUtc(),
                data: {
                  'document': InkDocument(
                          id: 'quick',
                          title: 'Anotação rápida',
                          strokes: const [],
                          updatedAt: DateTime.now().toUtc())
                      .toJson()
                }),
            importedPageId: 'quick-$id');
        pageId = page.id;
        _scheduleLocalSync();
      }
      if (!mounted) return false;
      final target =
          NotebookTarget(notebook.id, notebook.title, pageId: pageId);
      if (_notebookOpen) {
        if (!await _externalTabs.open(target)) return false;
      } else {
        unawaited(_openNotebook(notebook.id, initialPageId: pageId));
      }
      await StudyAccess.acknowledge(id);
      return true;
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text(
                'Não foi possível abrir o atalho agora. Tente novamente após salvar a página.')));
      }
      return false;
    } finally {
      _handlingStudyAccess = false;
    }
  }

  Timer? _autoSyncTimer;
  Timer? _changeSyncDebounce;
  late final Back4AppSyncService _syncService;
  late final GoogleDriveAuthService _driveAuthService;
  late final GoogleDriveAssetService _driveAssetService;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (Platform.isAndroid) {
      SharedInboxService.listen();
      StudyAccess.listen();
      StudyAccess.changes.addListener(_studyAccessChanged);
      widget.storage.libraryStructureChanges.addListener(_validateStudyTargets);
      SharedInboxService.changes.addListener(_checkInbox);
    }
    _syncService = Back4AppSyncService(
      storage: widget.storage,
      user: widget.user,
    );
    _driveAuthService = GoogleDriveAuthService.instance;
    _driveAssetService = GoogleDriveAssetService(
      storage: widget.storage,
      authService: _driveAuthService,
    );
    _driveAuthService.addListener(_handleDriveStateChanged);
    _autoSyncTimer = Timer.periodic(
      _automaticSyncInterval,
      (_) => _runPeriodicSync(),
    );
    unawaited(_initializeDrive());
    _initialize();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    SharedInboxService.changes.removeListener(_checkInbox);
    StudyAccess.changes.removeListener(_studyAccessChanged);
    widget.storage.libraryStructureChanges
        .removeListener(_validateStudyTargets);
    _autoSyncTimer?.cancel();
    _changeSyncDebounce?.cancel();
    _driveAuthService.removeListener(_handleDriveStateChanged);
    _driveAssetService.dispose();
    super.dispose();
  }

  void _handleDriveStateChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _initializeDrive() async {
    await _driveAuthService.initialize();
    await _syncPdfAssetsSilently();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && Platform.isAndroid) {
      unawaited(_checkInbox());
      _studyAccessChanged();
      unawaited(_validateStudyTargets());
    }
    if (state == AppLifecycleState.resumed &&
        !_notebookOpen &&
        !_managingStorage) {
      _sync(silent: true);
    }
  }

  void _runPeriodicSync() {
    if (!mounted ||
        _loading ||
        _syncing ||
        _notebookOpen ||
        _managingStorage ||
        _exportingNotebookId != null) {
      return;
    }
    _sync(silent: true, showConflictDialog: false);
  }

  void _scheduleLocalSync() {
    _changeSyncDebounce?.cancel();
    _changeSyncDebounce = Timer(
      const Duration(seconds: 1),
      () {
        if (!_notebookOpen && !_managingStorage) {
          _sync(silent: true, showConflictDialog: false);
        }
      },
    );
  }

  Future<void> _initialize() async {
    await _reload();
    if (Platform.isAndroid) {
      try {
        await StudyAccess.setOwner(widget.user.objectId ?? widget.userEmail);
        await StudyAccess.validate(widget.storage);
        if (await _handleStudyAccess()) return;
      } catch (_) {
        /* A shortcut failure must not block the notebook library. */
      }
      await _checkInbox();
      if (mounted && _receivedFiles > 0) {
        unawaited(_openSharedInbox());
        return;
      }
    }
    final targets = await restoredNotebookTargets(widget.storage, _sessionKey);
    Map<String, Object?> saved = {};
    try {
      saved = await widget.storage.loadDeviceState(_sessionKey);
    } catch (_) {/* Open normally. */}
    if (mounted && targets.isNotEmpty && !_notebookOpen) {
      final selected = targets.indexWhere((t) => t.key == saved['selectedKey']);
      unawaited(_openNotebook(targets.first.notebookId,
          restoredTargets: targets,
          initialSelected: selected < 0 ? 0 : selected));
      return;
    }
    if (mounted) await _sync(silent: true);
  }

  String get _sessionKey =>
      'workspace:${widget.user.objectId ?? widget.userEmail}';

  Future<void> _reload({bool showLoading = true}) async {
    if (mounted && showLoading) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final InkLibrary library = await widget.storage.loadLibrary();
      if (!mounted) return;
      setState(() {
        _library = library;
        _error = null;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  Future<void> _createNotebook() async {
    final String? title = await _promptTitle(
      context,
      dialogTitle: 'Novo caderno',
      hintText: 'Nome do caderno',
    );
    if (title == null || !mounted) return;
    final int index = _library?.notebooks.length ?? 0;
    final InkNotebook notebook = await widget.storage.createNotebook(
      title: title,
      colorValue: _notebookColors[index % _notebookColors.length],
    );
    _scheduleLocalSync();
    await _openNotebook(notebook.id);
  }

  Future<void> _openNotebook(
    String notebookId, {
    String? initialFolderId,
    String? initialPageId,
    List<NotebookTarget> restoredTargets = const [],
    int initialSelected = 0,
  }) async {
    _notebookOpen = true;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (BuildContext context) => NotebookTabsScreen(
            controller: _externalTabs,
            storage: widget.storage,
            sessionKey: _sessionKey,
            restoredTargets: restoredTargets,
            initialSelected: initialSelected,
            initialTarget: NotebookTarget(
                notebookId,
                _library?.notebooks
                        .where((n) => n.id == notebookId)
                        .firstOrNull
                        ?.title ??
                    'Caderno',
                pageId: initialPageId,
                folderId: initialFolderId),
            onAutoSync: _autoSyncFromChild,
            builder: (target, sync) => NotebookScreen(
                storage: widget.storage,
                notebookId: target.notebookId,
                initialFolderId: target.folderId,
                initialPageId: target.pageId,
                onLocalChanged: _scheduleLocalSync,
                onAutoSync: sync),
          ),
        ),
      );
    } finally {
      _notebookOpen = false;
    }
    await _reload();
    await _sync(silent: true);
  }

  Future<void> _openFavorites() async {
    _notebookOpen = true;
    FavoritePageLocation? location;
    try {
      location = await Navigator.of(context).push<FavoritePageLocation>(
        MaterialPageRoute<FavoritePageLocation>(
            builder: (_) => PageFavoritesScreen(
                  storage: widget.storage,
                  onLocalChanged: _scheduleLocalSync,
                  onAutoSync: _autoSyncFromChild,
                )),
      );
    } finally {
      _notebookOpen = false;
    }
    if (!mounted) return;
    if (location != null) {
      await _openNotebook(location.notebookId, initialPageId: location.pageId);
    } else {
      await _reload(showLoading: false);
    }
  }

  Future<void> _search() async {
    final InkLibrary? library = _library;
    if (library == null) return;
    final Future<NotebookSearchIndex> index =
        NotebookSearchIndex.build(widget.storage, library);
    final NotebookSearchResult? result =
        await showSearch<NotebookSearchResult?>(
      context: context,
      delegate: _NotebookSearchDelegate(index),
    );
    if (result == null || !mounted) return;
    await _openNotebook(
      result.notebookId,
      initialFolderId: result.folderId,
      initialPageId: result.pageId,
    );
  }

  Future<void> _openTags() async {
    final target = await Navigator.of(context).push<NotebookTarget>(
        MaterialPageRoute(
            builder: (_) => TagBrowserScreen(storage: widget.storage)));
    if (mounted && target != null) {
      await _openNotebook(target.notebookId, initialPageId: target.pageId);
    }
  }

  Future<void> _renameNotebook(InkNotebook notebook) async {
    final String? title = await _promptTitle(
      context,
      dialogTitle: 'Renomear caderno',
      hintText: 'Nome do caderno',
      initialValue: notebook.title,
    );
    if (title == null) return;
    await widget.storage.renameNotebook(notebook.id, title);
    await _reload();
    await _sync(silent: true);
  }

  Future<void> _deleteNotebook(InkNotebook notebook) async {
    final bool confirmed = await _confirmDelete(
      context,
      title: 'Excluir “${notebook.title}”?',
      message:
          'O caderno e suas ${notebook.pages.length} página(s) serão excluídos.',
    );
    if (!confirmed) return;
    await widget.storage.deleteNotebook(notebook.id);
    await _reload();
    await _sync(silent: true);
  }

  Future<void> _exportNotebook(InkNotebook notebook) async {
    if (_exportingNotebookId != null) return;
    final Set<String>? selectedPageIds =
        await _selectPagesForExport(context, notebook);
    if (selectedPageIds == null || selectedPageIds.isEmpty || !mounted) return;
    setState(() => _exportingNotebookId = notebook.id);
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(
      SnackBar(
        duration: const Duration(days: 1),
        content: Row(
          children: <Widget>[
            const SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'Preparando ${selectedPageIds.length} página(s) de '
                '“${notebook.title}”…',
              ),
            ),
          ],
        ),
      ),
    );
    try {
      final String? destination =
          await NotebookPdfExportService(widget.storage).exportNotebookById(
        notebook.id,
        pageIds: selectedPageIds,
      );
      if (!mounted) return;
      messenger.hideCurrentSnackBar();
      if (destination != null) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              '${selectedPageIds.length} página(s) de “${notebook.title}” '
              'foram exportadas.',
            ),
          ),
        );
      }
    } on PdfExportFailure catch (error) {
      if (!mounted) return;
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(error.message)));
    } catch (_) {
      if (!mounted) return;
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('Não foi possível exportar o caderno.')),
        );
    } finally {
      if (mounted) setState(() => _exportingNotebookId = null);
    }
  }

  Future<void> _refreshAndSync() async {
    await _reload();
    await _sync();
  }

  Future<SyncOutcome?> _autoSyncFromChild() {
    // An editor may remain mounted beneath the inbox. Do not merge its
    // library snapshot while new shared pages are being inserted.
    if (_inboxOpen || _handlingStudyAccess) return Future<SyncOutcome?>.value();
    return _sync(silent: true, showConflictDialog: false);
  }

  Future<SyncOutcome?> _sync({
    bool silent = false,
    bool showConflictDialog = true,
    SyncResolution? resolution,
  }) async {
    if (_syncing || _handlingStudyAccess) return null;
    if (mounted) {
      setState(() {
        _syncing = true;
        _syncError = false;
      });
    }
    try {
      await _syncPdfAssetsSilently();
      SyncResult result =
          await _syncService.synchronize(resolution: resolution);
      if (result.outcome == SyncOutcome.conflict && mounted) {
        if (!showConflictDialog) {
          setState(() => _syncNeedsAttention = true);
          return SyncOutcome.conflict;
        }
        final SyncResolution? choice = await _chooseSyncVersion(result);
        if (choice == null) return SyncOutcome.conflict;
        result = await _syncService.synchronize(resolution: choice);
      }
      if (result.outcome == SyncOutcome.downloaded ||
          result.outcome == SyncOutcome.merged) {
        await _reload(showLoading: false);
      }
      await _syncPdfAssetsSilently();
      if (!mounted) return null;
      try {
        await StudyAccess.validate(widget.storage);
      } catch (_) {/* Retry on resume. */}
      if (!mounted) return null;
      setState(() {
        _syncedOnce = true;
        _syncError = false;
        _syncNeedsAttention = false;
      });
      if (!silent) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_syncMessage(result.outcome))),
        );
      }
      return result.outcome;
    } on SyncFailure catch (error) {
      debugPrint('InkSync sync failure: ${error.message}');
      if (!mounted) return null;
      setState(() => _syncError = true);
      if (!silent) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error.message)),
        );
      }
      return null;
    } catch (error, stackTrace) {
      debugPrint('InkSync unexpected sync error: $error');
      debugPrintStack(stackTrace: stackTrace);
      if (!mounted) return null;
      setState(() => _syncError = true);
      if (!silent) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Não foi possível sincronizar agora.'),
          ),
        );
      }
      return null;
    } finally {
      if (mounted) setState(() => _syncing = false);
      if (mounted && _studyAccessDeferred) {
        _studyAccessDeferred = false;
        _studyAccessChanged();
      }
    }
  }

  Future<void> _syncPdfAssetsSilently() async {
    if (!_driveAuthService.isConnected) return;
    try {
      await _driveAssetService.synchronize();
    } catch (error) {
      debugPrint(
        'InkSync Drive asset sync failed (${error.runtimeType}).',
      );
    }
  }

  Future<void> _openOfflineStorage() async {
    if (_syncing || _exportingNotebookId != null || _managingStorage) return;
    setState(() => _managingStorage = true);
    _changeSyncDebounce?.cancel();
    try {
      await Navigator.of(context).push<void>(MaterialPageRoute(
          builder: (_) => OfflineStorageScreen(
              storage: widget.storage,
              drive: _driveAssetService,
              userId: widget.user.objectId!,
              syncMetadata: () async {
                final result =
                    await _sync(silent: true, showConflictDialog: false);
                return result != null && result != SyncOutcome.conflict;
              })));
    } finally {
      if (mounted) setState(() => _managingStorage = false);
    }
  }

  Future<void> _openSyncDiagnostics() async {
    if (_syncing || _managingStorage) return;
    setState(() => _managingStorage = true);
    try {
      await Navigator.of(context).push<void>(MaterialPageRoute(
          builder: (_) => SyncDiagnosticsScreen(
              storage: widget.storage,
              drive: _driveAssetService,
              userId: widget.user.objectId!,
              onSync: () async {
                final result =
                    await _sync(silent: true, showConflictDialog: false);
                if (result == null || result == SyncOutcome.conflict) {
                  throw const SyncFailure('Sincronização não concluída.');
                }
              })));
    } finally {
      if (mounted) setState(() => _managingStorage = false);
    }
  }

  Future<void> _toggleGoogleDrive() async {
    if (_driveAuthService.state == GoogleDriveConnectionState.connecting ||
        !_driveAuthService.isAvailable) {
      return;
    }
    if (_driveAuthService.isConnected) {
      final bool confirmed = await showDialog<bool>(
            context: context,
            builder: (BuildContext context) => AlertDialog(
              title: const Text('Desconectar o Google Drive?'),
              content: const Text(
                'Os PDFs já baixados continuarão neste aparelho, mas novos '
                'arquivos não serão sincronizados até você conectar novamente.',
              ),
              actions: <Widget>[
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('Cancelar'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('Desconectar'),
                ),
              ],
            ),
          ) ??
          false;
      if (!confirmed) return;
      await _driveAuthService.disconnect();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Google Drive desconectado.')),
      );
      return;
    }

    try {
      await _driveAuthService.connect();
      await _syncPdfAssetsSilently();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Google Drive conectado. PDFs serão sincronizados.'),
        ),
      );
    } on GoogleDriveAuthFailure catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.message)),
      );
    }
  }

  String get _driveStatusText => switch (_driveAuthService.state) {
        GoogleDriveConnectionState.unavailable =>
          'Drive indisponível nesta versão',
        GoogleDriveConnectionState.disconnected => 'Drive desconectado',
        GoogleDriveConnectionState.connecting => 'Conectando ao Drive…',
        GoogleDriveConnectionState.connected => 'Drive conectado',
        GoogleDriveConnectionState.error => 'Erro na conexão com o Drive',
      };

  IconData get _driveStatusIcon => switch (_driveAuthService.state) {
        GoogleDriveConnectionState.unavailable => Icons.cloud_off_outlined,
        GoogleDriveConnectionState.disconnected => Icons.cloud_outlined,
        GoogleDriveConnectionState.connecting => Icons.cloud_sync_outlined,
        GoogleDriveConnectionState.connected => Icons.cloud_done_outlined,
        GoogleDriveConnectionState.error => Icons.cloud_off_outlined,
      };

  Future<SyncResolution?> _chooseSyncVersion(SyncResult result) {
    return showDialog<SyncResolution>(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('Escolha qual versão manter'),
        content: Text(
          'Este aparelho e a nuvem têm versões diferentes.\n\n'
          'Aparelho: ${_syncDate(result.localUpdatedAt)}\n'
          'Nuvem: ${_syncDate(result.cloudUpdatedAt)}\n\n'
          'Antes de baixar, o InkSync fará um backup da versão deste aparelho.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Agora não'),
          ),
          OutlinedButton(
            onPressed: () => Navigator.pop(context, SyncResolution.useCloud),
            child: const Text('Baixar da nuvem'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, SyncResolution.useLocal),
            child: const Text('Usar este aparelho'),
          ),
        ],
      ),
    );
  }

  String _syncMessage(SyncOutcome outcome) => switch (outcome) {
        SyncOutcome.uploaded => 'Cadernos enviados para a nuvem.',
        SyncOutcome.downloaded => 'Cadernos baixados da nuvem.',
        SyncOutcome.merged => 'Alterações dos aparelhos foram combinadas.',
        SyncOutcome.upToDate => 'Seus cadernos já estão sincronizados.',
        SyncOutcome.conflict => 'Sincronização adiada.',
      };

  String _syncDate(DateTime? value) {
    if (value == null) return 'desconhecida';
    final DateTime local = value.toLocal();
    String two(int number) => number.toString().padLeft(2, '0');
    return '${two(local.day)}/${two(local.month)}/${local.year} '
        '${two(local.hour)}:${two(local.minute)}';
  }

  Future<void> _signOut() async {
    final bool confirmed = await showDialog<bool>(
          context: context,
          builder: (BuildContext context) => AlertDialog(
            title: const Text('Sair da conta?'),
            content: const Text(
              'Seus cadernos permanecerão salvos neste aparelho.',
            ),
            actions: <Widget>[
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Sair'),
              ),
            ],
          ),
        ) ??
        false;
    if (!confirmed) return;
    try {
      await _driveAuthService.disconnect();
      await widget.onSignOut();
    } on AuthFailure catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.message)),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Text('InkSync'),
            Text(
              _syncNeedsAttention
                  ? 'Sincronização requer sua atenção'
                  : 'Sincronização automática',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.normal,
              ),
            ),
          ],
        ),
        actions: <Widget>[
          if (Platform.isAndroid)
            IconButton(
                tooltip: 'Arquivos recebidos',
                onPressed:
                    _syncing || _managingStorage ? null : _openSharedInbox,
                icon: Badge(
                    isLabelVisible: _receivedFiles > 0,
                    label: Text('$_receivedFiles'),
                    child: const Icon(Icons.inbox_outlined))),
          IconButton(
            tooltip: 'Favoritos',
            onPressed: _openFavorites,
            icon: const Icon(Icons.star_rounded),
          ),
          IconButton(
            tooltip: 'Pesquisar cadernos e páginas',
            onPressed: _search,
            icon: const Icon(Icons.search),
          ),
          IconButton(
            tooltip: _syncError
                ? 'Erro de sincronização — tentar novamente'
                : _syncNeedsAttention
                    ? 'Resolver conflito de sincronização'
                    : 'Sincronizar agora',
            onPressed: _sync,
            icon: Icon(
              _syncError
                  ? Icons.cloud_off_outlined
                  : _syncNeedsAttention
                      ? Icons.cloud_sync_outlined
                      : _syncedOnce
                          ? Icons.cloud_done_outlined
                          : Icons.cloud_upload_outlined,
            ),
          ),
          IconButton(
            tooltip: 'Atualizar e sincronizar',
            onPressed: _refreshAndSync,
            icon: const Icon(Icons.refresh),
          ),
          PopupMenuButton<String>(
            tooltip: 'Conta',
            icon: const Icon(Icons.account_circle_outlined),
            onSelected: (String value) {
              if (value == 'drive') {
                unawaited(_toggleGoogleDrive());
              } else if (value == 'offline') {
                unawaited(_openOfflineStorage());
              } else if (value == 'tags') {
                unawaited(_openTags());
              } else if (value == 'sync-details') {
                unawaited(_openSyncDiagnostics());
              } else if (value == 'logout') {
                unawaited(_signOut());
              }
            },
            itemBuilder: (BuildContext context) => <PopupMenuEntry<String>>[
              PopupMenuItem<String>(
                enabled: false,
                child: Text(
                  widget.userEmail,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const PopupMenuDivider(),
              const PopupMenuItem<String>(
                  value: 'tags',
                  child: ListTile(
                      leading: Icon(Icons.sell_outlined),
                      title: Text('Páginas por etiqueta'))),
              PopupMenuItem<String>(
                value: 'drive',
                enabled: _driveAuthService.state !=
                        GoogleDriveConnectionState.connecting &&
                    _driveAuthService.isAvailable,
                child: ListTile(
                  leading: Icon(_driveStatusIcon),
                  title: Text(
                    _driveAuthService.isConnected
                        ? 'Desconectar Google Drive'
                        : 'Conectar Google Drive',
                  ),
                  subtitle: Text(_driveStatusText),
                ),
              ),
              const PopupMenuDivider(),
              PopupMenuItem<String>(
                  value: 'offline',
                  enabled: !_syncing && _exportingNotebookId == null,
                  child: const ListTile(
                      leading: Icon(Icons.storage_outlined),
                      title: Text('Espaço e arquivos offline'))),
              PopupMenuItem<String>(
                  value: 'sync-details',
                  enabled: !_syncing,
                  child: const ListTile(
                      leading: Icon(Icons.cloud_sync_outlined),
                      title: Text('Detalhes da sincronização'))),
              const PopupMenuItem<String>(
                value: 'logout',
                child: ListTile(
                  leading: Icon(Icons.logout),
                  title: Text('Sair da conta'),
                ),
              ),
            ],
          ),
          const SizedBox(width: 8),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _createNotebook,
        icon: const Icon(Icons.create_new_folder_outlined),
        label: const Text('Novo caderno'),
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return _ErrorView(
          message: 'Não foi possível abrir seus cadernos.', onRetry: _reload);
    }
    final List<InkNotebook> notebooks = _library?.notebooks ?? <InkNotebook>[];
    if (notebooks.isEmpty) {
      return const _EmptyView(
        icon: Icons.menu_book_outlined,
        title: 'Nenhum caderno',
        message: 'Crie seu primeiro caderno para começar a escrever.',
      );
    }
    return RefreshIndicator(
      onRefresh: _refreshAndSync,
      child: LibraryCollection(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 104),
        physics: const AlwaysScrollableScrollPhysics(),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 300,
          mainAxisExtent: 210,
          crossAxisSpacing: 18,
          mainAxisSpacing: 18,
        ),
        itemCount: notebooks.length,
        itemBuilder: (BuildContext context, int index) {
          final InkNotebook notebook = notebooks[index];
          return _NotebookCard(
            storage: widget.storage,
            onAppearanceChanged: _refreshAndSync,
            notebook: notebook,
            onTap: () => _openNotebook(notebook.id),
            onExport: () => _exportNotebook(notebook),
            onRename: () => _renameNotebook(notebook),
            onDelete: () => _deleteNotebook(notebook),
            exportEnabled: _exportingNotebookId == null,
            isExporting: _exportingNotebookId == notebook.id,
          );
        },
      ),
    );
  }
}

class _NotebookSearchDelegate extends SearchDelegate<NotebookSearchResult?> {
  _NotebookSearchDelegate(this._index)
      : super(searchFieldLabel: 'Pesquisar no InkSync');

  final Future<NotebookSearchIndex> _index;

  @override
  List<Widget> buildActions(BuildContext context) => <Widget>[
        if (query.isNotEmpty)
          IconButton(
            tooltip: 'Limpar pesquisa',
            onPressed: () => query = '',
            icon: const Icon(Icons.clear),
          ),
      ];

  @override
  Widget buildLeading(BuildContext context) => IconButton(
        tooltip: 'Voltar',
        onPressed: () => close(context, null),
        icon: const BackButtonIcon(),
      );

  @override
  Widget buildResults(BuildContext context) => _buildSearchBody();

  @override
  Widget buildSuggestions(BuildContext context) => _buildSearchBody();

  Widget _buildSearchBody() {
    if (query.trim().isEmpty) {
      return const _EmptyView(
        icon: Icons.manage_search_outlined,
        title: 'Pesquise no InkSync',
        message: 'Digite o nome de um caderno, pasta ou página, ou uma parte '
            'do texto digitado.',
      );
    }
    return FutureBuilder<NotebookSearchIndex>(
      future: _index,
      builder:
          (BuildContext context, AsyncSnapshot<NotebookSearchIndex> snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError || snapshot.data == null) {
          return const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text('Não foi possível preparar a pesquisa.'),
            ),
          );
        }
        final List<NotebookSearchResult> results = snapshot.data!.search(query);
        if (results.isEmpty) {
          return _EmptyView(
            icon: Icons.search_off_outlined,
            title: 'Nenhum resultado',
            message: 'Nada foi encontrado para “${query.trim()}”.',
          );
        }
        return ListView.separated(
          padding: const EdgeInsets.symmetric(vertical: 8),
          itemCount: results.length,
          separatorBuilder: (_, __) => const Divider(height: 1),
          itemBuilder: (BuildContext context, int index) {
            final NotebookSearchResult result = results[index];
            final String preview =
                NotebookSearchIndex.previewFor(result, query);
            final String details = result.preview == null
                ? result.subtitle
                : '${result.subtitle}\n$preview';
            return ListTile(
              leading: Icon(_iconFor(result.kind)),
              title: Text(
                result.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                details,
                maxLines: result.preview == null ? 1 : 3,
                overflow: TextOverflow.ellipsis,
              ),
              isThreeLine: result.preview != null,
              onTap: () => close(context, result),
            );
          },
        );
      },
    );
  }

  IconData _iconFor(NotebookSearchResultKind kind) => switch (kind) {
        NotebookSearchResultKind.notebook => Icons.menu_book_outlined,
        NotebookSearchResultKind.folder => Icons.folder_outlined,
        NotebookSearchResultKind.page => Icons.description_outlined,
      };
}

class _PdfGroupedPage {
  const _PdfGroupedPage({
    required this.summary,
    required this.background,
  });

  final InkPageSummary summary;
  final PdfPageBackground background;
}

class _PdfGroup {
  const _PdfGroup({
    required this.assetId,
    required this.sourceName,
    required this.pages,
  });

  final String assetId;
  final String sourceName;
  final List<_PdfGroupedPage> pages;

  DateTime get createdAt => pages
      .map((_PdfGroupedPage page) => page.summary.createdAt)
      .reduce((DateTime a, DateTime b) => a.isBefore(b) ? a : b);
}

class _NotebookPageContent {
  const _NotebookPageContent({
    required this.regularPages,
    required this.folderGroups,
    required this.pdfGroups,
  });

  final List<InkPageSummary> regularPages;
  final List<_PageFolderGroup> folderGroups;
  final List<_PdfGroup> pdfGroups;
}

class _PageFolderGroup {
  const _PageFolderGroup({required this.folder, required this.pages});

  final InkPageFolder folder;
  final List<InkPageSummary> pages;
}

Future<_NotebookPageContent> _loadNotebookPageContent(
  NotebookStorage storage,
  InkNotebook notebook,
) async {
  final List<InkPageSummary> regularPages = <InkPageSummary>[];
  final Map<String, List<InkPageSummary>> folderPages =
      <String, List<InkPageSummary>>{
    for (final InkPageFolder folder in notebook.folders)
      folder.id: <InkPageSummary>[],
  };
  final Map<String, List<_PdfGroupedPage>> grouped =
      <String, List<_PdfGroupedPage>>{};
  for (final InkPageSummary page in notebook.pages) {
    try {
      final PdfPageBackground? background =
          (await storage.loadPage(page.id)).pdfBackground;
      if (background == null) {
        final List<InkPageSummary>? pages = folderPages[page.folderId];
        if (pages == null) {
          regularPages.add(page);
        } else {
          pages.add(page);
        }
      } else {
        grouped
            .putIfAbsent(background.assetId, () => <_PdfGroupedPage>[])
            .add(_PdfGroupedPage(summary: page, background: background));
      }
    } catch (_) {
      regularPages.add(page);
    }
  }
  final List<_PdfGroup> pdfGroups = grouped.entries
      .map((MapEntry<String, List<_PdfGroupedPage>> entry) {
    entry.value.sort((_PdfGroupedPage a, _PdfGroupedPage b) {
      final int byNumber =
          a.background.pageNumber.compareTo(b.background.pageNumber);
      return byNumber != 0
          ? byNumber
          : a.summary.createdAt.compareTo(b.summary.createdAt);
    });
    return _PdfGroup(
      assetId: entry.key,
      sourceName: entry.value.first.background.sourceName,
      pages: List<_PdfGroupedPage>.unmodifiable(entry.value),
    );
  }).toList()
    ..sort((_PdfGroup a, _PdfGroup b) => a.createdAt.compareTo(b.createdAt));
  return _NotebookPageContent(
    regularPages: regularPages,
    folderGroups: notebook.folders
        .map((InkPageFolder folder) => _PageFolderGroup(
              folder: folder,
              pages: List<InkPageSummary>.unmodifiable(
                folderPages[folder.id] ?? const <InkPageSummary>[],
              ),
            ))
        .toList(),
    pdfGroups: pdfGroups,
  );
}

InkNotebook? _findNotebook(InkLibrary library, String notebookId) {
  for (final InkNotebook notebook in library.notebooks) {
    if (notebook.id == notebookId) return notebook;
  }
  return null;
}

mixin _NotebookTabRefresh<T extends StatefulWidget> on State<T> {
  WorkspaceTabSession? _workspaceSession;
  NotebookStorage get tabStorage;
  int _reloadGeneration = 0;
  bool get canSwitchTab;
  Future<void> refreshTab();

  @override
  void initState() {
    super.initState();
    tabStorage.snapshotImports.addListener(_onImport);
  }

  void _onImport() {
    if (mounted &&
        WorkspaceTabScope.isActive(context) &&
        ModalRoute.of(context)?.isCurrent != false) {
      unawaited(refreshTab());
    }
  }

  Future<void> refreshFromSync(Future<SyncOutcome?> Function() sync) async {
    final before = tabStorage.snapshotImports.value;
    final outcome = await sync();
    if (mounted &&
        before == tabStorage.snapshotImports.value &&
        (outcome == SyncOutcome.downloaded || outcome == SyncOutcome.merged)) {
      await refreshTab();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = WorkspaceTabScope.of(context)?.session;
    if (!identical(next, _workspaceSession)) {
      _workspaceSession?.unregister(this);
      _workspaceSession = next;
      next?.register(this, () async => canSwitchTab, refresh: refreshTab);
    }
  }

  @override
  void dispose() {
    tabStorage.snapshotImports.removeListener(_onImport);
    _workspaceSession?.unregister(this);
    super.dispose();
  }
}

class NotebookScreen extends StatefulWidget {
  const NotebookScreen({
    required this.storage,
    required this.notebookId,
    required this.onLocalChanged,
    required this.onAutoSync,
    this.initialFolderId,
    this.initialPageId,
    super.key,
  });

  final NotebookStorage storage;
  final String notebookId;
  final VoidCallback onLocalChanged;
  final Future<SyncOutcome?> Function() onAutoSync;
  final String? initialFolderId;
  final String? initialPageId;

  @override
  State<NotebookScreen> createState() => _NotebookScreenState();
}

class _NotebookScreenState extends State<NotebookScreen>
    with WidgetsBindingObserver, _NotebookTabRefresh<NotebookScreen> {
  @override
  NotebookStorage get tabStorage => widget.storage;
  @override
  bool get canSwitchTab =>
      !_loading && !_autoSyncing && !_importingPdf && !_exportingPdf;
  @override
  Future<void> refreshTab() => _reload(showLoading: false);
  InkNotebook? _notebook;
  List<InkPageSummary> _regularPages = <InkPageSummary>[];
  List<_PageFolderGroup> _folderGroups = <_PageFolderGroup>[];
  List<_PdfGroup> _pdfGroups = <_PdfGroup>[];
  final Set<String> _selectedPageIds = <String>{};
  Object? _error;
  bool _loading = true;
  bool _pageOpen = false;
  bool _autoSyncing = false;
  bool _importingPdf = false;
  bool _exportingPdf = false;
  bool _initialTargetHandled = false;
  PdfExportProgress? _exportProgress;
  Timer? _autoSyncTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _autoSyncTimer = Timer.periodic(
      _automaticSyncInterval,
      (_) => _runAutoSync(),
    );
    _reload();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _autoSyncTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_pageOpen) {
      _runAutoSync();
    }
  }

  Future<void> _runAutoSync() async {
    if (!mounted || _loading || _pageOpen || _autoSyncing || _exportingPdf) {
      return;
    }
    _autoSyncing = true;
    try {
      await refreshFromSync(widget.onAutoSync);
    } finally {
      _autoSyncing = false;
    }
  }

  Future<void> _reload({bool showLoading = true}) async {
    final generation = ++_reloadGeneration;
    if (mounted && showLoading) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final InkLibrary library = await widget.storage.loadLibrary();
      final InkNotebook? notebook = _findNotebook(library, widget.notebookId);
      if (notebook == null) throw StateError('Caderno não encontrado');
      final _NotebookPageContent content =
          await _loadNotebookPageContent(widget.storage, notebook);
      if (!mounted || generation != _reloadGeneration) return;
      setState(() {
        _notebook = notebook;
        _regularPages = content.regularPages;
        _folderGroups = content.folderGroups;
        _pdfGroups = content.pdfGroups;
        _selectedPageIds.removeWhere(
          (String pageId) =>
              !_regularPages.any((InkPageSummary page) => page.id == pageId),
        );
        _error = null;
        _loading = false;
      });
      if (!_initialTargetHandled) {
        _initialTargetHandled = true;
        await _openInitialTarget();
      }
    } catch (error) {
      if (!mounted || generation != _reloadGeneration) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  Future<void> _openInitialTarget() async {
    if (!mounted) return;
    final String? pageId = widget.initialPageId;
    if (pageId != null) {
      InkPageSummary? page;
      for (final InkPageSummary candidate
          in _notebook?.pages ?? const <InkPageSummary>[]) {
        if (candidate.id == pageId) {
          page = candidate;
          break;
        }
      }
      if (page != null) await _openSearchPage(page);
      return;
    }
    final String? folderId = widget.initialFolderId;
    if (folderId == null) return;
    _PageFolderGroup? group;
    for (final _PageFolderGroup candidate in _folderGroups) {
      if (candidate.folder.id == folderId) {
        group = candidate;
        break;
      }
    }
    if (group != null) await _openFolder(group);
  }

  Future<void> _createPage() async {
    final InkPageSummary page =
        await widget.storage.createPage(widget.notebookId);
    widget.onLocalChanged();
    await _openPage(page);
  }

  Future<void> _createFolder() async {
    final String? title = await _promptTitle(
      context,
      dialogTitle: 'Nova pasta',
      hintText: 'Nome da pasta',
      initialValue: '',
    );
    if (title == null) return;
    await widget.storage.createFolder(widget.notebookId, title);
    widget.onLocalChanged();
    await _reload(showLoading: false);
  }

  Future<void> _openPageOrganizer() async {
    final InkNotebook? notebook = _notebook;
    if (notebook == null || _regularPages.length < 2) return;
    _pageOpen = true;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (BuildContext context) => _PageOrganizerScreen(
            storage: widget.storage,
            notebookId: notebook.id,
            scopeTitle: 'Páginas sem pasta',
            pages: _regularPages,
            onLocalChanged: widget.onLocalChanged,
          ),
        ),
      );
    } finally {
      _pageOpen = false;
    }
    await _reload(showLoading: false);
    await _runAutoSync();
  }

  Future<void> _openFavorites() async {
    _pageOpen = true;
    FavoritePageLocation? location;
    try {
      location = await Navigator.of(context).push<FavoritePageLocation>(
        MaterialPageRoute<FavoritePageLocation>(
            builder: (_) => PageFavoritesScreen(
                  storage: widget.storage,
                  notebookId: widget.notebookId,
                  onLocalChanged: widget.onLocalChanged,
                  onAutoSync: widget.onAutoSync,
                )),
      );
    } finally {
      _pageOpen = false;
    }
    if (!mounted) return;
    await _reload(showLoading: false);
    if (!mounted) return;
    if (location != null) {
      for (final InkPageSummary page
          in _notebook?.pages ?? <InkPageSummary>[]) {
        if (page.id == location.pageId) {
          await _openSearchPage(page);
          break;
        }
      }
    }
    await _runAutoSync();
  }

  Future<void> _openFolder(_PageFolderGroup group) async {
    final InkNotebook? notebook = _notebook;
    if (notebook == null) return;
    _pageOpen = true;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (BuildContext context) => _PageFolderScreen(
            storage: widget.storage,
            notebookId: notebook.id,
            notebookTitle: notebook.title,
            folderId: group.folder.id,
            onLocalChanged: widget.onLocalChanged,
            onAutoSync: widget.onAutoSync,
          ),
        ),
      );
    } finally {
      _pageOpen = false;
    }
    await _reload();
    await _runAutoSync();
  }

  Future<void> _deleteFolder(_PageFolderGroup group) async {
    if (!await _confirmDeleteFolder(context, group.folder.title)) return;
    try {
      await widget.storage.deleteFolder(widget.notebookId, group.folder.id);
      widget.onLocalChanged();
      await _reload(showLoading: false);
      await _runAutoSync();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content:
                Text('Não foi possível excluir a pasta. Tente novamente.')));
      }
    }
  }

  Future<void> _movePageToFolder(InkPageSummary page) async {
    final InkNotebook? notebook = _notebook;
    if (notebook == null || notebook.folders.isEmpty) return;
    final String? destination = await _chooseFolderDestination(
      context,
      notebook,
      currentFolderId: null,
    );
    if (destination == null) return;
    await widget.storage.movePagesToFolder(
      notebook.id,
      <String>{page.id},
      destination == _rootFolderDestination ? null : destination,
    );
    widget.onLocalChanged();
    await _reload(showLoading: false);
  }

  Future<void> _moveSelectedToFolder() async {
    final InkNotebook? notebook = _notebook;
    if (notebook == null ||
        notebook.folders.isEmpty ||
        _selectedPageIds.isEmpty) {
      return;
    }
    final String? destination = await _chooseFolderDestination(
      context,
      notebook,
      currentFolderId: null,
    );
    if (destination == null) return;
    await widget.storage.movePagesToFolder(
      notebook.id,
      Set<String>.of(_selectedPageIds),
      destination == _rootFolderDestination ? null : destination,
    );
    _selectedPageIds.clear();
    widget.onLocalChanged();
    await _reload(showLoading: false);
  }

  Future<void> _importPdf() async {
    if (_importingPdf) return;
    setState(() => _importingPdf = true);
    try {
      final PdfImportResult? result =
          await PdfImportService(widget.storage).pickAndImport(
        widget.notebookId,
        selectPages: (PdfPageSelectionRequest request) =>
            _showPdfPageSelectionDialog(context, widget.storage, request),
      );
      if (result == null || !mounted) return;
      widget.onLocalChanged();
      await _reload(showLoading: false);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${result.pages.length} página(s) foram adicionadas à pasta PDFs.',
          ),
        ),
      );
      await _openPdfDocument(
        result.assetId,
        sourceName: result.sourceName,
      );
    } on PdfImportFailure catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.message)),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Não foi possível importar este PDF.')),
      );
    } finally {
      if (mounted) setState(() => _importingPdf = false);
    }
  }

  Future<void> _exportNotebookPdf() async {
    final InkNotebook? notebook = _notebook;
    if (notebook == null || _exportingPdf) return;
    final Set<String>? selectedPageIds = await _selectPagesForExport(
      context,
      notebook,
      initiallySelected: _selectedPageIds,
    );
    if (selectedPageIds == null || selectedPageIds.isEmpty || !mounted) return;
    setState(() {
      _exportingPdf = true;
      _exportProgress = null;
    });
    try {
      final String? destination =
          await NotebookPdfExportService(widget.storage).exportNotebookById(
        widget.notebookId,
        pageIds: selectedPageIds,
        onProgress: (PdfExportProgress progress) {
          if (mounted) setState(() => _exportProgress = progress);
        },
      );
      if (!mounted || destination == null) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${selectedPageIds.length} página(s) foram exportadas em PDF.',
          ),
        ),
      );
    } on PdfExportFailure catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.message)),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Não foi possível exportar o caderno.')),
      );
    } finally {
      if (mounted) {
        setState(() {
          _exportingPdf = false;
          _exportProgress = null;
        });
      }
    }
  }

  Future<void> _openPdfFolder() async {
    final InkNotebook? notebook = _notebook;
    if (notebook == null) return;
    _pageOpen = true;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (BuildContext context) => _PdfFolderScreen(
            storage: widget.storage,
            notebookId: notebook.id,
            notebookTitle: notebook.title,
            onLocalChanged: widget.onLocalChanged,
            onAutoSync: widget.onAutoSync,
          ),
        ),
      );
    } finally {
      _pageOpen = false;
    }
    await _reload();
    await _runAutoSync();
  }

  Future<void> _openStudyMode() async {
    if (_notebook == null || _pageOpen) return;
    _pageOpen = true;
    try {
      await Navigator.of(context).push<void>(MaterialPageRoute<void>(
        builder: (_) => StudyModeScreen(
          storage: widget.storage,
          notebookId: widget.notebookId,
          onLocalChanged: widget.onLocalChanged,
          onAutoSync: widget.onAutoSync,
        ),
      ));
    } finally {
      _pageOpen = false;
    }
    if (!mounted) return;
    await _reload(showLoading: false);
    await _runAutoSync();
  }

  Future<void> _openPdfDocument(
    String assetId, {
    required String sourceName,
  }) async {
    final InkNotebook? notebook = _notebook;
    if (notebook == null) return;
    _pageOpen = true;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (BuildContext context) => _PdfDocumentScreen(
            storage: widget.storage,
            notebookId: notebook.id,
            notebookTitle: notebook.title,
            assetId: assetId,
            sourceName: sourceName,
            onLocalChanged: widget.onLocalChanged,
            onAutoSync: widget.onAutoSync,
          ),
        ),
      );
    } finally {
      _pageOpen = false;
    }
    await _reload();
    await _runAutoSync();
  }

  Future<void> _openPage(InkPageSummary page) => _openPageInScope(
        page,
        rootPagesOnly: true,
        scopeTitle: 'Páginas sem pasta',
      );

  Future<void> _openSearchPage(InkPageSummary page) async {
    try {
      final InkDocument document = await widget.storage.loadPage(page.id);
      final PdfPageBackground? background = document.pdfBackground;
      if (background != null) {
        await _openPageInScope(
          page,
          pdfAssetId: background.assetId,
          scopeTitle: background.sourceName,
        );
        return;
      }
    } catch (_) {
      // Se o conteúdo ainda estiver chegando pela sincronização, a abertura
      // normal mostrará o estado disponível no aparelho.
    }
    final String? folderId = page.folderId;
    if (folderId != null) {
      String scopeTitle = 'Pasta';
      for (final InkPageFolder folder
          in _notebook?.folders ?? const <InkPageFolder>[]) {
        if (folder.id == folderId) {
          scopeTitle = folder.title;
          break;
        }
      }
      await _openPageInScope(
        page,
        folderId: folderId,
        scopeTitle: scopeTitle,
      );
      return;
    }
    await _openPage(page);
  }

  Future<void> _openPageInScope(
    InkPageSummary page, {
    String? folderId,
    String? pdfAssetId,
    bool rootPagesOnly = false,
    required String scopeTitle,
  }) async {
    final InkNotebook? notebook = _notebook;
    if (notebook == null) return;
    _pageOpen = true;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (BuildContext context) =>
              notebook.viewMode == NotebookViewMode.continuousVertical
                  ? ContinuousNotebookEditorScreen(
                      storage: widget.storage,
                      notebookId: notebook.id,
                      notebookTitle: notebook.title,
                      initialPageId: page.id,
                      onSaved: widget.onLocalChanged,
                      onAutoSync: widget.onAutoSync,
                      folderId: folderId,
                      pdfAssetId: pdfAssetId,
                      rootPagesOnly: rootPagesOnly,
                      scopeTitle: scopeTitle,
                      onSwitchToSinglePage: (String pageId) async {
                        await widget.storage.setNotebookViewMode(
                          notebook.id,
                          NotebookViewMode.singlePage,
                        );
                        widget.onLocalChanged();
                      },
                    )
                  : NotebookInkEditorScreen(
                      storage: widget.storage,
                      notebookId: notebook.id,
                      notebookTitle: notebook.title,
                      pageId: page.id,
                      onSaved: widget.onLocalChanged,
                      onAutoSync: widget.onAutoSync,
                      onSwitchToContinuousPage: (String pageId) async {
                        await widget.storage.setNotebookViewMode(
                          notebook.id,
                          NotebookViewMode.continuousVertical,
                        );
                        widget.onLocalChanged();
                      },
                      continuousEditorBuilder: (String pageId) =>
                          ContinuousNotebookEditorScreen(
                        storage: widget.storage,
                        notebookId: notebook.id,
                        notebookTitle: notebook.title,
                        initialPageId: pageId,
                        onSaved: widget.onLocalChanged,
                        onAutoSync: widget.onAutoSync,
                        folderId: folderId,
                        pdfAssetId: pdfAssetId,
                        rootPagesOnly: rootPagesOnly,
                        scopeTitle: scopeTitle,
                        onSwitchToSinglePage: (String pageId) async {
                          await widget.storage.setNotebookViewMode(
                            notebook.id,
                            NotebookViewMode.singlePage,
                          );
                          widget.onLocalChanged();
                        },
                      ),
                    ),
        ),
      );
    } finally {
      _pageOpen = false;
    }
    await _reload();
    await _runAutoSync();
  }

  Future<void> _setViewMode(NotebookViewMode mode) async {
    final InkNotebook? notebook = _notebook;
    if (notebook == null || notebook.viewMode == mode) return;
    await widget.storage.setNotebookViewMode(notebook.id, mode);
    widget.onLocalChanged();
    await _reload(showLoading: false);
  }

  Future<void> _renamePage(InkPageSummary page) async {
    final String? title = await _promptTitle(
      context,
      dialogTitle: 'Renomear página',
      hintText: 'Nome da página',
      initialValue: page.title,
    );
    if (title == null) return;
    await widget.storage.renamePage(widget.notebookId, page.id, title);
    widget.onLocalChanged();
    await _reload();
  }

  Future<void> _duplicatePage(InkPageSummary page) async {
    await widget.storage.duplicatePage(widget.notebookId, page.id);
    widget.onLocalChanged();
    await _reload();
  }

  Future<void> _deletePage(InkPageSummary page) async {
    final bool confirmed = await _confirmDelete(
      context,
      title: 'Excluir “${page.title}”?',
      message: 'Os traços desta página serão excluídos.',
    );
    if (!confirmed) return;
    await widget.storage.deletePage(widget.notebookId, page.id);
    widget.onLocalChanged();
    await _reload();
    await _runAutoSync();
  }

  void _togglePageSelection(String pageId) {
    setState(() {
      if (!_selectedPageIds.add(pageId)) {
        _selectedPageIds.remove(pageId);
      }
    });
  }

  void _selectAllPages() {
    setState(() {
      if (_selectedPageIds.length == _regularPages.length) {
        _selectedPageIds.clear();
      } else {
        _selectedPageIds
          ..clear()
          ..addAll(_regularPages.map((InkPageSummary page) => page.id));
      }
    });
  }

  Future<void> _deleteSelectedPages() async {
    final int count = _selectedPageIds.length;
    if (count == 0) return;
    final bool confirmed = await _confirmDelete(
      context,
      title: 'Excluir $count página(s)?',
      message: 'Todas as páginas selecionadas e seus traços serão excluídos.',
    );
    if (!confirmed) return;
    await widget.storage.deletePages(
      widget.notebookId,
      Set<String>.of(_selectedPageIds),
    );
    _selectedPageIds.clear();
    widget.onLocalChanged();
    await _reload();
    await _runAutoSync();
  }

  @override
  Widget build(BuildContext context) {
    final InkNotebook? notebook = _notebook;
    final bool selectionMode = _selectedPageIds.isNotEmpty;
    return Scaffold(
      appBar: AppBar(
        leading: selectionMode
            ? IconButton(
                tooltip: 'Cancelar seleção',
                onPressed: () => setState(_selectedPageIds.clear),
                icon: const Icon(Icons.close),
              )
            : null,
        title: Text(
          selectionMode
              ? '${_selectedPageIds.length} selecionada(s)'
              : notebook?.title ?? 'Caderno',
        ),
        actions: selectionMode
            ? <Widget>[
                IconButton(
                  tooltip: _selectedPageIds.length == _regularPages.length
                      ? 'Desmarcar todas'
                      : 'Selecionar todas',
                  onPressed: _selectAllPages,
                  icon: const Icon(Icons.select_all),
                ),
                if (_folderGroups.isNotEmpty)
                  IconButton(
                    tooltip: 'Mover selecionadas para pasta',
                    onPressed: _moveSelectedToFolder,
                    icon: const Icon(Icons.drive_file_move_outline),
                  ),
                IconButton(
                  tooltip: 'Excluir selecionadas',
                  onPressed: _deleteSelectedPages,
                  icon: const Icon(Icons.delete_outline),
                ),
                const SizedBox(width: 8),
              ]
            : <Widget>[
                if (_exportingPdf)
                  Padding(
                    padding: const EdgeInsets.all(14),
                    child: Tooltip(
                      message: _exportProgress == null
                          ? 'Preparando PDF'
                          : 'Página ${_exportProgress!.currentPage} de ${_exportProgress!.totalPages}',
                      child: const SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  )
                else
                  IconButton(
                    tooltip: 'Exportar caderno como PDF',
                    onPressed: notebook == null ? null : _exportNotebookPdf,
                    icon: const Icon(Icons.file_download_outlined),
                  ),
                if (_importingPdf)
                  const Padding(
                    padding: EdgeInsets.all(14),
                    child: SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                else
                  IconButton(
                    tooltip: 'Importar PDF',
                    onPressed: notebook == null ? null : _importPdf,
                    icon: const Icon(Icons.picture_as_pdf_outlined),
                  ),
                IconButton(
                  tooltip: 'Modo de estudo',
                  onPressed: _pdfGroups.isEmpty ? null : _openStudyMode,
                  icon: const Icon(Icons.vertical_split_outlined),
                ),
                PopupMenuButton<NotebookViewMode>(
                  tooltip: 'Modo de páginas',
                  initialValue: notebook?.viewMode,
                  onSelected: _setViewMode,
                  icon: Icon(
                    notebook?.viewMode == NotebookViewMode.continuousVertical
                        ? Icons.view_agenda_outlined
                        : Icons.crop_portrait_outlined,
                  ),
                  itemBuilder: (BuildContext context) =>
                      const <PopupMenuEntry<NotebookViewMode>>[
                    PopupMenuItem<NotebookViewMode>(
                      value: NotebookViewMode.singlePage,
                      child: ListTile(
                        leading: Icon(Icons.crop_portrait_outlined),
                        title: Text('Página única'),
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                    PopupMenuItem<NotebookViewMode>(
                      value: NotebookViewMode.continuousVertical,
                      child: ListTile(
                        leading: Icon(Icons.view_agenda_outlined),
                        title: Text('Rolagem contínua'),
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                  ],
                ),
                IconButton(
                  tooltip: 'Organizar páginas',
                  onPressed:
                      _regularPages.length < 2 ? null : _openPageOrganizer,
                  icon: const Icon(Icons.reorder),
                ),
                IconButton(
                  tooltip: 'Favoritos deste caderno',
                  onPressed: _openFavorites,
                  icon: const Icon(Icons.star_rounded),
                ),
                IconButton(
                  tooltip: 'Nova pasta',
                  onPressed: notebook == null ? null : _createFolder,
                  icon: const Icon(Icons.create_new_folder_outlined),
                ),
                IconButton(
                  tooltip: 'Nova página',
                  onPressed: notebook == null ? null : _createPage,
                  icon: const Icon(Icons.note_add_outlined),
                ),
                const SizedBox(width: 8),
              ],
      ),
      floatingActionButton: notebook == null || selectionMode
          ? null
          : FloatingActionButton.extended(
              onPressed: _createPage,
              icon: const Icon(Icons.add),
              label: const Text('Nova página'),
            ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null || _notebook == null) {
      return _ErrorView(
          message: 'Não foi possível abrir este caderno.', onRetry: _reload);
    }
    final bool hasPdfFolder = _pdfGroups.isNotEmpty;
    final int leadingItems = (hasPdfFolder ? 1 : 0) + _folderGroups.length;
    return RefreshIndicator(
      onRefresh: _reload,
      child: LibraryCollection(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 104),
        physics: const AlwaysScrollableScrollPhysics(),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 230,
          childAspectRatio: 0.68,
          crossAxisSpacing: 16,
          mainAxisSpacing: 16,
        ),
        itemCount: _regularPages.length + leadingItems,
        itemBuilder: (BuildContext context, int index) {
          if (hasPdfFolder && index == 0) {
            final int pageCount = _pdfGroups.fold<int>(
              0,
              (int total, _PdfGroup group) => total + group.pages.length,
            );
            return _PdfFolderCard(
              pdfCount: _pdfGroups.length,
              pageCount: pageCount,
              onTap: _selectedPageIds.isEmpty ? _openPdfFolder : null,
            );
          }
          final int folderIndex = index - (hasPdfFolder ? 1 : 0);
          if (folderIndex >= 0 && folderIndex < _folderGroups.length) {
            final _PageFolderGroup group = _folderGroups[folderIndex];
            return _PageFolderCard(
              storage: widget.storage,
              notebookId: widget.notebookId,
              onAppearanceChanged: widget.onLocalChanged,
              group: group,
              onTap: _selectedPageIds.isEmpty ? () => _openFolder(group) : null,
              onDelete:
                  _selectedPageIds.isEmpty ? () => _deleteFolder(group) : null,
            );
          }
          final int pageIndex = index - leadingItems;
          final InkPageSummary page = _regularPages[pageIndex];
          final bool selected = _selectedPageIds.contains(page.id);
          return _PageCard(
            storage: widget.storage,
            notebookId: widget.notebookId,
            onBookmarkChanged: widget.onLocalChanged,
            page: page,
            selected: selected,
            selectionMode: _selectedPageIds.isNotEmpty,
            onTap: () => _selectedPageIds.isEmpty
                ? _openPage(page)
                : _togglePageSelection(page.id),
            onLongPress: () => _togglePageSelection(page.id),
            onRename: () => _renamePage(page),
            onDuplicate: () => _duplicatePage(page),
            onMove:
                _folderGroups.isEmpty ? null : () => _movePageToFolder(page),
            onDelete: () => _deletePage(page),
          );
        },
      ),
    );
  }
}

class _PageFolderScreen extends StatefulWidget {
  const _PageFolderScreen({
    required this.storage,
    required this.notebookId,
    required this.notebookTitle,
    required this.folderId,
    required this.onLocalChanged,
    required this.onAutoSync,
  });

  final NotebookStorage storage;
  final String notebookId;
  final String notebookTitle;
  final String folderId;
  final VoidCallback onLocalChanged;
  final Future<SyncOutcome?> Function() onAutoSync;

  @override
  State<_PageFolderScreen> createState() => _PageFolderScreenState();
}

class _PageFolderScreenState extends State<_PageFolderScreen>
    with WidgetsBindingObserver, _NotebookTabRefresh<_PageFolderScreen> {
  @override
  NotebookStorage get tabStorage => widget.storage;
  @override
  bool get canSwitchTab => !_loading && !_autoSyncing;
  @override
  Future<void> refreshTab() => _reload(showLoading: false);
  InkNotebook? _notebook;
  InkPageFolder? _folder;
  List<InkPageSummary> _pages = <InkPageSummary>[];
  final Set<String> _selectedPageIds = <String>{};
  bool _loading = true;
  bool _pageOpen = false;
  bool _autoSyncing = false;
  Object? _error;
  Timer? _autoSyncTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _autoSyncTimer =
        Timer.periodic(_automaticSyncInterval, (_) => _runAutoSync());
    _reload();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _autoSyncTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_pageOpen) _runAutoSync();
  }

  Future<void> _runAutoSync() async {
    if (!mounted || _loading || _pageOpen || _autoSyncing) return;
    _autoSyncing = true;
    try {
      await refreshFromSync(widget.onAutoSync);
    } finally {
      _autoSyncing = false;
    }
  }

  Future<void> _reload({bool showLoading = true}) async {
    final generation = ++_reloadGeneration;
    if (mounted && showLoading) setState(() => _loading = true);
    try {
      final InkLibrary library = await widget.storage.loadLibrary();
      final InkNotebook? notebook = _findNotebook(library, widget.notebookId);
      if (notebook == null) throw StateError('Caderno não encontrado');
      InkPageFolder? folder;
      for (final InkPageFolder candidate in notebook.folders) {
        if (candidate.id == widget.folderId) folder = candidate;
      }
      if (folder == null) throw StateError('Pasta não encontrada');
      final List<InkPageSummary> pages = notebook.pages
          .where((InkPageSummary page) => page.folderId == widget.folderId)
          .toList();
      if (!mounted || generation != _reloadGeneration) return;
      setState(() {
        _notebook = notebook;
        _folder = folder;
        _pages = pages;
        _selectedPageIds.removeWhere(
          (String id) => !pages.any((InkPageSummary page) => page.id == id),
        );
        _loading = false;
        _error = null;
      });
    } catch (error) {
      if (!mounted || generation != _reloadGeneration) return;
      setState(() {
        _loading = false;
        _error = error;
      });
    }
  }

  Future<void> _createPage() async {
    final InkPageSummary page = await widget.storage.createPage(
      widget.notebookId,
      folderId: widget.folderId,
    );
    widget.onLocalChanged();
    await _openPage(page);
  }

  Future<void> _openPageOrganizer() async {
    final InkPageFolder? folder = _folder;
    if (folder == null || _pages.length < 2) return;
    _pageOpen = true;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (BuildContext context) => _PageOrganizerScreen(
            storage: widget.storage,
            notebookId: widget.notebookId,
            scopeTitle: folder.title,
            pages: _pages,
            onLocalChanged: widget.onLocalChanged,
          ),
        ),
      );
    } finally {
      _pageOpen = false;
    }
    await _reload(showLoading: false);
    await _runAutoSync();
  }

  Future<void> _openPage(InkPageSummary page) async {
    final InkNotebook? notebook = _notebook;
    final InkPageFolder? folder = _folder;
    if (notebook == null || folder == null) return;
    _pageOpen = true;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (BuildContext context) =>
              notebook.viewMode == NotebookViewMode.continuousVertical
                  ? ContinuousNotebookEditorScreen(
                      storage: widget.storage,
                      notebookId: notebook.id,
                      notebookTitle: notebook.title,
                      initialPageId: page.id,
                      folderId: folder.id,
                      scopeTitle: folder.title,
                      onSaved: widget.onLocalChanged,
                      onAutoSync: widget.onAutoSync,
                      onSwitchToSinglePage: (String pageId) async {
                        await widget.storage.setNotebookViewMode(
                          notebook.id,
                          NotebookViewMode.singlePage,
                        );
                        widget.onLocalChanged();
                      },
                    )
                  : NotebookInkEditorScreen(
                      storage: widget.storage,
                      notebookId: notebook.id,
                      notebookTitle: notebook.title,
                      pageId: page.id,
                      onSaved: widget.onLocalChanged,
                      onAutoSync: widget.onAutoSync,
                      onSwitchToContinuousPage: (String pageId) async {
                        await widget.storage.setNotebookViewMode(
                          notebook.id,
                          NotebookViewMode.continuousVertical,
                        );
                        widget.onLocalChanged();
                      },
                      continuousEditorBuilder: (String pageId) =>
                          ContinuousNotebookEditorScreen(
                        storage: widget.storage,
                        notebookId: notebook.id,
                        notebookTitle: notebook.title,
                        initialPageId: pageId,
                        folderId: folder.id,
                        scopeTitle: folder.title,
                        onSaved: widget.onLocalChanged,
                        onAutoSync: widget.onAutoSync,
                        onSwitchToSinglePage: (String pageId) async {
                          await widget.storage.setNotebookViewMode(
                            notebook.id,
                            NotebookViewMode.singlePage,
                          );
                          widget.onLocalChanged();
                        },
                      ),
                    ),
        ),
      );
    } finally {
      _pageOpen = false;
    }
    await _reload();
    await _runAutoSync();
  }

  Future<void> _renameFolder() async {
    final InkPageFolder? folder = _folder;
    if (folder == null) return;
    final String? title = await _promptTitle(
      context,
      dialogTitle: 'Renomear pasta',
      hintText: 'Nome da pasta',
      initialValue: folder.title,
    );
    if (title == null) return;
    await widget.storage.renameFolder(widget.notebookId, folder.id, title);
    widget.onLocalChanged();
    await _reload(showLoading: false);
  }

  Future<void> _deleteFolder() async {
    final folder = _folder;
    if (folder == null || !await _confirmDeleteFolder(context, folder.title)) {
      return;
    }
    try {
      await widget.storage.deleteFolder(widget.notebookId, folder.id);
      widget.onLocalChanged();
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content:
                Text('Não foi possível excluir a pasta. Tente novamente.')));
      }
    }
  }

  Future<void> _renamePage(InkPageSummary page) async {
    final String? title = await _promptTitle(
      context,
      dialogTitle: 'Renomear página',
      hintText: 'Nome da página',
      initialValue: page.title,
    );
    if (title == null) return;
    await widget.storage.renamePage(widget.notebookId, page.id, title);
    widget.onLocalChanged();
    await _reload(showLoading: false);
  }

  Future<void> _duplicatePage(InkPageSummary page) async {
    await widget.storage.duplicatePage(widget.notebookId, page.id);
    widget.onLocalChanged();
    await _reload(showLoading: false);
  }

  Future<void> _deletePages(Set<String> ids) async {
    if (ids.isEmpty) return;
    final bool confirmed = await _confirmDelete(
      context,
      title: 'Excluir ${ids.length} página(s)?',
      message: 'Os traços e textos dessas páginas serão excluídos.',
    );
    if (!confirmed) return;
    await widget.storage.deletePages(widget.notebookId, ids);
    _selectedPageIds.clear();
    widget.onLocalChanged();
    await _reload(showLoading: false);
    await _runAutoSync();
  }

  Future<void> _movePages(Set<String> ids) async {
    final InkNotebook? notebook = _notebook;
    if (notebook == null || ids.isEmpty) return;
    final String? destination = await _chooseFolderDestination(
      context,
      notebook,
      currentFolderId: widget.folderId,
    );
    if (destination == null) return;
    await widget.storage.movePagesToFolder(
      notebook.id,
      ids,
      destination == _rootFolderDestination ? null : destination,
    );
    _selectedPageIds.clear();
    widget.onLocalChanged();
    await _reload(showLoading: false);
  }

  void _toggleSelection(String id) {
    setState(() {
      if (!_selectedPageIds.add(id)) _selectedPageIds.remove(id);
    });
  }

  @override
  Widget build(BuildContext context) {
    final bool selecting = _selectedPageIds.isNotEmpty;
    return Scaffold(
      appBar: AppBar(
        leading: selecting
            ? IconButton(
                tooltip: 'Cancelar seleção',
                onPressed: () => setState(_selectedPageIds.clear),
                icon: const Icon(Icons.close),
              )
            : null,
        title: Text(
          selecting
              ? '${_selectedPageIds.length} selecionada(s)'
              : _folder?.title ?? 'Pasta',
        ),
        actions: selecting
            ? <Widget>[
                IconButton(
                  tooltip: 'Mover selecionadas',
                  onPressed: () => _movePages(Set<String>.of(_selectedPageIds)),
                  icon: const Icon(Icons.drive_file_move_outline),
                ),
                IconButton(
                  tooltip: 'Excluir selecionadas',
                  onPressed: () =>
                      _deletePages(Set<String>.of(_selectedPageIds)),
                  icon: const Icon(Icons.delete_outline),
                ),
              ]
            : <Widget>[
                IconButton(
                  tooltip: 'Organizar páginas',
                  onPressed: _pages.length < 2 ? null : _openPageOrganizer,
                  icon: const Icon(Icons.reorder),
                ),
                IconButton(
                  tooltip: 'Renomear pasta',
                  onPressed: _folder == null ? null : _renameFolder,
                  icon: const Icon(Icons.edit_outlined),
                ),
                IconButton(
                  tooltip: 'Excluir pasta',
                  onPressed: _folder == null ? null : _deleteFolder,
                  icon: const Icon(Icons.delete_outline),
                ),
                IconButton(
                  tooltip: 'Nova página nesta pasta',
                  onPressed: _folder == null ? null : _createPage,
                  icon: const Icon(Icons.note_add_outlined),
                ),
                const SizedBox(width: 8),
              ],
      ),
      floatingActionButton: _folder == null || selecting
          ? null
          : FloatingActionButton.extended(
              onPressed: _createPage,
              icon: const Icon(Icons.add),
              label: const Text('Nova página'),
            ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null || _folder == null) {
      return _ErrorView(
        message: 'Não foi possível abrir esta pasta.',
        onRetry: _reload,
      );
    }
    if (_pages.isEmpty) {
      return const _EmptyView(
        icon: Icons.folder_open_outlined,
        title: 'Pasta vazia',
        message: 'Crie uma página ou mova páginas para esta pasta.',
      );
    }
    return RefreshIndicator(
      onRefresh: _reload,
      child: LibraryCollection(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 104),
        physics: const AlwaysScrollableScrollPhysics(),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 230,
          childAspectRatio: 0.68,
          crossAxisSpacing: 16,
          mainAxisSpacing: 16,
        ),
        itemCount: _pages.length,
        itemBuilder: (BuildContext context, int index) {
          final InkPageSummary page = _pages[index];
          final bool selected = _selectedPageIds.contains(page.id);
          return _PageCard(
            storage: widget.storage,
            notebookId: widget.notebookId,
            onBookmarkChanged: widget.onLocalChanged,
            page: page,
            selected: selected,
            selectionMode: _selectedPageIds.isNotEmpty,
            onTap: () => _selectedPageIds.isEmpty
                ? _openPage(page)
                : _toggleSelection(page.id),
            onLongPress: () => _toggleSelection(page.id),
            onRename: () => _renamePage(page),
            onDuplicate: () => _duplicatePage(page),
            onMove: () => _movePages(<String>{page.id}),
            onDelete: () => _deletePages(<String>{page.id}),
          );
        },
      ),
    );
  }
}

class _PdfFolderScreen extends StatefulWidget {
  const _PdfFolderScreen({
    required this.storage,
    required this.notebookId,
    required this.notebookTitle,
    required this.onLocalChanged,
    required this.onAutoSync,
  });

  final NotebookStorage storage;
  final String notebookId;
  final String notebookTitle;
  final VoidCallback onLocalChanged;
  final Future<SyncOutcome?> Function() onAutoSync;

  @override
  State<_PdfFolderScreen> createState() => _PdfFolderScreenState();
}

class _PdfFolderScreenState extends State<_PdfFolderScreen>
    with WidgetsBindingObserver, _NotebookTabRefresh<_PdfFolderScreen> {
  @override
  NotebookStorage get tabStorage => widget.storage;
  @override
  bool get canSwitchTab => !_loading && !_autoSyncing;
  @override
  Future<void> refreshTab() => _reload(showLoading: false);
  InkNotebook? _notebook;
  List<_PdfGroup> _groups = <_PdfGroup>[];
  Object? _error;
  bool _loading = true;
  bool _childOpen = false;
  bool _autoSyncing = false;
  Timer? _autoSyncTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _autoSyncTimer =
        Timer.periodic(_automaticSyncInterval, (_) => _runAutoSync());
    _reload();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _autoSyncTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_childOpen) {
      _runAutoSync();
    }
  }

  Future<void> _runAutoSync() async {
    if (!mounted || _loading || _childOpen || _autoSyncing) return;
    _autoSyncing = true;
    try {
      await refreshFromSync(widget.onAutoSync);
    } finally {
      _autoSyncing = false;
    }
  }

  Future<void> _reload({bool showLoading = true}) async {
    final generation = ++_reloadGeneration;
    if (mounted && showLoading) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final InkLibrary library = await widget.storage.loadLibrary();
      final InkNotebook? notebook = _findNotebook(library, widget.notebookId);
      if (notebook == null) throw StateError('Caderno não encontrado');
      final _NotebookPageContent content =
          await _loadNotebookPageContent(widget.storage, notebook);
      if (!mounted || generation != _reloadGeneration) return;
      setState(() {
        _notebook = notebook;
        _groups = content.pdfGroups;
        _error = null;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || generation != _reloadGeneration) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  Future<void> _openGroup(_PdfGroup group) async {
    _childOpen = true;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (BuildContext context) => _PdfDocumentScreen(
            storage: widget.storage,
            notebookId: widget.notebookId,
            notebookTitle: widget.notebookTitle,
            assetId: group.assetId,
            sourceName: group.sourceName,
            onLocalChanged: widget.onLocalChanged,
            onAutoSync: widget.onAutoSync,
          ),
        ),
      );
    } finally {
      _childOpen = false;
    }
    await _reload();
    await _runAutoSync();
  }

  Future<void> _deleteGroup(_PdfGroup group) async {
    final bool confirmed = await _confirmDelete(
      context,
      title: 'Excluir “${group.sourceName}”?',
      message:
          'As ${group.pages.length} página(s) deste PDF e todas as anotações nelas serão excluídas.',
    );
    if (!confirmed) return;
    await widget.storage.deletePages(
      widget.notebookId,
      group.pages.map((_PdfGroupedPage page) => page.summary.id).toSet(),
    );
    widget.onLocalChanged();
    await _reload();
    await _runAutoSync();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('PDFs')),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null || _notebook == null) {
      return _ErrorView(
        message: 'Não foi possível abrir a pasta de PDFs.',
        onRetry: _reload,
      );
    }
    if (_groups.isEmpty) {
      return const _EmptyView(
        icon: Icons.picture_as_pdf_outlined,
        title: 'Nenhum PDF',
        message: 'Os PDFs importados neste caderno aparecerão aqui.',
      );
    }
    return RefreshIndicator(
      onRefresh: _reload,
      child: LibraryCollection(
        padding: const EdgeInsets.all(18),
        physics: const AlwaysScrollableScrollPhysics(),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 260,
          childAspectRatio: 0.76,
          crossAxisSpacing: 16,
          mainAxisSpacing: 16,
        ),
        itemCount: _groups.length,
        itemBuilder: (BuildContext context, int index) {
          final _PdfGroup group = _groups[index];
          return _PdfDocumentCard(
            storage: widget.storage,
            group: group,
            onTap: () => _openGroup(group),
            onDelete: () => _deleteGroup(group),
          );
        },
      ),
    );
  }
}

class _PdfDocumentScreen extends StatefulWidget {
  const _PdfDocumentScreen({
    required this.storage,
    required this.notebookId,
    required this.notebookTitle,
    required this.assetId,
    required this.sourceName,
    required this.onLocalChanged,
    required this.onAutoSync,
  });

  final NotebookStorage storage;
  final String notebookId;
  final String notebookTitle;
  final String assetId;
  final String sourceName;
  final VoidCallback onLocalChanged;
  final Future<SyncOutcome?> Function() onAutoSync;

  @override
  State<_PdfDocumentScreen> createState() => _PdfDocumentScreenState();
}

class _PdfDocumentScreenState extends State<_PdfDocumentScreen>
    with WidgetsBindingObserver, _NotebookTabRefresh<_PdfDocumentScreen> {
  @override
  NotebookStorage get tabStorage => widget.storage;
  @override
  bool get canSwitchTab => !_loading && !_autoSyncing;
  @override
  Future<void> refreshTab() => _reload(showLoading: false);
  InkNotebook? _notebook;
  _PdfGroup? _group;
  final Set<String> _selectedPageIds = <String>{};
  Object? _error;
  bool _loading = true;
  bool _pageOpen = false;
  bool _autoSyncing = false;
  Timer? _autoSyncTimer;

  Future<void> _openStudyMode() async {
    if (_pageOpen) return;
    _pageOpen = true;
    try {
      await Navigator.of(context).push<void>(MaterialPageRoute<void>(
        builder: (_) => StudyModeScreen(
          storage: widget.storage,
          notebookId: widget.notebookId,
          initialPdfAssetId: widget.assetId,
          onLocalChanged: widget.onLocalChanged,
          onAutoSync: widget.onAutoSync,
        ),
      ));
    } finally {
      _pageOpen = false;
    }
    if (!mounted) return;
    await _reload(showLoading: false);
    await _runAutoSync();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _autoSyncTimer =
        Timer.periodic(_automaticSyncInterval, (_) => _runAutoSync());
    _reload();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _autoSyncTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_pageOpen) {
      _runAutoSync();
    }
  }

  Future<void> _runAutoSync() async {
    if (!mounted || _loading || _pageOpen || _autoSyncing) return;
    _autoSyncing = true;
    try {
      await refreshFromSync(widget.onAutoSync);
    } finally {
      _autoSyncing = false;
    }
  }

  Future<void> _reload({bool showLoading = true}) async {
    final generation = ++_reloadGeneration;
    if (mounted && showLoading) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final InkLibrary library = await widget.storage.loadLibrary();
      final InkNotebook? notebook = _findNotebook(library, widget.notebookId);
      if (notebook == null) throw StateError('Caderno não encontrado');
      final _NotebookPageContent content =
          await _loadNotebookPageContent(widget.storage, notebook);
      _PdfGroup? group;
      for (final _PdfGroup candidate in content.pdfGroups) {
        if (candidate.assetId == widget.assetId) group = candidate;
      }
      if (!mounted || generation != _reloadGeneration) return;
      setState(() {
        _notebook = notebook;
        _group = group;
        _selectedPageIds.removeWhere(
          (String pageId) =>
              group == null ||
              !group.pages.any(
                (_PdfGroupedPage page) => page.summary.id == pageId,
              ),
        );
        _error = null;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || generation != _reloadGeneration) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  Future<void> _openPage(InkPageSummary page) async {
    final InkNotebook? notebook = _notebook;
    if (notebook == null) return;
    _pageOpen = true;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (BuildContext context) =>
              notebook.viewMode == NotebookViewMode.continuousVertical
                  ? ContinuousNotebookEditorScreen(
                      storage: widget.storage,
                      notebookId: notebook.id,
                      notebookTitle: notebook.title,
                      initialPageId: page.id,
                      pdfAssetId: widget.assetId,
                      scopeTitle: widget.sourceName,
                      onSaved: widget.onLocalChanged,
                      onAutoSync: widget.onAutoSync,
                      onSwitchToSinglePage: (String pageId) async {
                        await widget.storage.setNotebookViewMode(
                          notebook.id,
                          NotebookViewMode.singlePage,
                        );
                        widget.onLocalChanged();
                      },
                    )
                  : NotebookInkEditorScreen(
                      storage: widget.storage,
                      notebookId: notebook.id,
                      notebookTitle: notebook.title,
                      pageId: page.id,
                      onSaved: widget.onLocalChanged,
                      onAutoSync: widget.onAutoSync,
                      onSwitchToContinuousPage: (String pageId) async {
                        await widget.storage.setNotebookViewMode(
                          notebook.id,
                          NotebookViewMode.continuousVertical,
                        );
                        widget.onLocalChanged();
                      },
                      continuousEditorBuilder: (String pageId) =>
                          ContinuousNotebookEditorScreen(
                        storage: widget.storage,
                        notebookId: notebook.id,
                        notebookTitle: notebook.title,
                        initialPageId: pageId,
                        pdfAssetId: widget.assetId,
                        scopeTitle: widget.sourceName,
                        onSaved: widget.onLocalChanged,
                        onAutoSync: widget.onAutoSync,
                        onSwitchToSinglePage: (String pageId) async {
                          await widget.storage.setNotebookViewMode(
                            notebook.id,
                            NotebookViewMode.singlePage,
                          );
                          widget.onLocalChanged();
                        },
                      ),
                    ),
        ),
      );
    } finally {
      _pageOpen = false;
    }
    await _reload();
    await _runAutoSync();
  }

  Future<void> _renamePage(InkPageSummary page) async {
    final String? title = await _promptTitle(
      context,
      dialogTitle: 'Renomear página',
      hintText: 'Nome da página',
      initialValue: page.title,
    );
    if (title == null) return;
    await widget.storage.renamePage(widget.notebookId, page.id, title);
    widget.onLocalChanged();
    await _reload();
  }

  Future<void> _duplicatePage(InkPageSummary page) async {
    await widget.storage.duplicatePage(widget.notebookId, page.id);
    widget.onLocalChanged();
    await _reload();
  }

  Future<void> _deletePage(InkPageSummary page) async {
    final bool confirmed = await _confirmDelete(
      context,
      title: 'Excluir “${page.title}”?',
      message: 'Esta página do PDF e seus traços serão excluídos.',
    );
    if (!confirmed) return;
    await widget.storage.deletePage(widget.notebookId, page.id);
    widget.onLocalChanged();
    await _reload();
    await _runAutoSync();
    if (mounted && _group == null) Navigator.pop(context);
  }

  void _togglePageSelection(String pageId) {
    setState(() {
      if (!_selectedPageIds.add(pageId)) {
        _selectedPageIds.remove(pageId);
      }
    });
  }

  void _selectAllPages() {
    final List<_PdfGroupedPage> pages = _group?.pages ?? <_PdfGroupedPage>[];
    setState(() {
      if (_selectedPageIds.length == pages.length) {
        _selectedPageIds.clear();
      } else {
        _selectedPageIds
          ..clear()
          ..addAll(
            pages.map((_PdfGroupedPage page) => page.summary.id),
          );
      }
    });
  }

  Future<void> _deleteSelectedPages() async {
    final int count = _selectedPageIds.length;
    if (count == 0) return;
    final bool confirmed = await _confirmDelete(
      context,
      title: 'Excluir $count página(s)?',
      message:
          'As páginas selecionadas do PDF e todas as anotações nelas serão excluídas.',
    );
    if (!confirmed) return;
    await widget.storage.deletePages(
      widget.notebookId,
      Set<String>.of(_selectedPageIds),
    );
    _selectedPageIds.clear();
    widget.onLocalChanged();
    await _reload();
    await _runAutoSync();
    if (mounted && _group == null) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final bool selectionMode = _selectedPageIds.isNotEmpty;
    final int pageCount = _group?.pages.length ?? 0;
    return Scaffold(
      appBar: AppBar(
        leading: selectionMode
            ? IconButton(
                tooltip: 'Cancelar seleção',
                onPressed: () => setState(_selectedPageIds.clear),
                icon: const Icon(Icons.close),
              )
            : null,
        title: Text(
          selectionMode
              ? '${_selectedPageIds.length} selecionada(s)'
              : widget.sourceName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: selectionMode
            ? <Widget>[
                IconButton(
                  tooltip: _selectedPageIds.length == pageCount
                      ? 'Desmarcar todas'
                      : 'Selecionar todas',
                  onPressed: _selectAllPages,
                  icon: const Icon(Icons.select_all),
                ),
                IconButton(
                  tooltip: 'Excluir selecionadas',
                  onPressed: _deleteSelectedPages,
                  icon: const Icon(Icons.delete_outline),
                ),
                const SizedBox(width: 8),
              ]
            : <Widget>[
                IconButton(
                  tooltip: 'Modo de estudo',
                  onPressed: pageCount == 0 ? null : _openStudyMode,
                  icon: const Icon(Icons.vertical_split_outlined),
                ),
              ],
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null || _notebook == null) {
      return _ErrorView(
        message: 'Não foi possível abrir este PDF.',
        onRetry: _reload,
      );
    }
    final List<_PdfGroupedPage> pages = _group?.pages ?? <_PdfGroupedPage>[];
    if (pages.isEmpty) {
      return const _EmptyView(
        icon: Icons.picture_as_pdf_outlined,
        title: 'PDF vazio',
        message: 'As páginas deste PDF foram excluídas.',
      );
    }
    return RefreshIndicator(
      onRefresh: _reload,
      child: LibraryCollection(
        padding: const EdgeInsets.all(18),
        physics: const AlwaysScrollableScrollPhysics(),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 230,
          childAspectRatio: 0.68,
          crossAxisSpacing: 16,
          mainAxisSpacing: 16,
        ),
        itemCount: pages.length,
        itemBuilder: (BuildContext context, int index) {
          final InkPageSummary page = pages[index].summary;
          final bool selected = _selectedPageIds.contains(page.id);
          return _PageCard(
            storage: widget.storage,
            notebookId: widget.notebookId,
            onBookmarkChanged: widget.onLocalChanged,
            page: page,
            selected: selected,
            selectionMode: _selectedPageIds.isNotEmpty,
            onTap: () => _selectedPageIds.isEmpty
                ? _openPage(page)
                : _togglePageSelection(page.id),
            onLongPress: () => _togglePageSelection(page.id),
            onRename: () => _renamePage(page),
            onDuplicate: () => _duplicatePage(page),
            onDelete: () => _deletePage(page),
          );
        },
      ),
    );
  }
}

class _NotebookCard extends StatelessWidget {
  const _NotebookCard({
    required this.notebook,
    required this.storage,
    required this.onAppearanceChanged,
    required this.onTap,
    required this.onExport,
    required this.onRename,
    required this.onDelete,
    required this.exportEnabled,
    required this.isExporting,
  });

  final InkNotebook notebook;
  final NotebookStorage storage;
  final VoidCallback onAppearanceChanged;
  final VoidCallback onTap;
  final VoidCallback onExport;
  final VoidCallback onRename;
  final VoidCallback onDelete;
  final bool exportEnabled;
  final bool isExporting;

  @override
  Widget build(BuildContext context) {
    final Color color = Color(notebook.colorValue);
    return Card(
      clipBehavior: Clip.antiAlias,
      elevation: 1,
      child: InkWell(
        onTap: onTap,
        child: LibraryCardLayout(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Expanded(
              child: LibraryCover(
                storage: storage,
                entityId: notebook.id,
                notebookId: notebook.id,
                onChanged: onAppearanceChanged,
                fallback: color,
                child: Stack(
                  children: <Widget>[
                    Positioned(
                      right: -18,
                      bottom: -22,
                      child: Icon(
                        Icons.menu_book,
                        size: 126,
                        color: Colors.white.withAlpha(35),
                      ),
                    ),
                    const Padding(
                      padding: EdgeInsets.all(18),
                      child: Align(
                        alignment: Alignment.topLeft,
                        child: Icon(Icons.book_outlined, color: Colors.white),
                      ),
                    ),
                    Positioned(
                      right: 4,
                      top: 4,
                      child: PopupMenuButton<String>(
                        iconColor: Colors.white,
                        onSelected: (String action) {
                          if (action == 'export') onExport();
                          if (action == 'rename') onRename();
                          if (action == 'delete') onDelete();
                        },
                        itemBuilder: (BuildContext context) =>
                            <PopupMenuEntry<String>>[
                          PopupMenuItem<String>(
                            value: 'export',
                            enabled: exportEnabled,
                            child: ListTile(
                              leading: isExporting
                                  ? const SizedBox.square(
                                      dimension: 20,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.file_download_outlined),
                              title: Text(
                                isExporting ? 'Exportando…' : 'Exportar PDF',
                              ),
                            ),
                          ),
                          const PopupMenuDivider(),
                          PopupMenuItem<String>(
                            value: 'rename',
                            child: const ListTile(
                              leading: Icon(Icons.edit_outlined),
                              title: Text('Renomear'),
                            ),
                          ),
                          PopupMenuItem<String>(
                            value: 'delete',
                            child: const ListTile(
                              leading: Icon(Icons.delete_outline),
                              title: Text('Excluir'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    notebook.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${notebook.pages.length} página(s)',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<Set<String>?> _selectPagesForExport(
  BuildContext context,
  InkNotebook notebook, {
  Set<String> initiallySelected = const <String>{},
}) async {
  final Set<String> availableIds =
      notebook.pages.map((InkPageSummary page) => page.id).toSet();
  final Set<String> selected = initiallySelected.intersection(availableIds);
  return showDialog<Set<String>>(
    context: context,
    builder: (BuildContext context) => StatefulBuilder(
      builder: (BuildContext context, StateSetter setDialogState) {
        return AlertDialog(
          title: const Text('Escolher páginas para exportar'),
          content: SizedBox(
            width: 520,
            height: MediaQuery.sizeOf(context).height * 0.58,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text(
                  'Caderno: ${notebook.title}\n'
                  '${selected.length} de ${notebook.pages.length} '
                  'página(s) selecionada(s)',
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: <Widget>[
                    TextButton.icon(
                      onPressed: () => setDialogState(() {
                        selected
                          ..clear()
                          ..addAll(availableIds);
                      }),
                      icon: const Icon(Icons.select_all),
                      label: const Text('Selecionar todas'),
                    ),
                    TextButton.icon(
                      onPressed: selected.isEmpty
                          ? null
                          : () => setDialogState(selected.clear),
                      icon: const Icon(Icons.deselect),
                      label: const Text('Limpar'),
                    ),
                  ],
                ),
                const Divider(),
                Expanded(
                  child: ListView.builder(
                    itemCount: notebook.pages.length,
                    itemBuilder: (BuildContext context, int index) {
                      final InkPageSummary page = notebook.pages[index];
                      final bool checked = selected.contains(page.id);
                      return CheckboxListTile(
                        value: checked,
                        controlAffinity: ListTileControlAffinity.leading,
                        title: Text(page.title),
                        subtitle: Text(
                          'Página ${index + 1} de ${notebook.pages.length}',
                        ),
                        onChanged: (bool? value) {
                          setDialogState(() {
                            if (value ?? false) {
                              selected.add(page.id);
                            } else {
                              selected.remove(page.id);
                            }
                          });
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancelar'),
            ),
            FilledButton.icon(
              onPressed: selected.isEmpty
                  ? null
                  : () => Navigator.pop(
                        context,
                        Set<String>.from(selected),
                      ),
              icon: const Icon(Icons.file_download_outlined),
              label: Text('Exportar ${selected.length} página(s)'),
            ),
          ],
        );
      },
    ),
  );
}

class _PdfFolderCard extends StatelessWidget {
  const _PdfFolderCard({
    required this.pdfCount,
    required this.pageCount,
    required this.onTap,
  });

  final int pdfCount;
  final int pageCount;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      elevation: 1,
      child: InkWell(
        onTap: onTap,
        child: LibraryCardLayout(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Expanded(
              child: ColoredBox(
                color: colors.tertiaryContainer,
                child: Stack(
                  children: <Widget>[
                    Positioned(
                      right: -18,
                      bottom: -12,
                      child: Icon(
                        Icons.folder,
                        size: 150,
                        color: colors.tertiary.withAlpha(45),
                      ),
                    ),
                    Center(
                      child: Icon(
                        Icons.folder_special_outlined,
                        size: 70,
                        color: colors.tertiary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    'PDFs',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '$pdfCount arquivo(s) · $pageCount página(s)',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PdfDocumentCard extends StatelessWidget {
  const _PdfDocumentCard({
    required this.storage,
    required this.group,
    required this.onTap,
    required this.onDelete,
  });

  final NotebookStorage storage;
  final _PdfGroup group;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final InkPageSummary firstPage = group.pages.first.summary;
    return Card(
      clipBehavior: Clip.antiAlias,
      elevation: 1,
      child: InkWell(
        onTap: onTap,
        child: LibraryCardLayout(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  _PagePreview(storage: storage, pageId: firstPage.id),
                  const Positioned(
                    left: 10,
                    top: 10,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Color(0xFFD32F2F),
                        borderRadius: BorderRadius.all(Radius.circular(6)),
                      ),
                      child: Padding(
                        padding:
                            EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        child: Text(
                          'PDF',
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          group.sourceName,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                        Text(
                          '${group.pages.length} página(s)',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  PopupMenuButton<String>(
                    tooltip: 'Opções do PDF',
                    onSelected: (String action) {
                      if (action == 'delete') onDelete();
                    },
                    itemBuilder: (BuildContext context) =>
                        const <PopupMenuEntry<String>>[
                      PopupMenuItem<String>(
                        value: 'delete',
                        child: ListTile(
                          leading: Icon(Icons.delete_outline),
                          title: Text('Excluir PDF'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

const String _rootFolderDestination = '__inksync_root__';

Future<String?> _chooseFolderDestination(
  BuildContext context,
  InkNotebook notebook, {
  required String? currentFolderId,
}) {
  return showDialog<String>(
    context: context,
    builder: (BuildContext context) => SimpleDialog(
      title: const Text('Mover página para'),
      children: <Widget>[
        if (currentFolderId != null)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, _rootFolderDestination),
            child: const ListTile(
              leading: Icon(Icons.home_outlined),
              title: Text('Páginas sem pasta'),
            ),
          ),
        ...notebook.folders
            .where((InkPageFolder folder) => folder.id != currentFolderId)
            .map(
              (InkPageFolder folder) => SimpleDialogOption(
                onPressed: () => Navigator.pop(context, folder.id),
                child: ListTile(
                  leading: const Icon(Icons.folder_outlined),
                  title: Text(folder.title),
                ),
              ),
            ),
      ],
    ),
  );
}

class _PageFolderCard extends StatelessWidget {
  const _PageFolderCard(
      {required this.group,
      required this.onTap,
      this.onDelete,
      required this.storage,
      required this.notebookId,
      required this.onAppearanceChanged});
  final _PageFolderGroup group;
  final VoidCallback? onTap, onDelete;
  final NotebookStorage storage;
  final String notebookId;
  final VoidCallback onAppearanceChanged;
  @override
  Widget build(BuildContext context) => Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
          onTap: onTap,
          child: LibraryCardLayout(children: [
            Expanded(
                child: LibraryCover(
                    storage: storage,
                    entityId: group.folder.id,
                    notebookId: notebookId,
                    fallback: Theme.of(context).colorScheme.primary,
                    onChanged: onAppearanceChanged,
                    child: const Center(
                        child: Icon(Icons.folder_rounded,
                            size: 64, color: Colors.white)))),
            Padding(
                padding: const EdgeInsets.fromLTRB(14, 8, 4, 8),
                child: Row(children: [
                  Expanded(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                        Text(group.folder.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleMedium),
                        Text('${group.pages.length} página(s)',
                            style: Theme.of(context).textTheme.bodySmall),
                      ])),
                  PopupMenuButton<String>(
                      tooltip: 'Opções da pasta ${group.folder.title}',
                      enabled: onDelete != null,
                      onSelected: (_) => onDelete?.call(),
                      itemBuilder: (_) => const [
                            PopupMenuItem(
                                value: 'delete', child: Text('Excluir pasta'))
                          ]),
                ])),
          ])));
}

Future<bool> _confirmDeleteFolder(BuildContext context, String title) =>
    _confirmDelete(context,
        title: 'Excluir pasta "$title"?',
        message: 'Somente a pasta será excluída. As páginas serão mantidas em '
            '“Páginas sem pasta”, neste caderno. A exclusão será sincronizada '
            'com seus outros dispositivos.');

class _PageOrganizerScreen extends StatefulWidget {
  const _PageOrganizerScreen({
    required this.storage,
    required this.notebookId,
    required this.scopeTitle,
    required this.pages,
    required this.onLocalChanged,
  });

  final NotebookStorage storage;
  final String notebookId;
  final String scopeTitle;
  final List<InkPageSummary> pages;
  final VoidCallback onLocalChanged;

  @override
  State<_PageOrganizerScreen> createState() => _PageOrganizerScreenState();
}

class _PageOrganizerScreenState extends State<_PageOrganizerScreen> {
  late List<InkPageSummary> _pages;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _pages = List<InkPageSummary>.of(widget.pages);
  }

  Future<void> _reorder(int oldIndex, int newIndex) async {
    if (_saving || oldIndex == newIndex) return;
    final List<InkPageSummary> before = List<InkPageSummary>.of(_pages);
    setState(() {
      final InkPageSummary moved = _pages.removeAt(oldIndex);
      _pages.insert(newIndex, moved);
      _saving = true;
    });
    try {
      await widget.storage.reorderPages(
        widget.notebookId,
        _pages.map((InkPageSummary page) => page.id).toList(),
      );
      widget.onLocalChanged();
    } catch (_) {
      if (!mounted) return;
      setState(() => _pages = before);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Não foi possível salvar a nova ordem.'),
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope<Object?>(
      canPop: !_saving,
      child: Scaffold(
        appBar: AppBar(
          title: Text('Organizar · ${widget.scopeTitle}'),
          actions: <Widget>[
            if (_saving)
              const Padding(
                padding: EdgeInsets.all(16),
                child: SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
          ],
        ),
        body: Column(
          children: <Widget>[
            Material(
              color: Theme.of(context).colorScheme.secondaryContainer,
              child: const ListTile(
                leading: Icon(Icons.drag_indicator),
                title: Text('Arraste pelo ícone para mudar a ordem'),
                subtitle: Text(
                  'A nova ordem será usada na rolagem contínua e sincronizada.',
                ),
              ),
            ),
            Expanded(
              child: ReorderableListView.builder(
                buildDefaultDragHandles: false,
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
                itemCount: _pages.length,
                onReorderItem: _reorder,
                proxyDecorator: (
                  Widget child,
                  int index,
                  Animation<double> animation,
                ) =>
                    AnimatedBuilder(
                  animation: animation,
                  builder: (BuildContext context, Widget? animatedChild) =>
                      Material(
                    elevation: 8 * animation.value,
                    borderRadius: BorderRadius.circular(14),
                    clipBehavior: Clip.antiAlias,
                    child: animatedChild,
                  ),
                  child: child,
                ),
                itemBuilder: (BuildContext context, int index) {
                  final InkPageSummary page = _pages[index];
                  return Padding(
                    key: ValueKey<String>('organizer-${page.id}'),
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Card(
                      margin: EdgeInsets.zero,
                      clipBehavior: Clip.antiAlias,
                      child: SizedBox(
                        height: 154,
                        child: Row(
                          children: <Widget>[
                            SizedBox(
                              width: 112,
                              child: _PagePreview(
                                storage: widget.storage,
                                pageId: page.id,
                              ),
                            ),
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.all(16),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: <Widget>[
                                    Text(
                                      '${index + 1}',
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelLarge
                                          ?.copyWith(
                                            color: Theme.of(context)
                                                .colorScheme
                                                .primary,
                                          ),
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      page.title,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleMedium,
                                    ),
                                    const SizedBox(height: 5),
                                    Text(
                                      'Atualizada em ${_shortDate(page.updatedAt)}',
                                      style:
                                          Theme.of(context).textTheme.bodySmall,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            ReorderableDragStartListener(
                              index: index,
                              enabled: !_saving,
                              child: const Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: 20,
                                  vertical: 54,
                                ),
                                child: Icon(Icons.drag_handle, size: 30),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PageCard extends StatelessWidget {
  const _PageCard({
    required this.storage,
    required this.notebookId,
    required this.onBookmarkChanged,
    required this.page,
    required this.selected,
    required this.selectionMode,
    required this.onTap,
    required this.onLongPress,
    required this.onRename,
    required this.onDuplicate,
    required this.onDelete,
    this.onMove,
  });

  final NotebookStorage storage;
  final String notebookId;
  final VoidCallback onBookmarkChanged;
  final InkPageSummary page;
  final bool selected;
  final bool selectionMode;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onRename;
  final VoidCallback onDuplicate;
  final VoidCallback onDelete;
  final VoidCallback? onMove;

  @override
  Widget build(BuildContext context) {
    return Card(
      clipBehavior: Clip.antiAlias,
      elevation: selected ? 4 : 1,
      shape: selected
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(
                color: Theme.of(context).colorScheme.primary,
                width: 3,
              ),
            )
          : null,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            LibraryCardLayout(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Expanded(
                  child: _PagePreview(
                    key: ValueKey<String>(page.id),
                    storage: storage,
                    pageId: page.id,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              page.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                            Text(
                              _shortDate(page.updatedAt),
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      if (selectionMode)
                        const SizedBox(width: 48)
                      else ...<Widget>[
                        PageBookmarkButton(
                          storage: storage,
                          notebookId: notebookId,
                          pageId: page.id,
                          onChanged: onBookmarkChanged,
                        ),
                        PopupMenuButton<String>(
                          tooltip: 'Opções da página',
                          onSelected: (String action) {
                            if (action == 'rename') onRename();
                            if (action == 'duplicate') onDuplicate();
                            if (action == 'move') onMove?.call();
                            if (action == 'delete') onDelete();
                          },
                          itemBuilder: (BuildContext context) =>
                              <PopupMenuEntry<String>>[
                            const PopupMenuItem<String>(
                              value: 'rename',
                              child: ListTile(
                                leading: Icon(Icons.edit_outlined),
                                title: Text('Renomear'),
                              ),
                            ),
                            const PopupMenuItem<String>(
                              value: 'duplicate',
                              child: ListTile(
                                leading: Icon(Icons.copy_outlined),
                                title: Text('Duplicar'),
                              ),
                            ),
                            if (onMove != null)
                              const PopupMenuItem<String>(
                                value: 'move',
                                child: ListTile(
                                  leading: Icon(Icons.drive_file_move_outline),
                                  title: Text('Mover para pasta'),
                                ),
                              ),
                            const PopupMenuItem<String>(
                              value: 'delete',
                              child: ListTile(
                                leading: Icon(Icons.delete_outline),
                                title: Text('Excluir'),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            if (selected)
              Positioned(
                right: 10,
                top: 10,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.primary,
                    shape: BoxShape.circle,
                  ),
                  child: const Padding(
                    padding: EdgeInsets.all(5),
                    child: Icon(Icons.check, color: Colors.white, size: 20),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _PagePreview extends StatefulWidget {
  const _PagePreview({required this.storage, required this.pageId, super.key});

  final NotebookStorage storage;
  final String pageId;

  @override
  State<_PagePreview> createState() => _PagePreviewState();
}

class _PagePreviewState extends State<_PagePreview> {
  late Future<InkDocument> _document;
  late VoidCallback _stopWatching;
  InkDocument? _displayed;
  final Map<String, Future<File?>> _images = <String, Future<File?>>{};

  @override
  void initState() {
    super.initState();
    _watchPage();
    widget.storage.assetChanges.addListener(_reloadAssets);
  }

  @override
  void didUpdateWidget(covariant _PagePreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.storage != widget.storage) {
      oldWidget.storage.assetChanges.removeListener(_reloadAssets);
      widget.storage.assetChanges.addListener(_reloadAssets);
    }
    if (oldWidget.pageId != widget.pageId ||
        oldWidget.storage != widget.storage) {
      _stopWatching();
      _watchPage();
      _images.clear();
    }
  }

  void _reloadAssets() => setState(_images.clear);

  void _watchPage() {
    _displayed = null;
    _document = widget.storage.loadPage(widget.pageId);
    _stopWatching = widget.storage.observePageWrites(widget.pageId, (document) {
      final previous = _displayed;
      if (previous != null &&
          previous.updatedAt == document.updatedAt &&
          previous.hasSameContent(document)) {
        return;
      }
      setState(() {
        _displayed = document;
        _document = Future.value(document);
      });
    });
  }

  @override
  void dispose() {
    _stopWatching();
    widget.storage.assetChanges.removeListener(_reloadAssets);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: const Color(0xFFE9E7EC),
      child: FutureBuilder<InkDocument>(
        key: ValueKey(widget.pageId),
        future: _document,
        builder: (BuildContext context, AsyncSnapshot<InkDocument> snapshot) {
          if (!snapshot.hasData) {
            return const Center(
              child: Icon(Icons.description_outlined, color: Color(0xFFAAA4B2)),
            );
          }
          final InkDocument document = snapshot.data!;
          if (snapshot.connectionState == ConnectionState.done) {
            _displayed = document;
          }
          return FittedBox(
            fit: BoxFit.contain,
            child: SizedBox.fromSize(
              size: document.canvasSize(),
              child: ClipRect(
                child: Stack(
                  fit: StackFit.expand,
                  children: <Widget>[
                    if (document.pdfBackground != null)
                      PdfPageBackgroundView(
                        storage: widget.storage,
                        background: document.pdfBackground!,
                        maximumDpi: 110,
                      ),
                    CustomPaint(
                      painter: _PagePreviewPainter(document, background: true),
                    ),
                    for (final InkImageBlock block in document.imageBlocks)
                      Positioned(
                        left: block.dx,
                        top: block.dy,
                        width: block.width,
                        height: block.height,
                        child: Transform.rotate(
                          angle: block.rotation,
                          child: FutureBuilder<File?>(
                            future: _images.putIfAbsent(
                              block.assetId,
                              () =>
                                  widget.storage.findImageAsset(block.assetId),
                            ),
                            builder: (context, image) => image.data == null
                                ? const Center(
                                    child: Icon(Icons.image_outlined))
                                : Image.file(
                                    image.data!,
                                    fit: BoxFit.fill,
                                    cacheWidth: 400,
                                    errorBuilder: (_, __, ___) => const Center(
                                      child: Icon(Icons.broken_image_outlined),
                                    ),
                                  ),
                          ),
                        ),
                      ),
                    CustomPaint(painter: _PagePreviewPainter(document)),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _PagePreviewPainter extends CustomPainter {
  const _PagePreviewPainter(this.document, {this.background = false});

  final InkDocument document;
  final bool background;

  @override
  void paint(Canvas canvas, Size size) {
    final Size pageSize = document.canvasSize();
    final double scale = (size.width / pageSize.width)
        .clamp(0, size.height / pageSize.height)
        .toDouble();
    final Offset origin = Offset(
      (size.width - pageSize.width * scale) / 2,
      (size.height - pageSize.height * scale) / 2,
    );
    canvas.save();
    canvas.translate(origin.dx, origin.dy);
    canvas.scale(scale, scale);
    InkCanvasPainter(
      strokes: document.strokes
          .where((InkStroke stroke) => stroke.zIndex == (background ? -1 : 0))
          .toList(),
      laserStrokes: const <InkStroke>[],
      draftPoints: const <InkPoint>[],
      draftColor: Colors.transparent,
      draftWidth: 0,
      paperStyle: document.paperStyle,
      paperColor: document.paperColor,
      paper: document.paper,
      paintPaper: background && document.pdfBackground == null,
    ).paint(canvas, pageSize);
    if (background) {
      canvas.restore();
      return;
    }
    for (final InkTextBlock block in document.textBlocks) {
      final bool alignedToPaper = document.pdfBackground == null &&
          paperAlignsTypedText(document.paperStyle);
      final double lineHeight = inkTypedTextLineHeight(
          alignedToPaper, block.fontSize,
          paper: document.paper);
      final TextPainter textPainter = TextPainter(
        text: TextSpan(
          text: block.text,
          style: TextStyle(
            color: block.color,
            fontSize: block.fontSize,
            height: lineHeight,
            fontFamily: block.fontFamily,
            fontWeight: block.bold ? FontWeight.bold : FontWeight.normal,
            fontStyle: block.italic ? FontStyle.italic : FontStyle.normal,
          ),
        ),
        textDirection: TextDirection.ltr,
        textAlign: block.textAlign,
        maxLines: 40,
        ellipsis: '…',
      )..layout(maxWidth: block.width);
      final Rect textBounds = Rect.fromLTWH(
        block.dx,
        block.dy,
        block.width,
        math.max(
          alignedToPaper ? document.paper.spacing : 48,
          textPainter.height,
        ),
      );
      if (block.backgroundColor case final Color background) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(textBounds, const Radius.circular(5)),
          Paint()..color = background,
        );
      }
      if (block.hasBorder) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(textBounds, const Radius.circular(5)),
          Paint()
            ..color = block.color.withAlpha(180)
            ..strokeWidth = 2
            ..style = PaintingStyle.stroke,
        );
      }
      textPainter.paint(canvas, Offset(block.dx, block.dy));
      textPainter.dispose();
    }
    InkCanvasPainter(
      strokes: document.strokes
          .where((InkStroke stroke) => stroke.zIndex == 1)
          .toList(),
      draftPoints: const <InkPoint>[],
      draftColor: Colors.transparent,
      draftWidth: 0,
      paintPaper: false,
    ).paint(canvas, pageSize);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _PagePreviewPainter oldDelegate) =>
      oldDelegate.document != document || oldDelegate.background != background;
}

class _EmptyView extends StatelessWidget {
  const _EmptyView({
    required this.icon,
    required this.title,
    required this.message,
  });

  final IconData icon;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(icon, size: 64, color: Theme.of(context).colorScheme.primary),
            const SizedBox(height: 16),
            Text(title, style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 8),
            Text(message, textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const Icon(Icons.error_outline, size: 52),
          const SizedBox(height: 12),
          Text(message),
          const SizedBox(height: 12),
          FilledButton.tonal(
              onPressed: onRetry, child: const Text('Tentar novamente')),
        ],
      ),
    );
  }
}

Future<List<int>?> _showPdfPageSelectionDialog(
  BuildContext context,
  NotebookStorage storage,
  PdfPageSelectionRequest request,
) async {
  final Set<int> selected =
      request.pages.map((PdfPageBackground page) => page.pageNumber).toSet();
  return showDialog<List<int>>(
    context: context,
    barrierDismissible: false,
    builder: (BuildContext context) => StatefulBuilder(
      builder: (BuildContext context, StateSetter setDialogState) {
        return AlertDialog(
          title: const Text('Escolha as páginas'),
          content: SizedBox(
            width: 520,
            height: 480,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text(
                  request.sourceName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 4),
                Text(
                  '${selected.length} de ${request.pageCount} selecionada(s)',
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  children: <Widget>[
                    TextButton.icon(
                      onPressed: () => setDialogState(() {
                        selected
                          ..clear()
                          ..addAll(
                            request.pages.map(
                              (PdfPageBackground page) => page.pageNumber,
                            ),
                          );
                      }),
                      icon: const Icon(Icons.select_all),
                      label: const Text('Todas'),
                    ),
                    TextButton.icon(
                      onPressed: () => setDialogState(() => selected.clear()),
                      icon: const Icon(Icons.deselect),
                      label: const Text('Nenhuma'),
                    ),
                  ],
                ),
                const Divider(),
                Expanded(
                  child: GridView.builder(
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 150,
                      childAspectRatio: 0.7,
                      crossAxisSpacing: 8,
                      mainAxisSpacing: 8,
                    ),
                    itemCount: request.pageCount,
                    itemBuilder: (BuildContext context, int index) {
                      final PdfPageBackground background = request.pages[index];
                      final int pageNumber = background.pageNumber;
                      final bool isSelected = selected.contains(pageNumber);
                      return Card(
                        clipBehavior: Clip.antiAlias,
                        margin: EdgeInsets.zero,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                          side: BorderSide(
                            color: isSelected
                                ? Theme.of(context).colorScheme.primary
                                : Theme.of(context).colorScheme.outlineVariant,
                            width: isSelected ? 3 : 1,
                          ),
                        ),
                        child: InkWell(
                          onTap: () => setDialogState(() {
                            if (!selected.add(pageNumber)) {
                              selected.remove(pageNumber);
                            }
                          }),
                          child: Stack(
                            fit: StackFit.expand,
                            children: <Widget>[
                              PdfPageBackgroundView(
                                storage: storage,
                                background: background,
                                maximumDpi: 90,
                              ),
                              Positioned(
                                left: 0,
                                right: 0,
                                bottom: 0,
                                child: ColoredBox(
                                  color: Colors.black.withAlpha(160),
                                  child: Padding(
                                    padding:
                                        const EdgeInsets.symmetric(vertical: 4),
                                    child: Text(
                                      'Página $pageNumber',
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              if (isSelected)
                                Positioned(
                                  right: 6,
                                  top: 6,
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      color:
                                          Theme.of(context).colorScheme.primary,
                                      shape: BoxShape.circle,
                                    ),
                                    child: const Padding(
                                      padding: EdgeInsets.all(4),
                                      child: Icon(
                                        Icons.check,
                                        color: Colors.white,
                                        size: 18,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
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
              onPressed: selected.isEmpty
                  ? null
                  : () {
                      final List<int> result = selected.toList()..sort();
                      Navigator.pop(context, result);
                    },
              child: const Text('Importar'),
            ),
          ],
        );
      },
    ),
  );
}

Future<String?> _promptTitle(
  BuildContext context, {
  required String dialogTitle,
  required String hintText,
  String initialValue = '',
}) {
  return showDialog<String>(
    context: context,
    builder: (BuildContext context) => _TitlePromptDialog(
      dialogTitle: dialogTitle,
      hintText: hintText,
      initialValue: initialValue,
    ),
  );
}

class _TitlePromptDialog extends StatefulWidget {
  const _TitlePromptDialog({
    required this.dialogTitle,
    required this.hintText,
    required this.initialValue,
  });

  final String dialogTitle;
  final String hintText;
  final String initialValue;

  @override
  State<_TitlePromptDialog> createState() => _TitlePromptDialogState();
}

class _TitlePromptDialogState extends State<_TitlePromptDialog> {
  late final TextEditingController _controller;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue);
    _controller.selection =
        TextSelection.collapsed(offset: widget.initialValue.length);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    if (_closing) return;
    final String value = _controller.text.trim();
    if (value.isEmpty) return;
    _closing = true;
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.dialogTitle),
      content: TextField(
        controller: _controller,
        autofocus: true,
        textInputAction: TextInputAction.done,
        decoration: InputDecoration(labelText: widget.hintText),
        onSubmitted: (_) => _submit(),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('Salvar'),
        ),
      ],
    );
  }
}

Future<bool> _confirmDelete(
  BuildContext context, {
  required String title,
  required String message,
}) async {
  return await showDialog<bool>(
        context: context,
        builder: (BuildContext context) => AlertDialog(
          title: Text(title),
          content: Text(message),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Excluir'),
            ),
          ],
        ),
      ) ??
      false;
}

String _shortDate(DateTime value) {
  final DateTime local = value.toLocal();
  String twoDigits(int number) => number.toString().padLeft(2, '0');
  return '${twoDigits(local.day)}/${twoDigits(local.month)}/${local.year}';
}
