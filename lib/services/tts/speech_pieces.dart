import 'dual_voice_segmenter.dart';

/// Pieces aim for this many characters (about 7 s of speech): long enough to
/// sound natural, short enough that the first one is ready quickly.
const _target = 120;

/// The first piece decides how soon narration starts, so its sentence is
/// split at a clause sooner than others.
const _firstTarget = 80;
const _longFirstSentence = 70;

/// Work the voice does per piece whatever its length (measured on the phone:
/// 42 characters took 2.25 s, 109 took 3.8 s).
const pieceOverheadMs = 800;

/// A sentence longer than this is also split at a clause ( ; : — , ).
const _longSentence = 220;

final _sentenceEnd = RegExp(r'''[.!?…]+["'”’)\]]*\s+(?=["'“‘(\[]?[A-Z0-9])''');

/// A full stop after one of these doesn't end the sentence.
final _abbreviation = RegExp(
    r'(?:^|[\s("“‘])(?:Mr|Mrs|Ms|Dr|St|Prof|Sr|Jr|Capt|Col|Gen|Lt|Sgt|Rev|Hon|Messrs|No|Vol|vs|etc|[A-Z])\.\s+$');

/// Splits a paragraph into the pieces the on-device voice speaks one after
/// the other. Always the same for the same text, so generation can stop
/// after any piece and continue later from the next.
List<VoiceSegment> planSpeechPieces(String text) {
  final out = <VoiceSegment>[];
  for (final seg in DualVoiceSegmenter.segment(text)) {
    var piece = '';
    void flush() {
      if (piece.trim().isNotEmpty) {
        out.add(VoiceSegment(piece.trim(), seg.isDialogue));
      }
      piece = '';
    }

    for (final s in _sentences(seg.text).expand((s) => _clauses(
        s, out.isEmpty && piece.isEmpty ? _longFirstSentence : _longSentence))) {
      final target = out.isEmpty ? _firstTarget : _target;
      if (piece.isNotEmpty && piece.length + s.length > target) flush();
      piece += s;
    }
    flush();
  }
  return out;
}

List<String> _sentences(String text) {
  final out = <String>[];
  var start = 0;
  for (final m in _sentenceEnd.allMatches(text)) {
    if (_abbreviation.hasMatch(text.substring(start, m.end))) continue;
    out.add(text.substring(start, m.end));
    start = m.end;
  }
  if (start < text.length) out.add(text.substring(start));
  return out;
}

List<String> _clauses(String sentence, int limit) {
  if (sentence.length <= limit) return [sentence];
  final out = <String>[];
  var rest = sentence;
  // The opening clause may be short; the pieces after it are full size.
  if (limit < _longSentence) {
    final cut = _breakIn(rest, RegExp(r'[,;:—]\s*'), min: 25, max: limit);
    if (cut != null) {
      out.add(rest.substring(0, cut));
      rest = rest.substring(cut);
    }
  }
  while (rest.length > _longSentence) {
    final cut = _breakIn(rest, RegExp(r'[;:—]\s*')) ??
        _breakIn(rest, RegExp(r',\s+'));
    if (cut == null) break;
    out.add(rest.substring(0, cut));
    rest = rest.substring(cut);
  }
  out.add(rest);
  return out;
}

/// The last [mark] that leaves a sensible piece on both sides.
int? _breakIn(String s, RegExp mark, {int min = 50, int max = _target + 40}) {
  int? best;
  for (final m in mark.allMatches(s)) {
    if (m.end > max || s.length - m.end < 25) break;
    if (m.end >= min) best = m.end;
  }
  return best;
}

/// How long playback must still wait so that it reaches the end without
/// catching up with the voice: [readyMs] of audio exists, [remaining] pieces
/// (characters each) are still to be generated, each taking
/// [pieceOverheadMs] plus [genMsPerChar]. Null while nothing is ready.
Duration? speechStartDelay({
  required int readyMs,
  required List<int> remaining,
  required double genMsPerChar,
  required double audioMsPerChar,
  double speed = 1,
}) {
  if (readyMs <= 0) return null;
  // A piece can take a little longer than the last ones did.
  const margin = 1.1;
  var heardUntil = readyMs / speed;
  var clock = 0.0;
  var late = 0.0;
  for (final chars in remaining) {
    clock += (pieceOverheadMs + chars * genMsPerChar) * margin;
    if (clock - heardUntil > late) late = clock - heardUntil;
    heardUntil += chars * audioMsPerChar / speed;
  }
  return Duration(milliseconds: late.round());
}
