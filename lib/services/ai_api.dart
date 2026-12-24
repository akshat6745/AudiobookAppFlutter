import 'package:dio/dio.dart';

import '../lumen/chapter_names.dart';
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

  /// "Chapter 4": the book's own number, not the app's.
  String get label => ChapterName.parse(title ?? '', chapterNumber).short;
}

/// Summaries of the chapters just before the listener's server position.
/// The server decides the position, so this never runs ahead of the reader.
class Recap {
  final int currentChapter;
  final List<RecapChapter> chapters;

  /// The current chapter's parts that end before the saved paragraph.
  final List<String> soFar;

  const Recap({
    required this.currentChapter,
    required this.chapters,
    this.soFar = const [],
  });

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
            title: _as<String>(c['title']),
            summary: (c['summary'] as String).trim(),
          ),
    ];
    final current = data['soFar'];
    final soFar = _strings(current is Map ? current['sections'] : null);
    if (chapters.isEmpty && soFar.isEmpty) return null;
    return Recap(
      currentChapter: _as<int>(data['currentChapter']) ?? 0,
      chapters: chapters,
      soFar: soFar,
    );
  }

  /// What the narrator reads: an opening line, one summary per chapter, then
  /// what has happened in the chapter they stopped in.
  List<String> narrationLines(String bookTitle) => [
    'Previously, in $bookTitle.',
    for (final c in chapters) c.summary,
    if (soFar.isNotEmpty) 'So far in this chapter.',
    ...soFar,
  ];

  /// "Recap of Chapter 3 to Chapter 5", for the button's tooltip.
  String get description => switch (chapters.length) {
    0 => 'Recap of this chapter so far',
    1 => 'Recap of ${chapters.first.label}',
    _ => 'Recap of ${chapters.first.label} to ${chapters.last.label}',
  };
}

/// Null instead of an error when the server sends another type.
T? _as<T>(Object? v) => v is T ? v : null;

List<String> _strings(Object? v) => v is List
    ? [
        for (final x in v)
          if (x is String && x.trim().isNotEmpty) x.trim(),
      ]
    : const [];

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

  static List<CastMember>? listFromJson(Object? data) {
    if (data is! Map || data['characters'] is! List) return null;
    final out = <CastMember>[
      for (final c in data['characters'] as List)
        if (c is Map &&
            c['name'] is String &&
            (c['name'] as String).trim().isNotEmpty)
          CastMember(
            name: (c['name'] as String).trim(),
            role: _as<String>(c['role'])?.trim() ?? '',
            aliases: _strings(c['aliases']),
            facts: _strings(c['facts']),
            appearances: _as<int>(c['appearances']) ?? 0,
            firstChapterLabel: _as<String>(c['firstChapterLabel']),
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

/// What the server offers this account (`GET /ai/status`).
class AiStatus {
  /// Features switched on (`recap`, `ask`, ...).
  final Set<String> features;

  /// Free questions left today; null when there is no daily number to show.
  final int? freeAsksLeft;

  /// Questions a day on this plan; 0 = Ask is part of Pro only.
  final int? askDailyLimit;

  const AiStatus({
    this.features = const {},
    this.freeAsksLeft,
    this.askDailyLimit,
  });

  /// No questions left on this plan.
  bool get needsPro => askDailyLimit == 0 || freeAsksLeft == 0;

  static AiStatus? fromJson(Object? data) {
    if (data is! Map) return null;
    final left = data['free_asks_left'];
    final limit = data['ask_daily_limit'];
    return AiStatus(
      features: _strings(data['features']).toSet(),
      freeAsksLeft: left is int ? left : null,
      askDailyLimit: limit is int ? limit : null,
    );
  }
}

/// How much of one book has been analysed (recaps, characters).
class BookAnalysis {
  final int analysed;
  final int active;
  const BookAnalysis({required this.analysed, this.active = 0});

  /// A few chapters (a blank title page) can be missing from a finished book.
  static const _doneShare = 0.95;

  /// One quiet line for the book page; null when there is nothing to say.
  String? label(int? chapterCount) {
    final of = chapterCount == null ? '' : ' of $chapterCount';
    if (active > 0) return 'Preparing recaps · $analysed$of chapters';
    if (analysed == 0) return null;
    if (chapterCount == null || analysed >= chapterCount * _doneShare) {
      return 'Recaps and characters ready';
    }
    return 'Recaps for $analysed$of chapters';
  }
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

  /// What the server offers this account. Throws when it can't be reached,
  /// so the last known answer is kept.
  Future<AiStatus> getStatus() async {
    final res = await _dio.get('/ai/status');
    return AiStatus.fromJson(res.data) ?? const AiStatus();
  }

  /// Analysis progress per book id; empty when AI is off or offline.
  Future<Map<String, BookAnalysis>> getAnalysis() async {
    try {
      final res = await _dio.get('/ai/analysis');
      final novels = res.data is Map ? (res.data as Map)['novels'] : null;
      if (novels is! Map) return const {};
      return {
        for (final MapEntry(:key, :value) in novels.entries)
          if (key is String && value is Map)
            key: BookAnalysis(
              analysed: _as<int>(value['analysed']) ?? 0,
              active: _as<int>(value['active']) ?? 0,
            ),
      };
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
        source: _as<String>(d['source']),
        chapterLabels: _strings(d['chapterLabels']),
        spoilers: spoilers,
      );
    } on DioException catch (e) {
      final detail = e.response?.data is Map
          ? (e.response!.data as Map)['detail']
          : null;
      throw AskError(
        // A 500 carries the exception's own text: not for readers.
        e.response?.statusCode == 500
            ? "Couldn't get an answer. Please try again."
            : detail is String
            ? detail
            : "Couldn't reach the story. Check your connection.",
      );
    }
  }
}

final aiApi = AiApi();
