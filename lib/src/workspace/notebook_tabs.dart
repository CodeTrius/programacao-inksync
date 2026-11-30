import 'dart:async';
import 'package:flutter/material.dart';
import '../model/notebook_library.dart';
import '../storage/notebook_storage.dart';
import '../sync/back4app_sync_service.dart';
import '../editor/android_writing_mode.dart';

class NotebookTarget {
  const NotebookTarget(this.notebookId, this.title,
      {this.pageId, this.folderId});
  final String notebookId, title;
  final String? pageId, folderId;
  String get key => '$notebookId:${pageId ?? folderId ?? "root"}';
  Map<String, Object?> toJson() => {
        'notebookId': notebookId,
        'title': title,
        'pageId': pageId,
        'folderId': folderId
      };
}

Future<List<NotebookTarget>> restoredNotebookTargets(
    NotebookStorage storage, String sessionKey) async {
  try {
    final saved = await storage.loadDeviceState(sessionKey);
    final library = await storage.loadLibrary();
    final result = <NotebookTarget>[];
    for (final raw in (saved['tabs'] as List? ?? const []).take(8)) {
      if (raw is! Map) continue;
      final n =
          library.notebooks.where((n) => n.id == raw['notebookId']).firstOrNull;
      if (n == null) continue;
      final p = n.pages.where((p) => p.id == raw['pageId']).firstOrNull;
      final folder =
          n.folders.where((f) => f.id == raw['folderId']).firstOrNull;
      final t = NotebookTarget(
          n.id, p == null ? n.title : '${n.title} / ${p.title}',
          pageId: p?.id, folderId: folder?.id);
      if (!result.any((old) => old.key == t.key)) result.add(t);
    }
    return result;
  } catch (_) {
    return [];
  }
}

Future<NotebookTarget?> chooseNotebookTarget(
    BuildContext context, NotebookStorage storage,
    {bool pagesOnly = false,
    bool notebooksOnly = false,
    String title = 'Abrir em uma aba'}) async {
  final library = await storage.loadLibrary();
  if (!context.mounted) return null;
  return showDialog<NotebookTarget>(
      context: context,
      builder: (_) => _TargetDialog(
          library: library,
          pagesOnly: pagesOnly,
          notebooksOnly: notebooksOnly,
          title: title));
}

class _TargetDialog extends StatefulWidget {
  const _TargetDialog(
      {required this.library,
      required this.pagesOnly,
      required this.notebooksOnly,
      required this.title});
  final InkLibrary library;
  final bool pagesOnly;
  final bool notebooksOnly;
  final String title;
  @override
  State<_TargetDialog> createState() => _TargetDialogState();
}

class _TargetDialogState extends State<_TargetDialog> {
  String query = '';
  @override
  Widget build(BuildContext context) {
    final targets = <NotebookTarget>[
      for (final n in widget.library.notebooks) ...[
        if (!widget.pagesOnly) NotebookTarget(n.id, n.title),
        if (!widget.notebooksOnly)
          for (final p in n.pages)
            NotebookTarget(n.id, '${n.title} / ${p.title}', pageId: p.id),
      ],
    ]
        .where((t) => t.title.toLowerCase().contains(query.toLowerCase()))
        .toList();
    return AlertDialog(
        title: Text(widget.title),
        content: SizedBox(
            width: 520,
            height: 420,
            child: Column(children: [
              TextField(
                  decoration: const InputDecoration(
                      labelText: 'Buscar caderno ou página'),
                  onChanged: (v) => setState(() => query = v)),
              Expanded(
                  child: ListView.builder(
                      itemCount: targets.length,
                      itemBuilder: (_, index) {
                        final t = targets[index];
                        return ListTile(
                            leading: Icon(t.pageId == null
                                ? Icons.book_outlined
                                : Icons.description_outlined),
                            title: Text(t.title),
                            onTap: () => Navigator.pop(context, t));
                      })),
            ])),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancelar'))
        ]);
  }
}

class WorkspaceTabSession {
  NotebookTarget? location;
  VoidCallback? onLocationChanged;
  void visit(NotebookTarget target) {
    if (location?.key == target.key) return;
    location = target;
    onLocationChanged?.call();
  }

  final Map<Object, Future<bool> Function()> guards = {};
  final Map<Object, Future<void> Function()> refreshers = {};
  bool active = true;
  void register(Object owner, Future<bool> Function() save,
      {Future<void> Function()? refresh}) {
    guards[owner] = save;
    if (refresh != null) refreshers[owner] = refresh;
  }

  void unregister(Object owner) {
    guards.remove(owner);
    refreshers.remove(owner);
  }

