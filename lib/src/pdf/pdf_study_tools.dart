import 'package:flutter/material.dart';
import 'package:pdfrx/pdfrx.dart';
import '../model/ink_document.dart';
import '../model/workspace_record.dart';
import '../storage/notebook_storage.dart';

class PdfOutlineEntry {
  const PdfOutlineEntry(this.node, this.depth);
  final PdfOutlineNode node;
  final int depth;
}

List<PdfOutlineEntry> flattenPdfOutline(List<PdfOutlineNode> nodes) {
  final result = <PdfOutlineEntry>[];
  void visit(List<PdfOutlineNode> children, int depth) {
    if (depth > 30 || result.length >= 5000) return;
    for (final node in children) {
      if (result.length >= 5000) break;
      result.add(PdfOutlineEntry(node, depth));
      visit(node.children, depth + 1);
    }
  }

  visit(nodes, 0);
  return result;
}

class PdfOutlinePanel extends StatefulWidget {
  const PdfOutlinePanel(
      {required this.document, required this.onSelected, super.key});
  final PdfDocument document;
  final ValueChanged<PdfDest> onSelected;
  @override
  State<PdfOutlinePanel> createState() => _PdfOutlinePanelState();
}

class _PdfOutlinePanelState extends State<PdfOutlinePanel> {
  late final Future<List<PdfOutlineEntry>> entries =
      widget.document.loadOutline().then(flattenPdfOutline);
  String query = '';
  @override
  Widget build(BuildContext context) => SafeArea(
          child: Column(children: [
        const ListTile(title: Text('Sumário do PDF')),
        Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
                decoration: const InputDecoration(labelText: 'Buscar capítulo'),
                onChanged: (v) =>
                    setState(() => query = v.toLowerCase().trim()))),
        Expanded(
            child: FutureBuilder<List<PdfOutlineEntry>>(
                future: entries,
                builder: (_, snap) {
                  if (snap.hasError) {
                    return const Center(
                        child: Text('Não foi possível carregar o sumário.'));
                  }
                  if (!snap.hasData) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (snap.data!.isEmpty) {
                    return const Center(
                        child: Padding(
                            padding: EdgeInsets.all(16),
                            child: Text(
                                'Este PDF não possui um sumário navegável incorporado. Você ainda pode pesquisar o texto.')));
                  }
                  final shown = snap.data!
                      .where((e) => e.node.title.toLowerCase().contains(query))
                      .toList();
                  if (shown.isEmpty) {
                    return const Center(
                        child: Text('Nenhum capítulo encontrado.'));
                  }
                  return ListView.builder(
                      itemCount: shown.length,
                      itemBuilder: (_, i) {
                        final entry = shown[i], dest = entry.node.dest;
                        return ListTile(
                            contentPadding: EdgeInsets.only(
                                left: 16 + entry.depth.clamp(0, 8) * 12.0,
                                right: 8),
                            title: Text(entry.node.title),
                            trailing: dest == null
                                ? null
                                : Text('${dest.pageNumber}'),
                            enabled: dest != null &&
                                dest.pageNumber >= 1 &&
                                dest.pageNumber <= widget.document.pages.length,
                            onTap: dest == null
                                ? null
                                : () => widget.onSelected(dest));
                      });
                })),
      ]));
}

List<WorkspaceRecord> sortedPdfHighlights(
        List<WorkspaceRecord> records, String assetId) =>
    records
        .where((r) =>
            !r.deleted &&
            r.kind == 'pdf-highlight' &&
            r.data['assetId'] == assetId &&
            r.title.trim().isNotEmpty)
        .toList()
      ..sort((a, b) {
        final page = ((a.data['pageNumber'] as num?) ?? 0)
            .compareTo((b.data['pageNumber'] as num?) ?? 0);
        if (page != 0) return page;
        double top(WorkspaceRecord r) {
          final rects = r.data['rects'];
          return rects is List &&
                  rects.isNotEmpty &&
                  rects.first is List &&
                  (rects.first as List).length >= 2
              ? ((rects.first as List)[1] as num).toDouble()
              : 0;
        }

        final position = top(a).compareTo(top(b));
        return position != 0 ? position : a.id.compareTo(b.id);
      });

