import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/audio_providers.dart';

/// Listening times are estimates: audio is made paragraph by paragraph, so a
/// chapter's exact length isn't known until it has been played.
const _wordsPerMinute = 160;
const _charsPerMinute = 900;

/// "14 min", "1 h 5 min"; never below a minute.
String minutesLabel(double minutes) {
  final m = minutes.round().clamp(1, 1 << 30);
  if (m < 60) return '$m min';
  final h = m ~/ 60, r = m % 60;
  return r == 0 ? '$h h' : '$h h $r min';
}

double minutesForWords(int words, [double speed = 1]) =>
    words / _wordsPerMinute / speed;

/// Maps a chapter's paragraphs onto one line from 0 to 1, by text length.
class ChapterTimeline {
  ChapterTimeline(this.content) {
    var at = 0;
    for (final p in content) {
      _starts.add(at);
      at += p.length;
    }
    _total = at;
  }

  final List<String> content;
  final _starts = <int>[];
  late final int _total;

  double get minutes => _total / _charsPerMinute;

  /// Where paragraph [index] is, [progress] (0–1) of the way through it.
  double fractionAt(int index, [double progress = 0]) {
    if (_total == 0 || index < 0 || index >= content.length) return 0;
    return ((_starts[index] + content[index].length * progress) / _total)
        .clamp(0.0, 1.0);
  }

  /// The paragraph at [fraction] of the chapter.
  int indexAt(double fraction) {
    final c = (fraction * _total).floor();
    var lo = 0, hi = content.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (_starts[mid] <= c) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return lo;
  }

  String leftLabel(double fraction, double speed) =>
      '${minutesLabel(minutes * (1 - fraction) / speed)} left';

  /// One height (0–1) per bar: the length of the sentence at that point, so
  /// the line has the rhythm of the text itself.
  List<double> bars(int count) {
    if (_total == 0) return List.filled(count, 0.2);
    return [
      for (var i = 0; i < count; i++)
        _sentenceHeight(((i + 0.5) / count * _total).floor()),
    ];
  }

  static const _stops = {'.', '!', '?', ';', '।'};

  double _sentenceHeight(int char) {
    final p = indexAt(char / _total);
    final text = content[p];
    if (text.isEmpty) return 0.2;
    final at = (char - _starts[p]).clamp(0, text.length - 1);
    var a = at, b = at;
    while (a > 0 && !_stops.contains(text[a - 1])) {
      a--;
    }
    while (b < text.length && !_stops.contains(text[b])) {
      b++;
    }
    return 0.2 + 0.8 * ((b - a) / 220).clamp(0.0, 1.0);
  }
}

/// The loaded chapter's timeline (rebuilt only when its text changes).
final chapterTimelineProvider = Provider<ChapterTimeline>((ref) =>
    ChapterTimeline(ref.watch(audioStateProvider.select((s) => s.content))));