  Future<bool> save() async {
    for (final guard in List.of(guards.values)) {
      if (!await guard()) return false;
    }
    return true;
  }

  Future<void> refresh() async {
    for (final refresh in List.of(refreshers.values)) {
      await refresh();
    }
  }
}

class WorkspaceTabScope extends InheritedWidget {
  const WorkspaceTabScope(
      {required this.session,
      required this.open,
      required this.active,
      required super.child,
      super.key});
  final WorkspaceTabSession session;
  final Future<void> Function(NotebookTarget target) open;
  final bool active;
  static WorkspaceTabScope? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<WorkspaceTabScope>();
  static bool isActive(BuildContext context) =>
      context.getInheritedWidgetOfExactType<WorkspaceTabScope>()?.active ??
      true;
  @override
  bool updateShouldNotify(WorkspaceTabScope oldWidget) =>
      active != oldWidget.active;
}

typedef NotebookTabBuilder = Widget Function(
    NotebookTarget target, Future<SyncOutcome?> Function() sync);

class NotebookTabsController {
  _NotebookTabsScreenState? _state;
  Future<bool> prepare() async {
    final state = _state;
    if (state == null ||
        !state.mounted ||
        state.busy ||
        ModalRoute.of(state.context)?.isCurrent != true) {
      return false;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    return state.tabs[state.selected].session.save();
  }

  Future<bool> open(NotebookTarget target) async {
    final state = _state;
    if (state == null || !await prepare()) return false;
    await state._open(target);
    return state.mounted &&
        (state.tabs[state.selected].session.location ??
                    state.tabs[state.selected].target)
                .key ==
            target.key;
  }
}

class NotebookTabsScreen extends StatefulWidget {
  const NotebookTabsScreen(
      {required this.storage,
      required this.initialTarget,
      required this.builder,
      required this.onAutoSync,
      this.restoredTargets = const [],
      this.initialSelected = 0,
      this.sessionKey = 'workspace',
      this.controller,
      super.key});
  final NotebookStorage storage;
  final List<NotebookTarget> restoredTargets;
  final int initialSelected;
  final String sessionKey;
  final NotebookTabsController? controller;
  final NotebookTarget initialTarget;
  final NotebookTabBuilder builder;
  final Future<SyncOutcome?> Function() onAutoSync;
  @override
  State<NotebookTabsScreen> createState() => _NotebookTabsScreenState();
}

class _Tab {
  _Tab(this.target);
  final NotebookTarget target;
  final navigator = GlobalKey<NavigatorState>();
  final session = WorkspaceTabSession();
  late final observer = _TabNavigationObserver(session, target);
}

class _TabNavigationObserver extends NavigatorObserver {
  _TabNavigationObserver(this.session, this.initial);
  final WorkspaceTabSession session;
  final NotebookTarget initial;
  final Map<Route<dynamic>, NotebookTarget> previous = {};
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    previous[route] =
        session.location ?? NotebookTarget(initial.notebookId, initial.title);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    final target = previous.remove(route);
    if (previousRoute != null && target != null) session.visit(target);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final target = previous.remove(oldRoute);
    if (newRoute != null && target != null) previous[newRoute] = target;
  }
}

class _NotebookTabsScreenState extends State<NotebookTabsScreen> {
  late final List<_Tab> tabs = (widget.restoredTargets.isEmpty
          ? [widget.initialTarget]
          : widget.restoredTargets)
      .map(_Tab.new)
      .toList();
  int selected = 0;
  bool busy = false, allowPop = false;
  bool _leaving = false;
  @override
  void initState() {
    super.initState();
    widget.controller?._state = this;
    selected = widget.initialSelected.clamp(0, tabs.length - 1);
    for (final tab in tabs) {
      _attach(tab);
    }
    unawaited(_persist());
  }

  @override
  void dispose() {
    if (widget.controller?._state == this) widget.controller?._state = null;
    super.dispose();
  }

  void _attach(_Tab tab) {
    tab.session.active = identical(tab, tabs[selected]);
    tab.session.onLocationChanged = () {
      unawaited(_persist());
    };
  }

  Future<void> _persist() async {
    if (_leaving) return;
    try {
      await widget.storage.saveDeviceState(widget.sessionKey, {
        'tabs':
            tabs.map((t) => (t.session.location ?? t.target).toJson()).toList(),
        'selected': selected,
        'selectedKey':
            (tabs[selected].session.location ?? tabs[selected].target).key,
      });
    } catch (_) {/* A failed preference write does not block note saves. */}
  }

