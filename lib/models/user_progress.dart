/// One row of server-side reading progress.
class UserProgress {
  final String novelName;
  final int lastChapterRead;

  /// 0-based index into the chapter's backend `content` paragraphs (the
  /// chapter title is NOT counted). Null = start of chapter, or a backend
  /// that predates paragraph tracking.
  final int? lastParagraphIndex;

  /// Server clock (D1 `datetime('now')`, UTC). Only compared against other
  /// server timestamps, never against the device clock.
  final DateTime? lastReadDate;

  const UserProgress({
    required this.novelName,
    required this.lastChapterRead,
    this.lastParagraphIndex,
    this.lastReadDate,
  });

  factory UserProgress.fromJson(Map<String, dynamic> json) => UserProgress(
        novelName: json['novelName'] as String? ?? '',
        lastChapterRead: (json['lastChapterRead'] as num?)?.toInt() ?? 0,
        lastParagraphIndex: (json['lastParagraphIndex'] as num?)?.toInt(),
        lastReadDate: json['lastReadDate'] != null
            ? DateTime.tryParse(json['lastReadDate'] as String)
            : null,
      );
}
