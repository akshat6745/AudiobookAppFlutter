import 'package:dio/dio.dart';

import 'api_client.dart';

/// One chapter's stored summary from `GET /ai/recap`.
class RecapChapter {
  final int chapterNumber;
  final String? title;
  final String summary;

  const RecapChapter({
    required this.chapterNumber,
    required this.summary,
    this.title,
  });
}

/// Summaries of the chapters just before the listener's server position.
/// The server decides the position, so this never runs ahead of the reader.
class Recap {
  final int currentChapter;
  final List<RecapChapter> chapters;

  const Recap({required this.currentChapter, required this.chapters});

  static Recap? fromJson(Object? data) {
    if (data is! Map) return null;
    final raw = data['chapters'];
    if (raw is! List) return null;
    final chapters = <RecapChapter>[
      for (final c in raw)
        if (c is Map &&
            c['chapterNumber'] is int &&
            c['summary'] is String &&
            (c['summary'] as String).trim().isNotEmpty)
          RecapChapter(
            chapterNumber: c['chapterNumber'] as int,
            title: c['title'] as String?,
            summary: (c['summary'] as String).trim(),
          ),
    ];
    if (chapters.isEmpty) return null;
    return Recap(
      currentChapter: (data['currentChapter'] as int?) ?? 0,
      chapters: chapters,
    );
  }

  /// What the narrator reads: an opening line, then one summary per chapter.
  List<String> narrationLines(String bookTitle) => [
        'Previously, in $bookTitle.',
        for (final c in chapters) c.summary,
      ];
}

class AiApi {
  AiApi([Dio? client]) : _dio = client ?? apiClient;
  final Dio _dio;

  /// The recap, or null when there is none: AI off on the server (404), not
  /// analysed yet (204), offline, or an older backend.
  Future<Recap?> getRecap(String novelSlug) async {
    try {
      final res = await _dio.get('/ai/recap',
          queryParameters: {'novel': novelSlug});
      if (res.statusCode != 200) return null;
      return Recap.fromJson(res.data);
    } catch (_) {
      return null;
    }
  }
}

final aiApi = AiApi();