  Future<void> _leave() async {
    _leaving = true;
    try {
      await widget.storage.saveDeviceState(widget.sessionKey, {});
    } catch (_) {
      _leaving = false;
      rethrow;
    }
    if (mounted) {
      setState(() => allowPop = true);
      Navigator.of(context).pop();
    }
  }

  void _error() {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text(
              'Aguarde a caneta/sincronização ou tente salvar novamente antes de sair.')));
    }
  }

  Future<void> _change(Future<void> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      FocusManager.instance.primaryFocus?.unfocus();
      if (!await tabs[selected].session.save()) {
        _error();
        return;
      }
      if (mounted) await action();
      unawaited(_persist());
    } catch (_) {
      _error();
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _select(int index) => _change(() async {
        if (index == selected) return;
        tabs[selected].session.active = false;
        tabs[index].session.active = true;
        setState(() => selected = index);
        await tabs[index].session.refresh();
      });

  Future<void> _open(NotebookTarget target) => _change(() async {
        final int found = tabs.indexWhere(
            (t) => (t.session.location ?? t.target).key == target.key);
        if (found == selected) return;
        if (found < 0 && tabs.length >= 8) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content:
                  Text('Feche uma aba antes de abrir outra (limite de 8).')));
          return;
        }
        tabs[selected].session.active = false;
        if (found < 0) {
          tabs.add(_Tab(target));
          _attach(tabs.last);
        }
        setState(() => selected = found < 0 ? tabs.length - 1 : found);
        tabs[selected].session.active = true;
        if (found >= 0) await tabs[selected].session.refresh();
      });

  Future<void> _back() async {
    if (await tabs[selected].navigator.currentState!.maybePop()) return;
    await _change(() async {
      await _leave();
    });
  }

  Future<void> _close(int index) async {
    if (index != selected) {
      await _select(index);
      if (index != selected) return;
    }
    await _change(() async {
      if (tabs.length == 1) {
        await _leave();
        return;
      }
      tabs.removeAt(index);
      setState(() => selected = index.clamp(0, tabs.length - 1));
      tabs[selected].session.active = true;
      await tabs[selected].session.refresh();
    });
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: allowPop,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _back();
        },
        child: Scaffold(
            body: SafeArea(
                bottom: false,
                child: Column(children: [
                  WritingModeTabsHeader(
                      child: Material(
                          color:
                              Theme.of(context).colorScheme.surfaceContainerLow,
                          child: SizedBox(
                              height: 48,
                              child: Row(children: [
                                IconButton(
                                    tooltip: 'Voltar',
                                    onPressed: busy ? null : _back,
                                    icon: const Icon(Icons.arrow_back)),
                                Expanded(
                                    child: ListView(
                                        scrollDirection: Axis.horizontal,
                                        children: [
                                      for (int i = 0; i < tabs.length; i++)
                                        Padding(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 3),
                                            child: InputChip(
                                                selected: i == selected,
                                                label: ConstrainedBox(
                                                    constraints:
                                                        const BoxConstraints(
                                                            maxWidth: 180),
                                                    child: Text(
                                                        tabs[i].target.title,
                                                        overflow: TextOverflow
                                                            .ellipsis)),
                                                onPressed: busy
                                                    ? null
                                                    : () => _select(i),
                                                onDeleted: busy
                                                    ? null
                                                    : () => _close(i),
                                                deleteButtonTooltipMessage:
                                                    'Fechar aba')),
                                    ])),
                                IconButton(
                                    tooltip: 'Nova aba',
                                    onPressed: busy
                                        ? null
                                        : () async {
                                            final target =
                                                await chooseNotebookTarget(
                                                    context, widget.storage);
                                            if (target != null && mounted) {
                                              await _open(target);
                                            }
                                          },
                                    icon: const Icon(Icons.add)),
                              ])))),
                  Expanded(
                      child: AbsorbPointer(
                          absorbing: busy,
                          child: IndexedStack(index: selected, children: [
                            for (final tab in tabs)
                              WorkspaceTabScope(
                                  key: ValueKey(tab.target.key),
                                  session: tab.session,
                                  active:
                                      !busy && identical(tab, tabs[selected]),
                                  open: _open,
                                  child: TickerMode(
                                      enabled: identical(tab, tabs[selected]),
                                      child: Navigator(
                                        key: tab.navigator,
                                        observers: [tab.observer],
                                        onGenerateRoute: (_) =>
                                            MaterialPageRoute<void>(
                                                builder: (_) => widget.builder(
                                                    tab.target,
                                                    () async => !busy &&
                                                            tab.session.active
                                                        ? widget.onAutoSync()
                                                        : null)),
                                      ))),
                          ]))),
                ]))),
      );
}
