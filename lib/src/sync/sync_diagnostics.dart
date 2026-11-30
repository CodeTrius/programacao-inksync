import 'dart:convert';
import 'package:flutter/material.dart';
import '../drive/google_drive_asset_service.dart';
import '../storage/notebook_storage.dart';
import '../storage/offline_assets.dart';
import 'notebook_snapshot_merge.dart';

class PageSyncDiagnostic {
  const PageSyncDiagnostic(this.title, this.location, this.pending,
      {this.removed = false});
  final String title, location;
  final bool pending, removed;
}

List<PageSyncDiagnostic> pageSyncDiagnostics(
    NotebookSnapshot local, NotebookSnapshot? base) {
  final result = <PageSyncDiagnostic>[];
  for (final n in local.library.notebooks) {
    for (final p in n.pages) {
      final resources = local.resources
          .where((r) => r.pageId == p.id)
          .map((r) => r.toJson())
          .toList();
      final before = base?.resources
              .where((r) => r.pageId == p.id)
              .map((r) => r.toJson())
              .toList() ??
          [];
      final oldNotebook =
          base?.library.notebooks.where((old) => old.id == n.id).firstOrNull;
      final oldPage =
          oldNotebook?.pages.where((old) => old.id == p.id).firstOrNull;
      result.add(PageSyncDiagnostic(
          p.title,
          n.title,
          base == null ||
              jsonEncode(local.pages[p.id]?.toJson()) !=
                  jsonEncode(base.pages[p.id]?.toJson()) ||
              jsonEncode(resources) != jsonEncode(before) ||
              jsonEncode(p.toJson()) != jsonEncode(oldPage?.toJson())));
    }
  }
  if (base != null) {
    for (final n in base.library.notebooks) {
      for (final p in n.pages.where((p) => !local.pages.containsKey(p.id))) {
        result.add(PageSyncDiagnostic(p.title, n.title, true, removed: true));
      }
    }
  }
  return result;
}

String assetSyncDescription(
    OfflineAsset asset,
    AssetTransferObservation? observation,
    Map<String, Object?> preferences,
    bool connected) {
  if (asset.unfinished) {
    return 'Gravação não finalizada; ainda não será enviada';
  }
  if (asset.local == null &&
      !OfflineAssets.shouldDownload(asset, preferences)) {
    return 'Download automático desativado neste aparelho';
  }
  if (!connected) {
    return asset.local == null
        ? 'Falta baixar; Google Drive desconectado'
        : 'Salvo localmente; conecte o Drive para conferir o envio';
  }
  return switch (observation?.state) {
    AssetTransferState.uploading => 'Enviando para o Google Drive',
    AssetTransferState.downloading => 'Baixando do Google Drive',
    AssetTransferState.checking => 'Verificando arquivo',
    AssetTransferState.available => asset.local == null
        ? 'Disponível no Drive na última verificação; falta baixar'
        : 'Local + presença no Drive observada nesta sessão',
    AssetTransferState.missingRemote =>
      'Sem cópia local ou remota encontrada; envie pelo aparelho de origem',
    AssetTransferState.downloadDisabled => 'Download automático desativado',
    AssetTransferState.error => asset.local == null
        ? 'Falha ao baixar/verificar; tente novamente'
        : 'Arquivo local preservado; envio/verificação não concluído',
    null => asset.local == null
        ? 'Falta baixar; existência no Drive ainda não verificada'
        : 'Salvo localmente; envio ainda não verificado nesta sessão',
  };
}

class _DiagnosticData {
  _DiagnosticData(this.pages, this.pending, this.inventory, this.preferences,
      this.syncedAt);
  final List<PageSyncDiagnostic> pages;
  final bool pending;
  final OfflineInventory inventory;
  final Map<String, Object?> preferences;
  final String? syncedAt;
}

class SyncDiagnosticsScreen extends StatefulWidget {
  const SyncDiagnosticsScreen(
      {required this.storage,
      required this.drive,
      required this.userId,
      required this.onSync,
      super.key});
  final NotebookStorage storage;
  final GoogleDriveAssetService drive;
  final String userId;
  final Future<void> Function() onSync;
  @override
  State<SyncDiagnosticsScreen> createState() => _SyncDiagnosticsScreenState();
}

class _SyncDiagnosticsScreenState extends State<SyncDiagnosticsScreen> {
  late Future<_DiagnosticData> data = _load();
  bool busy = false, onlyPending = false;
  String? error;
  Future<_DiagnosticData> _load() async {
    final local = normalizeNotebookSnapshot(
        NotebookSnapshot.decode(await widget.storage.exportSnapshot()));
    final source = await widget.storage.loadSyncBaseSnapshot(widget.userId);
    final base = source == null
        ? null
        : normalizeNotebookSnapshot(NotebookSnapshot.decode(source));
    final state = await widget.storage.loadSyncState(widget.userId);
    return _DiagnosticData(
        pageSyncDiagnostics(local, base),
        base == null || !local.hasSameActiveContent(base),
        await OfflineAssets(widget.storage).inventory(),
        await widget.storage.loadOfflinePreferences(),
        state?['syncedAt'] as String?);
  }

