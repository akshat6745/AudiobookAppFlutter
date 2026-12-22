import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/chapter.dart';
import '../providers/playback_coordinator.dart';
import '../services/chapter_api.dart';

/// How the book itself names a chapter. The app's own numbers count the
/// cover, contents and preface, so its "chapter 6" is often the book's
/// chapter 4; people should see the book's.
class ChapterName {
  /// The book's number, or null when it has none ("Prologue", "Contents").
  final int? number;

  /// What the chapter is called, without its number. May be empty.
  final String title;
  final int _fallback;

  const ChapterName._(this.number, this.title, this._fallback);

  factory ChapterName.of(Chapter c) =>
      ChapterName.parse(c.chapterTitle, c.chapterNumber);

  factory ChapterName.parse(String raw, int appNumber) {
    final t = raw.trim();
    ChapterName named(int? n, String rest) =>
        ChapterName._(n, _calm(rest.trim()), appNumber);
    if (appNumber == PlaybackCoordinator.recapChapterNumber) {
      return ChapterName._(null, t, appNumber);
    }
    final m = _chapterFirst.firstMatch(t) ?? _numberFirst.firstMatch(t);
    final n = m == null ? null : _number(m[1]!);
    if (n != null) return named(n, m![2]!);
    // Some e-books run a caption into the heading: "… like it. CHAPTER II."
    final last = _chapterLast.firstMatch(t);
    final ln = last == null ? null : _number(last[1]!);
    if (ln != null) return named(ln, '');
    return named(null, t);
  }

  /// "Chapter 4", or the title when the book gives no number.
  String get short => number != null
      ? 'Chapter $number'
      : title.isNotEmpty
          ? title
          : 'Chapter $_fallback';

  /// "Down the Rabbit-Hole", or [short] when there is no title.
  String get name => title.isNotEmpty ? title : short;

  static final _chapterFirst = RegExp(
      r'^chapter\s+(\d+|[ivxlcdm]+)(?![a-z0-9])[\s.:,\-–—]*(.*)$',
      caseSensitive: false,
      dotAll: true);
  static final _numberFirst =
      RegExp(r'^(\d+|[IVXLCDM]+)(?:[.:]\s*|$)(.*)$', dotAll: true);
  static final _chapterLast = RegExp(r'\bchapter\s+(\d+|[ivxlcdm]+)\.?$',
      caseSensitive: false);

  static final _romanNumber = RegExp(
      r'^M{0,3}(CM|CD|D?C{0,3})(XC|XL|L?X{0,3})(IX|IV|V?I{0,3})$',
      caseSensitive: false);

  static int? _number(String s) {
    final n = int.tryParse(s);
    if (n != null) return n;
    if (!_romanNumber.hasMatch(s)) return null; // "Civil", "mild"
    const v = {'i': 1, 'v': 5, 'x': 10, 'l': 50, 'c': 100, 'd': 500, 'm': 1000};
    var total = 0, prev = 0;
    for (final ch in s.toLowerCase().split('').reversed) {
      final x = v[ch];
      if (x == null) return null;
      total += x < prev ? -x : x;
      if (x > prev) prev = x;
    }
    return total > 0 ? total : null;
  }

  static const _small = {
    'a', 'an', 'and', 'as', 'at', 'by', 'for', 'from', 'in', 'of', 'on', //
    'or', 'the', 'to', 'with',
  };
  static final _word = RegExp(r"[A-Za-z]+(?:[’'][A-Za-z]+)*");
  static final _roman = RegExp(r'^X{0,3}(IX|IV|V?I{0,3})$');

  /// Many old e-books SHOUT their titles; set those in ordinary title case.
  static String _calm(String s) {
    final up = RegExp('[A-Z]').allMatches(s).length;
    final low = RegExp('[a-z]').allMatches(s).length;
    if (up < 4 || up < low * 2) return s;
    var first = true;
    return s.replaceAllMapped(_word, (m) {
      final w = m[0]!;
      final start = first;
      first = false;
      final l = w.toLowerCase();
      if (w.length == 1 || w != w.toUpperCase() || _roman.hasMatch(w)) return w;
      if (!start && _small.contains(l)) return l;
      return l[0].toUpperCase() + l.substring(1);
    });
  }
}

/// The server's page size for chapter lists.
const _pageSize = 100;

final _chapterPageProvider = FutureProvider.autoDispose
    .family<List<Chapter>, (String, int)>((ref, key) async {
  final res = await chapterApi.getChaptersList(key.$1, page: key.$2);
  ref.keepAlive(); // only successes are kept
  return res.chapters;
});

/// A chapter's real title and length, for places that only know its number
/// (the saved position). Null while loading, offline or unknown.
final chapterInfoProvider =
    Provider.autoDispose.family<Chapter?, (String, int)>((ref, key) {
  final (slug, number) = key;
  final page = ref
      .watch(_chapterPageProvider((slug, (number - 1) ~/ _pageSize + 1)))
      .valueOrNull;
  for (final c in page ?? const <Chapter>[]) {
    if (c.chapterNumber == number) return c;
  }
  return null;
});
