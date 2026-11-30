import '../model/ink_document.dart';
import '../model/notebook_library.dart';
import '../storage/notebook_storage.dart';
import 'handwriting_index.dart';
import '../workspace/page_tags.dart';

enum NotebookSearchResultKind { notebook, folder, page }

class NotebookSearchResult {
  const NotebookSearchResult({
    required this.kind,
    required this.notebookId,
    required this.title,
    required this.subtitle,
    required this.updatedAt,
    required this.searchableText,
    this.folderId,
    this.pageId,
    this.preview,
  });

  final NotebookSearchResultKind kind;
  final String notebookId;
  final String? folderId;
  final String? pageId;
  final String title;
  final String subtitle;
  final String? preview;
  final DateTime updatedAt;
  final String searchableText;
}

class NotebookSearchIndex {
  NotebookSearchIndex._(List<NotebookSearchResult> entries)
      : _entries = List<NotebookSearchResult>.unmodifiable(entries);

  final List<NotebookSearchResult> _entries;

  static Future<NotebookSearchIndex> build(
    NotebookStorage storage,
    InkLibrary library,
  ) async {
    final List<NotebookSearchResult> entries = <NotebookSearchResult>[];
    final resources = await storage.loadResources();
    for (final InkNotebook notebook in library.notebooks) {
      entries.add(
        NotebookSearchResult(
          kind: NotebookSearchResultKind.notebook,
          notebookId: notebook.id,
          title: notebook.title,
          subtitle: '${notebook.pages.length} página(s)',
          updatedAt: notebook.updatedAt,
          searchableText: notebook.title,
        ),
      );

      final Map<String, InkPageFolder> folders = <String, InkPageFolder>{
        for (final InkPageFolder folder in notebook.folders) folder.id: folder,
      };
      for (final InkPageFolder folder in notebook.folders) {
        final int pageCount = notebook.pages
            .where((InkPageSummary page) => page.folderId == folder.id)
            .length;
        entries.add(
          NotebookSearchResult(
            kind: NotebookSearchResultKind.folder,
            notebookId: notebook.id,
            folderId: folder.id,
            title: folder.title,
            subtitle: '${notebook.title} · $pageCount página(s)',
            updatedAt: folder.updatedAt,
            searchableText: folder.title,
          ),
        );
      }

      for (final InkPageSummary page in notebook.pages) {
        InkDocument? document;
        try {
          document = await storage.loadPage(page.id);
        } catch (_) {
          // A página pode estar chegando pela sincronização. O título do
          // resumo ainda pode ser pesquisado enquanto o arquivo não existe.
        }
        final String plainText = document?.plainText.trim() ?? '';
        final handwriting = indexedHandwriting(document, resources);
        final String imageNames = document?.imageBlocks
                .map((InkImageBlock image) => image.sourceName)
                .join(' ') ??
            '';
        final String pdfName = document?.pdfBackground?.sourceName ?? '';
        final String? folderTitle = folders[page.folderId]?.title;
        final String location = folderTitle == null
            ? notebook.title
            : '${notebook.title} · $folderTitle';
        entries.add(
          NotebookSearchResult(
            kind: NotebookSearchResultKind.page,
            notebookId: notebook.id,
            folderId: page.folderId,
            pageId: page.id,
            title: page.title,
            subtitle: location,
            preview:
                [plainText, handwriting].where((s) => s.isNotEmpty).join('\n'),
            updatedAt: page.updatedAt,
            searchableText: <String>[
              page.title,
              if (page.isFavorite) page.bookmarkLabel,
              plainText,
              handwriting,
              tagsForPage(resources, page.id).join(' '),
              ...resources
                  .where((r) =>
                      !r.deleted && r.kind == 'table' && r.pageId == page.id)
                  .map((r) => '${r.title} ${r.data["cells"] ?? ""}'),
              imageNames,
              ...?document?.imageBlocks.map((b) => b.formula ?? ''),
              ...resources
                  .where((r) =>
                      !r.deleted && r.kind == 'comment' && r.pageId == page.id)
                  .map((r) => r.data['body'] as String? ?? r.title),
              ...resources
                  .where((r) =>
                      !r.deleted &&
                      ['checklist', 'check-item'].contains(r.kind) &&
                      r.pageId == page.id &&
                      (r.kind != 'check-item' ||
                          resources.any((parent) =>
                              parent.id == r.data['listId'] &&
                              !parent.deleted)))
                  .map((r) => r.title),
              pdfName,
              ...resources
                  .where((r) =>
                      !r.deleted &&
                      r.kind == 'index-entry' &&
                      r.notebookId == notebook.id &&
                      r.data['targetPageId'] == page.id)
                  .map((r) => r.title),
            ].where((String value) => value.isNotEmpty).join(' '),
          ),
        );
      }
    }
    return NotebookSearchIndex._(entries);
  }

