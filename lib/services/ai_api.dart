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

/// A character the listener has met before their current chapter
/// (`GET /ai/cast`, limited by server progress, so spoiler-safe).
class CastMember {
  final String name;
  final String role;
  final List<String> aliases;
  final List<String> facts;
  final int appearances;
  final String? firstChapterLabel;

  const CastMember({
    required this.name,
    this.role = '',
    this.aliases = const [],
    this.facts = const [],
    this.appearances = 0,
    this.firstChapterLabel,
  });

  static List<String> _strings(Object? v) => v is List
      ? [
          for (final x in v)
            if (x is String && x.trim().isNotEmpty) x.trim(),
        ]
      : const [];

  static List<CastMember>? listFromJson(Object? data) {
    if (data is! Map || data['characters'] is! List) return null;
    final out = <CastMember>[
      for (final c in data['characters'] as List)
        if (c is Map &&
            c['name'] is String &&
            (c['name'] as String).trim().isNotEmpty)
          CastMember(
            name: (c['name'] as String).trim(),
            role: (c['role'] as String?)?.trim() ?? '',
            aliases: _strings(c['aliases']),
            facts: _strings(c['facts']),
            appearances: (c['appearances'] as int?) ?? 0,
            firstChapterLabel: c['firstChapterLabel'] as String?,
          ),
    ];
    return out.isEmpty ? null : out;
  }

  bool matches(String query) {
    final q = query.trim().toLowerCase();
    return q.isEmpty ||
        [name, role, ...aliases].any((s) => s.toLowerCase().contains(q));
  }
}

/// One question and its answer, also sent back as history for follow-ups.
class AskTurn {
  final String question;
  final String? answer;
  final String? source;
  final List<String> chapterLabels;
  final String? error;

  /// Asked with spoilers on: never sent as history once they're off.
  final bool spoilers;

  const AskTurn(
    this.question, {
    this.answer,
    this.source,
    this.chapterLabels = const [],
    this.error,
    this.spoilers = false,
  });

  bool get pending => answer == null && error == null;

  /// "Based on chapters 3 and 5" / "From the character notes".
  String get sourceNote {
    final from = chapterLabels.isEmpty
        ? ''
        : chapterLabels.length == 1
        ? chapterLabels.first
        : '${chapterLabels.sublist(0, chapterLabels.length - 1).join(', ')} and ${chapterLabels.last}';
    if (source == 'glossary') {
      return from.isEmpty
          ? 'From the character notes'
          : 'From the character notes · $from';
    }
    return from.isEmpty ? 'Based on the story so far' : 'Based on $from';
  }
}

/// The server refused or failed a question; [message] is safe to show.
class AskError implements Exception {
  AskError(this.message);
  final String message;
  @override
  String toString() => message;
}

class AiApi {
  AiApi([Dio? client]) : _dio = client ?? apiClient;
  final Dio _dio;

  /// The recap, or null when there is none: AI off on the server (404), not
  /// analysed yet (204), offline, or an older backend.
  Future<Recap?> getRecap(String novelSlug) async {
    try {
      final res = await _dio.get(
        '/ai/recap',
        queryParameters: {'novel': novelSlug},
      );
      if (res.statusCode != 200) return null;
      return Recap.fromJson(res.data);
    } catch (_) {
      return null;
    }
  }

  /// Features the server has switched on (`recap`, `ask`, ...). Empty when
  /// offline or on an older backend, so AI UI stays hidden.
  Future<Set<String>> getFeatures() async {
    try {
      final res = await _dio.get('/ai/status');
      final f = res.data is Map ? (res.data as Map)['features'] : null;
      return f is List
          ? {
              for (final x in f)
                if (x is String) x,
            }
          : const {};
    } catch (_) {
      return const {};
    }
  }

  /// Characters met so far, or null when none are known / AI is off.
  Future<List<CastMember>?> getCast(String novelSlug) async {
    try {
      final res = await _dio.get(
        '/ai/cast',
        queryParameters: {'novel': novelSlug},
      );
      if (res.statusCode != 200) return null;
      return CastMember.listFromJson(res.data);
    } catch (_) {
      return null;
    }
  }

  /// Ask about the story so far. [history] is the last few answered turns.
  /// [spoilers]: the listener chose answers from the whole book.
  Future<AskTurn> ask(
    String novelSlug,
    String question,
    List<AskTurn> history, {
    bool spoilers = false,
  }) async {
    try {
      final res = await _dio.post(
        '/ai/ask',
        data: {
          'novel': novelSlug,
          'question': question,
          'history': [
            for (final t in history)
              if (t.answer != null)
                {'question': t.question, 'answer': t.answer},
          ],
          'spoilers': spoilers,
        },
        options: Options(receiveTimeout: const Duration(seconds: 120)),
      );
      final d = res.data;
      if (d is! Map || d['answer'] is! String) {
        throw AskError("Couldn't get an answer.");
      }
      return AskTurn(
        question,
        answer: (d['answer'] as String).trim(),
        source: d['source'] as String?,
        chapterLabels: CastMember._strings(d['chapterLabels']),
        spoilers: spoilers,
      );
    } on DioException catch (e) {
      final detail = e.response?.data is Map
          ? (e.response!.data as Map)['detail']
          : null;
      throw AskError(
        detail is String
            ? detail
            : "Couldn't reach the story. Check your connection.",
      );
    }
  }
}

final aiApi = AiApi();
