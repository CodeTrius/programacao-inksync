import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../storage/notebook_storage.dart';
import 'notebook_tabs.dart';

class StudyAccess {
  static const channel = MethodChannel('inksync/study_access');
  static final changes = ValueNotifier<int>(0);
  static String owner = '';
  @visibleForTesting
  static bool? debugSupported;
  static bool get supported => debugSupported ?? Platform.isAndroid;
  static void listen() {
    if (!supported) return;
    channel.setMethodCallHandler((call) async {
      if (call.method == 'changed') changes.value++;
    });
  }

  static Future<void> setOwner(String value) async {
    if (!supported) return;
    await channel.invokeMethod<void>('setOwner', {'owner': value});
    owner = value;
  }

  static Future<Map<String, Object?>?> pending() async {
    if (!supported) return null;
    return channel.invokeMapMethod<String, Object?>('pending');
  }

  static Future<void> acknowledge(String id) =>
      channel.invokeMethod<void>('ack', {'id': id});
  static Future<List<Map<String, Object?>>> reminders() async {
    if (!supported) return [];
    final list = await channel.invokeListMethod<Object?>('list') ?? [];
    return list.map((r) => Map<String, Object?>.from(r as Map)).toList()
      ..sort((a, b) => (a['at'] as num).compareTo(b['at'] as num));
  }

  static Future<void> validate(NotebookStorage storage) async {
    if (!supported) return;
    final account = owner;
    final library = await storage.loadLibrary();
    await channel.invokeMethod<void>('validateTargets', {
      'owner': account,
      'pages': [
        for (final n in library.notebooks)
          for (final p in n.pages) '${n.id}:${p.id}'
      ]
    });
  }
}

Future<void> configureStudyWidget(
    BuildContext context, NotebookStorage storage) async {
  if (!StudyAccess.supported) return;
  final target = await chooseNotebookTarget(context, storage,
      notebooksOnly: true, title: 'Caderno do widget e da anotação rápida');
  if (target == null || !context.mounted) return;
  try {
    final canPin = await StudyAccess.channel.invokeMethod<bool>(
        'widget', {'notebookId': target.notebookId, 'title': target.title});
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(canPin == true
              ? 'Caderno configurado. Confirme a adição do widget no Android.'
              : 'Caderno configurado. Na tela inicial, mantenha pressionado e escolha Widgets → InkSync.')));
    }
  } on PlatformException catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(e.message ?? 'Não foi possível configurar o widget.')));
    }
  }
}

class ReviewRemindersScreen extends StatefulWidget {
  const ReviewRemindersScreen({required this.storage, this.initial, super.key});
  final NotebookStorage storage;
  final NotebookTarget? initial;
  @override
  State<ReviewRemindersScreen> createState() => _ReviewRemindersScreenState();
}

class _ReviewRemindersScreenState extends State<ReviewRemindersScreen> {
  List<Map<String, Object?>> reminders = [];
  bool loading = true, busy = false, permission = false;
  String? error;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      await StudyAccess.validate(widget.storage);
      final list = await StudyAccess.reminders();
      final allowed =
          await StudyAccess.channel.invokeMethod<bool>('status') ?? false;
      if (mounted) {
        setState(() {
          reminders = list;
          permission = allowed;
          error = null;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => error = 'Não foi possível carregar os lembretes.');
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> edit([Map<String, Object?>? existing]) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final target = existing == null
          ? widget.initial ??
              await chooseNotebookTarget(context, widget.storage,
                  pagesOnly: true, title: 'Página para revisar')
          : NotebookTarget(
              existing['notebookId'] as String, existing['title'] as String,
              pageId: existing['pageId'] as String);
      if (target?.pageId == null || !mounted) return;
      final now = DateTime.now();
      var initial = existing == null
          ? now.add(const Duration(days: 1))
          : DateTime.fromMillisecondsSinceEpoch(
              (existing['at'] as num).toInt());
      if (initial.isBefore(now)) initial = now.add(const Duration(days: 1));
      final date = await showDatePicker(
          context: context,
          initialDate: initial,
          firstDate: DateTime(now.year, now.month, now.day),
          lastDate: DateTime(now.year + 5));
      if (date == null || !mounted) return;
      final time = await showTimePicker(
          context: context, initialTime: TimeOfDay.fromDateTime(initial));
      if (time == null || !mounted) return;
      final at =
          DateTime(date.year, date.month, date.day, time.hour, time.minute);
      if (!at.isAfter(DateTime.now())) {
        throw const FormatException('Escolha uma data e hora futuras.');
      }
      final allowed =
          await StudyAccess.channel.invokeMethod<bool>('permission') ?? false;
      if (!allowed) {
        throw const FormatException(
            'Notificações bloqueadas. Ative Lembretes de revisão nas configurações do Android.');
      }
      await StudyAccess.channel.invokeMethod<void>('save', {
        if (existing != null) 'id': existing['id'],
        'title': target!.title,
        'notebookId': target.notebookId,
        'pageId': target.pageId,
        'at': at.millisecondsSinceEpoch,
      });
      await load();
    } on FormatException catch (e) {
      if (mounted) setState(() => error = e.message);
    } on PlatformException catch (e) {
      if (mounted) {
        setState(() => error = e.message ?? 'Não foi possível salvar.');
      }
    } catch (_) {
      if (mounted) {
        setState(() =>
            error = 'Não foi possível salvar o lembrete. Tente novamente.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> remove(Map<String, Object?> item) async {
    setState(() => busy = true);
    try {
      await StudyAccess.channel
          .invokeMethod<void>('delete', {'id': item['id']});
      await load();
    } catch (_) {
      if (mounted) {
        setState(() => error = 'Não foi possível cancelar o lembrete.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  String dateLabel(num at) {
    final d = DateTime.fromMillisecondsSinceEpoch(at.toInt());
    return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year} '
        '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('Lembretes de revisão'), actions: [
        IconButton(
            tooltip: 'Atualizar lembretes',
            onPressed: busy ? null : load,
            icon: const Icon(Icons.refresh))
      ]),
      body: Column(children: [
        if (loading || busy) const LinearProgressIndicator(),
        const Padding(
            padding: EdgeInsets.all(16),
            child: Text(
                'Lembretes só neste Android, mesmo sem internet. Toque na notificação para abrir a página. '
                'O horário é aproximado: economia de bateria pode atrasar o aviso.')),
        if (!loading && !permission)
          const Text('Notificações ainda não permitidas ou desativadas.'),
        if (error != null)
          Padding(
              padding: const EdgeInsets.all(8),
              child: Text(error!, style: const TextStyle(color: Colors.red))),
        Expanded(
            child: reminders.isEmpty
                ? const Center(child: Text('Nenhum lembrete neste aparelho.'))
                : ListView.builder(
                    itemCount: reminders.length,
                    itemBuilder: (_, i) {
                      final r = reminders[i];
                      return ListTile(
                          title: Text(r['title'] as String),
                          subtitle: Text(
                              '${dateLabel(r['at'] as num)} · ${r['delivered'] == true ? 'Enviado' : 'Agendado'}'),
                          onTap: busy ? null : () => edit(r),
                          trailing: IconButton(
                              tooltip: 'Cancelar lembrete',
                              icon: const Icon(Icons.delete_outline),
                              onPressed: busy ? null : () => remove(r)));
                    })),
      ]),
      floatingActionButton: FloatingActionButton.extended(
          onPressed: busy || loading ? null : edit,
          icon: const Icon(Icons.add_alert_outlined),
          label: const Text('Novo lembrete')));
}