  Future<void> _refresh({bool synchronize = false}) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (synchronize) await widget.onSync();
      if (mounted) setState(() => data = _load());
    } catch (_) {
      if (mounted) {
        setState(() => error =
            'Não foi possível concluir a sincronização. Os dados locais foram mantidos.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
      canPop: !busy,
      child: Scaffold(
          appBar:
              AppBar(title: const Text('Detalhes da sincronização'), actions: [
            IconButton(
                tooltip: 'Atualizar diagnóstico local',
                onPressed: busy ? null : () => _refresh(),
                icon: const Icon(Icons.refresh)),
            IconButton(
                tooltip: 'Sincronizar agora',
                onPressed: busy ? null : () => _refresh(synchronize: true),
                icon: const Icon(Icons.sync)),
          ]),
          body: FutureBuilder<_DiagnosticData>(
              future: data,
              builder: (_, snap) {
                if (snap.hasError) {
                  return Center(
                      child: TextButton(
                          onPressed: () => _refresh(),
                          child: const Text(
                              'Não foi possível verificar. Tentar novamente')));
                }
                if (!snap.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final d = snap.data!;
                return ValueListenableBuilder<
                        Map<String, AssetTransferObservation>>(
                    valueListenable: widget.drive.observations,
                    builder: (context, observations, child) =>
                        ListView(children: [
                          if (busy) const LinearProgressIndicator(),
                          if (error != null) ListTile(title: Text(error!)),
                          ListTile(
                              leading: Icon(d.pending
                                  ? Icons.cloud_upload_outlined
                                  : Icons.cloud_done_outlined),
                              title: Text(d.pending
                                  ? 'Há alterações locais a sincronizar'
                                  : 'Sem alterações locais após a última confirmação'),
                              subtitle: Text(
                                  'Última confirmação dos cadernos: ${DateTime.tryParse(d.syncedAt ?? "")?.toLocal().toString().split(".").first ?? "nenhuma"}\n'
                                  'O diagnóstico não confirma mudanças ainda não recebidas de outros aparelhos. PDFs, imagens e áudios usam o Google Drive separadamente.')),
                          if (widget.drive.lastError != null)
                            ListTile(
                                leading: const Icon(Icons.warning_amber),
                                title: Text(widget.drive.lastError!)),
                          SwitchListTile(
                              title: const Text(
                                  'Mostrar somente páginas pendentes'),
                              value: onlyPending,
                              onChanged: (v) =>
                                  setState(() => onlyPending = v)),
                          ExpansionTile(
                              title: Text(
                                  'Páginas (${d.pages.where((p) => p.pending).length} pendentes)'),
                              initiallyExpanded: true,
                              children: [
                                for (final p in d.pages
                                    .where((p) => !onlyPending || p.pending))
                                  ListTile(
                                      leading: Icon(p.removed
                                          ? Icons.delete_outline
                                          : p.pending
                                              ? Icons.upload_outlined
                                              : Icons.check),
                                      title: Text('${p.location} / ${p.title}'),
                                      subtitle: Text(p.removed
                                          ? 'Exclusão aguardando confirmação'
                                          : p.pending
                                              ? 'Salvo localmente; alteração após a última confirmação'
                                              : 'Igual à última versão confirmada')),
                              ]),
                          ExpansionTile(
                              title: Text(
                                  'Arquivos (${d.inventory.assets.length})'),
                              initiallyExpanded: true,
                              children: [
                                for (final asset in d.inventory.assets)
                                  ListTile(
                                      leading: Icon(asset.local == null
                                          ? Icons.cloud_download_outlined
                                          : Icons.insert_drive_file_outlined),
                                      title: Text(asset.title),
                                      subtitle: Text(
                                          '${assetSyncDescription(asset, observations[asset.key], d.preferences, widget.drive.authService.isConnected)}\n'
                                          '${asset.notebookIds.map((id) => d.inventory.notebookNames[id] ?? "").join(" · ")}${asset.local == null ? "" : " · ${formatStorageBytes(asset.bytes)}"}')),
                              ]),
                          const Padding(
                              padding: EdgeInsets.all(16),
                              child: Text(
                                  'Nenhum arquivo é apagado por esta tela. Use Sincronizar agora para tentar enviar/baixar pendências.')),
                        ]));
              })));
}