/// Produces editable pages with source links, not a generated/AI summary.
Future<List<String>> createHighlightSummary(NotebookStorage storage,
    {required String notebookId,
    required PdfPageBackground background,
    required List<WorkspaceRecord> highlights}) async {
  if (highlights.isEmpty) throw StateError('Nenhum destaque para reunir.');
  final blocks = <InkTextBlock>[];
  final links = <Map<String, Object?>>[];
  final created = <String>[];
  double y = 150;
  var part = 1;
  Future<void> finish() async {
    if (blocks.isEmpty) return;
    final title = 'Resumo · ${background.sourceName} · $part';
    final document = InkDocument(
        id: 'draft-summary',
        title: title,
        strokes: const [],
        updatedAt: DateTime.now().toUtc(),
        paperStyle: PaperStyle.blank,
        textBlocks: [
          InkTextBlock(
              id: 'heading',
              text: title.length > 85 ? '${title.substring(0, 82)}...' : title,
              dx: 80,
              dy: 55,
              width: 1240,
              fontSize: 32,
              bold: true),
          ...blocks
        ]);
    final summary = await storage.createPageFromTemplate(
        notebookId,
        WorkspaceRecord(
            id: 'summary-draft',
            kind: 'template',
            title: title,
            updatedAt: DateTime.now().toUtc(),
            data: {'document': document.toJson()}));
    created.add(summary.id);
    for (final data in links) {
      await storage.saveResource(WorkspaceRecord(
          id: WorkspaceRecord.newId('pdf-link'),
          kind: 'pdf-link',
          title: 'Fonte: página ${data['pageNumber']}',
          notebookId: notebookId,
          pageId: summary.id,
          updatedAt: DateTime.now().toUtc(),
          data: {...background.toJson(), ...data}));
    }
    blocks.clear();
    links.clear();
    y = 150;
    part++;
  }

  double height(String text) {
    final painter = TextPainter(
        text: TextSpan(
            text: text,
            style: const TextStyle(
                fontSize: 26, fontFamily: 'Roboto', height: 1.3)),
        textDirection: TextDirection.ltr)
      ..layout(maxWidth: 1240);
    final result = painter.height;
    painter.dispose();
    return result;
  }

  for (final highlight in sortedPdfHighlights(highlights, background.assetId)) {
    var remaining = highlight.title.trim();
    while (remaining.isNotEmpty) {
      if (y > 1650) await finish();
      final available = 1780 - y - 64;
      int low = 1, high = remaining.length;
      while (low < high) {
        final mid = (low + high + 1) ~/ 2;
        if (height(remaining.substring(0, mid)) <= available) {
          low = mid;
        } else {
          high = mid - 1;
        }
      }
      // Do not split a UTF-16 surrogate pair at a page boundary.
      if (low < remaining.length &&
          low > 1 &&
          remaining.codeUnitAt(low - 1) >= 0xD800 &&
          remaining.codeUnitAt(low - 1) <= 0xDBFF) {
        low--;
      }
      final chunk = remaining.substring(0, low);
      links.add({
        'pageNumber': highlight.data['pageNumber'],
        'x': 80.0,
        'y': y,
        'width': 400.0,
        'height': 44.0
      });
      y += 56;
      blocks.add(InkTextBlock(
          id: WorkspaceRecord.newId('text'),
          text: chunk,
          dx: 80,
          dy: y,
          width: 1240,
          fontSize: 26));
      y += height(chunk) + 24;
      remaining = remaining.substring(low);
      if (remaining.isNotEmpty) await finish();
    }
  }
  await finish();
  return created;
}
