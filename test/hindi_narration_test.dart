import 'dart:io';
import 'dart:typed_data';

import 'package:audiobook_app/services/audio_cache_manager.dart';
import 'package:audiobook_app/services/tts/hindi_voices.dart';
import 'package:audiobook_app/services/tts/tts_engine.dart';
import 'package:audiobook_app/services/tts/wav_encoder.dart';
import 'package:flutter_test/flutter_test.dart';

class _RecordingEngine extends TtsEngine {
  final List<(String text, String narrator, String dialogue)> calls = [];

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<TtsAudio> synthParagraph({
    required String text,
    required String paragraphVoice,
    required String dialogueVoice,
  }) async {
    calls.add((text, paragraphVoice, dialogueVoice));
    return TtsAudio(encodeWavPcm16(Float32List(2400), 24000), 'wav');
  }
}

void main() {
  group('isMostlyDevanagari', () {
    test('Hindi text', () {
      expect(isMostlyDevanagari('तपस्वी वाल्मीकिजीने नारदजीसे पूछा'), isTrue);
    });
    test('English text', () {
      expect(isMostlyDevanagari('Chapter 1: The Beginning'), isFalse);
    });
    test('mixed text goes by the majority script', () {
      expect(isMostlyDevanagari('Ramayana रामायण की कथा'), isTrue);
      expect(isMostlyDevanagari('The word राम means Rama'), isFalse);
    });
    test('numbers and punctuation only', () {
      expect(isMostlyDevanagari('१२ — 34 !'), isFalse);
    });
  });

  group('chapterTitleLine', () {
    test('English titles keep the Chapter prefix', () {
      expect(chapterTitleLine(3, 'The Storm'), 'Chapter 3: The Storm');
    });
    test('Hindi titles are spoken as-is', () {
      expect(
        chapterTitleLine(6, 'बालकाण्ड, सर्ग १: नारदजीका वाल्मीकि मुनिको'),
        'बालकाण्ड, सर्ग १: नारदजीका वाल्मीकि मुनिको',
      );
    });
  });

  group('AudioCacheManager Hindi routing', () {
    late Directory tmp;
    late _RecordingEngine main;
    late _RecordingEngine hindi;
    late AudioCacheManager cache;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('hindi_narration_');
      main = _RecordingEngine();
      hindi = _RecordingEngine();
      cache = AudioCacheManager(
        narratorVoice: 'am_michael',
        dialogueVoice: 'af_heart',
        engine: main,
        hindiEngine: hindi,
        cacheDirOverride: tmp,
      );
      cache.setContext('novel', 1);
    });

    tearDown(() => tmp.deleteSync(recursive: true));

    test(
      'English paragraphs use the active engine and English voices',
      () async {
        const p = ['Chapter 1: Start', 'He said "hello" and left.'];
        await cache.getAudio(
          paragraphIndex: 1,
          paragraphText: p[1],
          allParagraphs: p,
        );
        expect(main.calls.single, (p[1], 'am_michael', 'af_heart'));
        expect(hindi.calls, isEmpty);
      },
    );

    test(
      'Hindi paragraphs use the online engine and the Hindi voice for both roles',
      () async {
        const p = ['बालकाण्ड, सर्ग १', 'तपस्वी वाल्मीकिजीने नारदजीसे पूछा।'];
        await cache.getAudio(
          paragraphIndex: 1,
          paragraphText: p[1],
          allParagraphs: p,
        );
        expect(hindi.calls.first, (
          p[1],
          kDefaultHindiVoice,
          kDefaultHindiVoice,
        ));
        expect(main.calls.where((c) => c.$1 == p[1]), isEmpty);
      },
    );

    test('changing the Hindi voice is used for the next synthesis', () async {
      const p = ['बालकाण्ड, सर्ग १', 'तपस्वी वाल्मीकिजीने नारदजीसे पूछा।'];
      await cache.updateHindiVoice('hi-IN-MadhurNeural');
      await cache.getAudio(
        paragraphIndex: 1,
        paragraphText: p[1],
        allParagraphs: p,
      );
      expect(hindi.calls.first.$2, 'hi-IN-MadhurNeural');
    });
  });
}
