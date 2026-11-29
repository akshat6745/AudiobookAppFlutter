/// A paragraph the user saved, stored on the server (`/user/passages`).
class SavedPassage {
  final String id;
  final String novelSlug;
  final int chapterNumber;

  /// Backend index: 0-based into chapter content, title not counted.
  /// App (reader) index is this + 1.
  final int paragraphIndex;
  final String text;
  final DateTime? createdAt;

  const SavedPassage({
    required this.id,
    required this.novelSlug,
    required this.chapterNumber,
    required this.paragraphIndex,
    required this.text,
    this.createdAt,
  });

  int get readerIndex => paragraphIndex + 1;

  factory SavedPassage.fromJson(Map<String, dynamic> j) => SavedPassage(
        id: j['id'].toString(),
        novelSlug: j['novelName'] as String? ?? '',
        chapterNumber: (j['chapterNumber'] as num).toInt(),
        paragraphIndex: (j['paragraphIndex'] as num).toInt(),
        text: j['text'] as String? ?? '',
        createdAt: j['createdAt'] != null
            ? DateTime.tryParse(j['createdAt'] as String)
            : null,
      );
}
