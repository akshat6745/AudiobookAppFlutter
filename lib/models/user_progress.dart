/// One row of server-side reading progress.
class UserProgress {
  final String novelName;
  final int lastChapterRead;

  /// 0-based index into the chapter's backend `content` paragraphs (the
  /// chapter title is NOT counted). Null = start of chapter, or a backend
  /// that predates paragraph tracking.
  final int? lastParagraphIndex;

  /// Server clock (D1 `datetime('now')`), always UTC.
  final DateTime? lastReadDate;

  /// D1 writes `2026-11-30 07:13:59` with no zone; Dart would read that as
  /// local time. The server clock is UTC, so pin it.
  static DateTime? parseServerTime(Object? raw) {
    if (raw is! String || raw.trim().isEmpty) return null;
    var s = raw.trim();
    final hasZone = RegExp(r'(Z|[+-]\d\d:?\d\d)$').hasMatch(s);
    if (!hasZone) s = '${s.replaceFirst(' ', 'T')}Z';
    return DateTime.tryParse(s)?.toUtc();
  }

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
        lastReadDate: parseServerTime(json['lastReadDate']),
      );
}
