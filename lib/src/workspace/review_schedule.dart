import '../model/workspace_record.dart';

enum ReviewRating { again, hard, easy }

class ReviewSchedule {
  static WorkspaceRecord? progressFor(
          WorkspaceRecord card, List<WorkspaceRecord> records) =>
      records
          .where((r) => !r.deleted && r.id == 'review-progress-${card.id}')
          .firstOrNull;

  static DateTime dueAt(WorkspaceRecord? progress) =>
      DateTime.tryParse(progress?.data['dueAt'] as String? ?? '')?.toUtc() ??
      DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

  static WorkspaceRecord rate(WorkspaceRecord card, WorkspaceRecord? previous,
      ReviewRating rating, DateTime now) {
    final old =
        (previous?.data['intervalDays'] as num? ?? 0).toInt().clamp(0, 365);
    final days = switch (rating) {
      ReviewRating.again => 0,
      ReviewRating.hard => old == 0 ? 1 : (old * 1.2).ceil().clamp(1, 365),
      ReviewRating.easy => old == 0 ? 3 : (old * 2.5).ceil().clamp(3, 365),
    };
    final instant = now.toUtc();
    return WorkspaceRecord(
        id: 'review-progress-${card.id}',
        kind: 'review-progress',
        title: card.title,
        notebookId: card.notebookId,
        pageId: card.pageId,
        updatedAt: instant,
        data: {
          'cardId': card.id,
          'rating': rating.name,
          'intervalDays': days,
          'reviewedAt': instant.toIso8601String(),
          'dueAt': instant
              .add(rating == ReviewRating.again
                  ? const Duration(minutes: 10)
                  : Duration(days: days))
              .toIso8601String(),
          'reviews': ((previous?.data['reviews'] as num?)?.toInt() ?? 0) + 1
        });
  }

  static List<WorkspaceRecord> dueCards(
          List<WorkspaceRecord> records, DateTime now,
          {required Set<String> existingPageIds}) =>
      records
          .where((r) =>
              !r.deleted &&
              r.kind == 'review' &&
              existingPageIds.contains(r.pageId) &&
              !dueAt(progressFor(r, records)).isAfter(now.toUtc()))
          .toList();
}
