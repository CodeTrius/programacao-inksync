import 'package:flutter/material.dart';
import '../model/notebook_library.dart';
import '../model/workspace_record.dart';
import '../storage/notebook_storage.dart';
import 'notebook_tabs.dart';
import 'review_schedule.dart';
import 'study_access.dart';

DateTime studyDay(DateTime time) {
  final local = time.toLocal();
  return DateTime(local.year, local.month, local.day);
}

class StudyCalendarEntry {
  const StudyCalendarEntry(
      this.card, this.when, this.completed, this.pageTitle, this.notebookId);
  final WorkspaceRecord card;
  final DateTime when;
  final bool completed;
  final String pageTitle;
  final String notebookId;
}

List<StudyCalendarEntry> studyCalendarEntries(
    InkLibrary library, List<WorkspaceRecord> records, DateTime now) {
  final pages = {
    for (final n in library.notebooks)
      for (final p in n.pages)
        p.id: (title: '${n.title} · ${p.title}', notebookId: n.id)
  };
  final result = <StudyCalendarEntry>[];
  for (final card in records.where(
      (r) => !r.deleted && r.kind == 'review' && pages.containsKey(r.pageId))) {
    final progress = ReviewSchedule.progressFor(card, records);
    result.add(StudyCalendarEntry(
        card,
        progress == null
            ? now.toLocal()
            : ReviewSchedule.dueAt(progress).toLocal(),
        false,
        pages[card.pageId]!.title,
        pages[card.pageId]!.notebookId));
    final events = records.where((r) =>
        !r.deleted && r.kind == 'review-event' && r.data['cardId'] == card.id);
    final times = <String>{};
    for (final event in events) {
      final time = DateTime.tryParse(event.data['reviewedAt'] as String? ?? '');
      if (time != null && times.add(time.toUtc().toIso8601String())) {
        result.add(StudyCalendarEntry(card, time.toLocal(), true,
            pages[card.pageId]!.title, pages[card.pageId]!.notebookId));
      }
    }
    // Older installations recorded only the latest review, not its full history.
    final latest =
        DateTime.tryParse(progress?.data['reviewedAt'] as String? ?? '');
    if (latest != null && times.add(latest.toUtc().toIso8601String())) {
      result.add(StudyCalendarEntry(card, latest.toLocal(), true,
          pages[card.pageId]!.title, pages[card.pageId]!.notebookId));
    }
  }
  return result..sort((a, b) => a.when.compareTo(b.when));
}

class StudyCalendarScreen extends StatefulWidget {
  const StudyCalendarScreen({required this.storage, this.now, super.key});
  final NotebookStorage storage;
  final DateTime? now;
  @override
  State<StudyCalendarScreen> createState() => _StudyCalendarScreenState();
}

class _StudyCalendarScreenState extends State<StudyCalendarScreen> {
  late DateTime selected = studyDay(widget.now ?? DateTime.now());
  late DateTime month = DateTime(selected.year, selected.month);
  bool weekly = false, loading = true;
  List<StudyCalendarEntry> entries = [];
  String? error;
  int generation = 0;
  @override
  void initState() {
    super.initState();
    widget.storage.resourceChanges.addListener(load);
    load();
  }

  @override
  void dispose() {
    widget.storage.resourceChanges.removeListener(load);
    super.dispose();
  }

  Future<void> load() async {
    final current = ++generation;
    try {
      final library = await widget.storage.loadLibrary();
      final records = await widget.storage.loadResources();
      if (!mounted || current != generation) return;
      setState(() {
        entries = studyCalendarEntries(
            library, records, widget.now ?? DateTime.now());
        loading = false;
        error = null;
      });
    } catch (_) {
      if (mounted && current == generation) {
        setState(() {
          loading = false;
          error = 'Não foi possível carregar as revisões.';
        });
      }
    }
  }