  List<NotebookSearchResult> search(String query) {
    final String normalizedQuery = _normalize(query).trim();
    if (normalizedQuery.isEmpty) return const <NotebookSearchResult>[];
    final List<String> terms = normalizedQuery
        .split(RegExp(r'\s+'))
        .where((String term) => term.isNotEmpty)
        .toList();
    final List<({NotebookSearchResult result, int score})> matches =
        <({NotebookSearchResult result, int score})>[];
    for (final NotebookSearchResult entry in _entries) {
      final String haystack = _normalize(entry.searchableText);
      if (!terms.every(haystack.contains)) continue;
      final String title = _normalize(entry.title);
      final int score = title == normalizedQuery
          ? 0
          : title.startsWith(normalizedQuery)
              ? 1
              : terms.every(title.contains)
                  ? 2
                  : 3;
      matches.add((result: entry, score: score));
    }
    matches.sort((left, right) {
      final int byScore = left.score.compareTo(right.score);
      if (byScore != 0) return byScore;
      final int byDate =
          right.result.updatedAt.compareTo(left.result.updatedAt);
      if (byDate != 0) return byDate;
      return left.result.title.compareTo(right.result.title);
    });
    return matches.map((match) => match.result).toList(growable: false);
  }

  static String previewFor(NotebookSearchResult result, String query) {
    final String source =
        result.preview?.replaceAll(RegExp(r'\s+'), ' ').trim() ?? '';
    if (source.isEmpty) return result.subtitle;
    final String normalizedSource = _normalize(source);
    final String normalizedQuery = _normalize(query).trim();
    int matchIndex =
        normalizedQuery.isEmpty ? 0 : normalizedSource.indexOf(normalizedQuery);
    if (matchIndex < 0) {
      final String firstTerm = normalizedQuery.split(RegExp(r'\s+')).first;
      matchIndex = normalizedSource.indexOf(firstTerm);
    }
    if (matchIndex < 0) matchIndex = 0;
    final int start = (matchIndex - 36).clamp(0, source.length);
    final int end = (start + 110).clamp(0, source.length);
    return '${start > 0 ? '…' : ''}${source.substring(start, end)}'
        '${end < source.length ? '…' : ''}';
  }
}

String _normalize(String value) {
  String result = value.toLowerCase();
  const Map<String, String> replacements = <String, String>{
    'á': 'a',
    'à': 'a',
    'â': 'a',
    'ã': 'a',
    'ä': 'a',
    'é': 'e',
    'è': 'e',
    'ê': 'e',
    'ë': 'e',
    'í': 'i',
    'ì': 'i',
    'î': 'i',
    'ï': 'i',
    'ó': 'o',
    'ò': 'o',
    'ô': 'o',
    'õ': 'o',
    'ö': 'o',
    'ú': 'u',
    'ù': 'u',
    'û': 'u',
    'ü': 'u',
    'ç': 'c',
    'ñ': 'n',
  };
  replacements.forEach((String accented, String plain) {
    result = result.replaceAll(accented, plain);
  });
  return result;
}
