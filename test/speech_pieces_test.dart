import 'package:audiobook_app/services/tts/dual_voice_segmenter.dart';
import 'package:audiobook_app/services/tts/speech_pieces.dart';
import 'package:flutter_test/flutter_test.dart';

String _flat(Iterable<VoiceSegment> s) =>
    s.map((e) => e.text).join(' ').replaceAll(RegExp(r'\s+'), ' ');

void main() {
  const heights =
      'Yesterday afternoon set in misty and cold. I had half a mind to spend '
      'it by my study fire, instead of wading through heath and mud to '
      'Wuthering Heights. On coming up from dinner, however, (N.B.—I dine '
      'between twelve and one o’clock; the housekeeper, a matronly lady, '
      'taken as a fixture along with the house, could not, or would not, '
      'comprehend my request that I might be served at five)—on mounting the '
      'stairs with this lazy intention, and stepping into the room, I saw a '
      'servant-girl on her knees surrounded by brushes and coal-scuttles, and '
      'raising an infernal dust as she extinguished the flames with heaps of '
      'cinders.';

  test('no words are lost, and no piece is long', () {
    final p = planSpeechPieces(heights);
    expect(_flat(p).replaceAll(' ', ''), heights.replaceAll(' ', ''));
    expect(p.first.text, 'Yesterday afternoon set in misty and cold.');
    expect(p.map((e) => e.text.length), everyElement(lessThanOrEqualTo(220)));
  });

  test('voices stay separate and abbreviations do not split', () {
    final p = planSpeechPieces(
        'Mr. Lockwood met Dr. J. Smith. “Is Mrs. Dean in?” he asked.');
    expect(p.map((s) => (s.text, s.isDialogue)), [
      ('Mr. Lockwood met Dr. J. Smith.', false),
      ('Is Mrs. Dean in?', true),
      ('he asked.', false),
    ]);
  });

  test('the opening clause is spoken first, so narration starts sooner', () {
    final p = planSpeechPieces('On coming up from dinner, however, I mounted '
        'the stairs with this lazy intention and stepped into the room.');
    expect(p.first.text, 'On coming up from dinner, however,');
    expect(p.length, 2);
  });

  test('a long sentence without any break stays whole', () {
    final s = '${List.filled(60, 'word').join(' ')}.';
    expect(planSpeechPieces(s).single.text, s);
  });

  group('speechStartDelay', () {
    int? wait(int ready, List<int> left, {double speed = 1}) =>
        speechStartDelay(
                readyMs: ready,
                remaining: left,
                genMsPerChar: 25,
                audioMsPerChar: 60,
                speed: speed)
            ?.inMilliseconds;

    test('waits only as long as the next piece would be late', () {
      expect(wait(2500, [100]), ((800 + 100 * 25) * 1.1 - 2500).round());
      expect(wait(9000, [120, 120, 120]), 0);
    });
    test('nothing ready never starts; everything ready always does', () {
      expect(wait(0, []), isNull);
      expect(wait(500, []), 0);
    });
    test('faster playback needs a longer head start', () {
      expect(wait(9000, List.filled(8, 120)), 0);
      expect(wait(9000, List.filled(8, 120), speed: 2), greaterThan(0));
    });
  });
}