  void shift(int direction) => setState(() {
        if (weekly) {
          selected = DateTime(
              selected.year, selected.month, selected.day + direction * 7);
          month = DateTime(selected.year, selected.month);
        } else {
          month = DateTime(month.year, month.month + direction);
          selected = month;
        }
      });
  String dateLabel(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
  @override
  Widget build(BuildContext context) {
    final anchor = weekly ? selected : month;
    final start =
        DateTime(anchor.year, anchor.month, anchor.day - (anchor.weekday - 1));
    final now = widget.now ?? DateTime.now();
    final today = studyDay(now);
    final scheduled =
        entries.where((e) => studyDay(e.when) == selected).toList();
    final overdue = entries
        .where((e) => !e.completed && studyDay(e.when).isBefore(today))
        .toList();
    final visible = [...scheduled, if (selected == today) ...overdue];
    return Scaffold(
        appBar: AppBar(title: const Text('Calendário de estudos'), actions: [
          if (StudyAccess.supported)
            IconButton(
                tooltip: 'Lembretes de revisão',
                icon: const Icon(Icons.notifications_outlined),
                onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                        builder: (_) =>
                            ReviewRemindersScreen(storage: widget.storage)))),
          IconButton(
              tooltip: 'Atualizar calendário',
              onPressed: load,
              icon: const Icon(Icons.refresh))
        ]),
        body: Column(children: [
          if (loading) const LinearProgressIndicator(),
          if (error != null) Text(error!),
          Padding(
              padding: const EdgeInsets.all(8),
              child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    IconButton(
                        tooltip: 'Período anterior',
                        onPressed: () => shift(-1),
                        icon: const Icon(Icons.chevron_left)),
                    Text(
                        '${month.month.toString().padLeft(2, '0')}/${month.year}',
                        style: const TextStyle(fontSize: 20)),
                    IconButton(
                        tooltip: 'Próximo período',
                        onPressed: () => shift(1),
                        icon: const Icon(Icons.chevron_right)),
                    TextButton(
                        onPressed: () => setState(() {
                              selected = today;
                              month = DateTime(today.year, today.month);
                            }),
                        child: const Text('Hoje')),
                    SegmentedButton<bool>(
                        segments: const [
                          ButtonSegment(value: false, label: Text('Mês')),
                          ButtonSegment(value: true, label: Text('Semana'))
                        ],
                        selected: {
                          weekly
                        },
                        onSelectionChanged: (v) => setState(() {
                              weekly = v.single;
                              month = DateTime(selected.year, selected.month);
                            })),
                  ])),
          const Text(
              'Azul: agendadas · Verde: concluídas · Pendências anteriores aparecem em Hoje'),
          Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(children: [
                for (final name in [
                  'Seg',
                  'Ter',
                  'Qua',
                  'Qui',
                  'Sex',
                  'Sáb',
                  'Dom'
                ])
                  Expanded(child: Center(child: Text(name))),
              ])),
          SizedBox(
              height: weekly
                  ? 62
                  : (MediaQuery.sizeOf(context).height * .37).clamp(150, 340),
              child: LayoutBuilder(
                  builder: (_, c) => GridView.builder(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 7,
                          mainAxisExtent: c.maxHeight / (weekly ? 1 : 6)),
                      itemCount: weekly ? 7 : 42,
                      itemBuilder: (_, i) {
                        final day =
                            DateTime(start.year, start.month, start.day + i);
                        final items =
                            entries.where((e) => studyDay(e.when) == day);
                        final due = items.where((e) => !e.completed).length;
                        final done = items.where((e) => e.completed).length;
                        return Semantics(
                            label:
                                '${dateLabel(day)}: $due agendadas, $done concluídas',
                            child: InkWell(
                                key: ValueKey(
                                    'study-day-${day.toIso8601String()}'),
                                onTap: () => setState(() => selected = day),
                                child: DecoratedBox(
                                    decoration: BoxDecoration(
                                        color: day == selected
                                            ? Colors.indigo.withAlpha(35)
                                            : null,
                                        border: Border.all(
                                            color: day == today
                                                ? Colors.indigo
                                                : Colors.black12)),
                                    child: Column(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          Text('${day.day}',
                                              style: TextStyle(
                                                  color: !weekly &&
                                                          day.month !=
                                                              month.month
                                                      ? Colors.grey
                                                      : null)),
                                          if (due + done > 0)
                                            Row(
                                                mainAxisAlignment:
                                                    MainAxisAlignment.center,
                                                children: [
                                                  if (due > 0)
                                                    Text('$due ',
                                                        style: const TextStyle(
                                                            color: Colors.blue,
                                                            fontSize: 11)),
                                                  if (done > 0)
                                                    Text('✓$done',
                                                        style: const TextStyle(
                                                            color: Colors.green,
                                                            fontSize: 11)),
                                                ]),
                                        ]))));
                      }))),
          Padding(
              padding: const EdgeInsets.all(8),
              child: Text(
                  '${dateLabel(selected)} · ${visible.length} registro(s)')),
          Expanded(
              child: visible.isEmpty
                  ? const Center(
                      child: Text(
                          'Nenhuma revisão neste dia. Crie cartões nas páginas para começar.'))
                  : ListView.builder(
                      itemCount: visible.length,
                      itemBuilder: (_, i) {
                        final entry = visible[i];
                        return ListTile(
                            leading: Icon(
                                entry.completed
                                    ? Icons.check_circle_outline
                                    : Icons.event_repeat,
                                color: entry.completed
                                    ? Colors.green
                                    : Colors.blue),
                            title: Text(entry.pageTitle),
                            subtitle: Text(entry.completed
                                ? 'Concluída · ${dateLabel(entry.when)}'
                                : '${entry.when.isBefore(now) ? 'Pendente' : 'Agendada'} · ${dateLabel(entry.when)}'),
                            trailing: StudyAccess.supported
                                ? IconButton(
                                    tooltip: 'Lembrar de revisar esta página',
                                    icon: const Icon(Icons.add_alert_outlined),
                                    onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                                        builder: (_) => ReviewRemindersScreen(
                                            storage: widget.storage,
                                            initial: NotebookTarget(
                                                entry.notebookId, entry.pageTitle,
                                                pageId: entry.card.pageId)))))
                                : const Icon(Icons.open_in_new),
                            onTap: () => Navigator.pop(context, NotebookTarget(entry.notebookId, entry.pageTitle, pageId: entry.card.pageId)));
                      })),
        ]));
  }
}
