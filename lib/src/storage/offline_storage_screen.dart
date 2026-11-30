import 'package:flutter/material.dart';
import '../drive/google_drive_asset_service.dart';
import '../drive/google_drive_auth_service.dart';
import 'notebook_storage.dart';
import 'offline_assets.dart';

class OfflineStorageScreen extends StatefulWidget {
  const OfflineStorageScreen(
      {required this.storage,
      required this.drive,
      required this.userId,
      required this.syncMetadata,
      super.key});
  final NotebookStorage storage;
  final GoogleDriveAssetService drive;
  final String userId;
  final Future<bool> Function() syncMetadata;
  @override
  State<OfflineStorageScreen> createState() => _OfflineStorageScreenState();
}

class _OfflineStorageScreenState extends State<OfflineStorageScreen> {
  OfflineInventory? inventory;
  Map<String, Object?> prefs = {};
  bool busy = false;
  String? error, filter;
  @override
  void initState() {
    super.initState();
    _run(_load);
  }

  Future<void> _load() async {
    final next = await OfflineAssets(widget.storage).inventory();
    final preferences = await widget.storage.loadOfflinePreferences();
    if (mounted) {
      setState(() {
        inventory = next;
        prefs = preferences;
      });
    }
  }

  void message(String value) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(value)));
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await action();
    } on GoogleDriveAuthFailure catch (e) {
      if (mounted) setState(() => error = e.message);
    } catch (_) {
      if (mounted) {
        setState(() => error =
            'Não foi possível concluir. Nenhum arquivo da nuvem foi excluído.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _download() async {
    final result = await widget.drive.synchronize();
    await _load();
    message(result.skipped
        ? 'Drive desconectado ou ocupado. A preferência foi salva; tente baixar novamente.'
        : '${result.downloaded} arquivo(s) baixado(s). Arquivos ausentes na nuvem continuam pendentes.');
  }

  Future<void> _pinNotebook(String id, bool pinned) => _run(() async {
        await widget.storage.setOfflinePreference('notebook:$id', pinned);
        if (pinned) {
          await _download();
        } else {
          await _load();
        }
      });
  Future<void> _pinAsset(OfflineAsset item, bool pinned) => _run(() async {
        await widget.storage.setOfflinePreference('pin:${item.key}', pinned);
        if (pinned) {
          await _download();
        } else {
          await _load();
        }
      });
  Future<void> _remove(OfflineAsset item) async {
    final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
                title: const Text('Remover somente deste aparelho?'),
                content: Text(
                    '${item.title}\n\nAs anotações e a cópia no Drive serão mantidas. Será preciso internet para baixar este arquivo novamente. A remoção só acontece após verificar o conteúdo no Drive e confirmar que os cadernos estão sincronizados.'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('Cancelar')),
                  FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('Verificar e liberar espaço'))
                ]));
    if (confirmed != true || !mounted) return;
    await _run(() async {
      if (!await widget.syncMetadata()) {
        throw const GoogleDriveAuthFailure(
            'Não foi possível sincronizar os cadernos. Arquivo mantido.');
      }
      await widget.drive.removeLocalCopy(item.key, userId: widget.userId);
      await _load();
      message(
          'Cópia local removida. O arquivo permanece no Google Drive e pode ser baixado novamente.');
    });
  }

  @override
  Widget build(BuildContext context) {
    final items = inventory?.assets
            .where((a) => filter == null || a.notebookIds.contains(filter))
            .toList() ??
        [];
    return PopScope(
        canPop: !busy,
        child: Scaffold(
            appBar: AppBar(
                title: const Text('Espaço e arquivos offline'),
                actions: [
                  IconButton(
                      tooltip: 'Baixar arquivos pendentes',
                      onPressed: busy ? null : () => _run(_download),
                      icon: const Icon(Icons.download_outlined)),
                  IconButton(
                      tooltip: 'Atualizar espaço usado',
                      onPressed: busy ? null : () => _run(_load),
                      icon: const Icon(Icons.refresh)),
                ]),
            body: Column(children: [
              if (busy) const LinearProgressIndicator(),
              if (error != null)
                Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(error!,
                        style: const TextStyle(color: Colors.red))),
              if (inventory != null)
                Expanded(
                    child:
                        ListView(padding: const EdgeInsets.all(16), children: [
                  Text(
                      'Neste aparelho: ${formatStorageBytes(inventory!.totalBytes)}',
                      style: Theme.of(context).textTheme.titleLarge),
                  const Text(
                      'Anotações ficam sempre locais. PDF, imagem e áudio podem ficar somente na nuvem. Tamanhos de arquivos compartilhados entram em cada caderno; o total os conta uma vez. Não inclui cache temporário do aplicativo.'),
                  const SizedBox(height: 12),
                  for (final entry in inventory!.notebookNames.entries)
                    SwitchListTile(
                        title: Text(entry.value),
                        subtitle: Text(
                            '${formatStorageBytes(inventory!.notebookBytes(entry.key))} · Manter caderno offline'),
                        value: prefs['notebook:${entry.key}'] == true,
                        onChanged: busy
                            ? null
                            : (value) => _pinNotebook(entry.key, value)),
                  const Divider(),
                  DropdownButton<String?>(
                      value: filter,
                      isExpanded: true,
                      items: [
                        const DropdownMenuItem<String?>(
                            value: null, child: Text('Todos os arquivos')),
                        for (final entry in inventory!.notebookNames.entries)
                          DropdownMenuItem(
                              value: entry.key, child: Text(entry.value))
                      ],
                      onChanged: busy
                          ? null
                          : (value) => setState(() => filter = value)),
                  if (items.isEmpty)
                    const Padding(
                        padding: EdgeInsets.all(24),
                        child: Text('Nenhum arquivo anexado.')),
                  for (final item in items)
                    Card(
                        child: ListTile(
                            leading: Icon(switch (item.kind) {
                              OfflineAssetKind.pdf =>
                                Icons.picture_as_pdf_outlined,
                              OfflineAssetKind.image => Icons.image_outlined,
                              OfflineAssetKind.audio =>
                                Icons.audiotrack_outlined
                            }),
                            title: Text(item.title),
                            subtitle: Text(
                                '${item.local == null ? "Somente na nuvem ou aguardando envio no outro aparelho" : formatStorageBytes(item.bytes)}${item.unfinished ? " · Gravação não finalizada" : ""}${OfflineAssets.isPinned(item, prefs) ? " · Protegido offline" : ""}'),
                            trailing: PopupMenuButton<String>(
                                enabled: !busy,
                                tooltip: 'Opções do arquivo',
                                onSelected: (value) {
                                  if (value == 'pin') {
                                    _pinAsset(
                                        item, prefs['pin:${item.key}'] != true);
                                  }
                                  if (value == 'remove') _remove(item);
                                  if (value == 'download') {
                                    _run(() async {
                                      await widget.storage.setOfflinePreference(
                                          'download:${item.key}', true);
                                      await _download();
                                    });
                                  }
                                },
                                itemBuilder: (_) => [
                                      PopupMenuItem(
                                          value: 'pin',
                                          child: Text(
                                              prefs['pin:${item.key}'] == true
                                                  ? 'Desafixar arquivo'
                                                  : 'Manter arquivo offline')),
                                      if (item.local == null)
                                        const PopupMenuItem(
                                            value: 'download',
                                            child: Text('Baixar novamente')),
                                      if (item.local != null)
                                        PopupMenuItem(
                                            value: 'remove',
                                            enabled: !item.unfinished &&
                                                !OfflineAssets.isPinned(
                                                    item, prefs),
                                            child: const Text(
                                                'Remover só deste aparelho')),
                                    ]))),
                ])),
            ])));
  }
}
