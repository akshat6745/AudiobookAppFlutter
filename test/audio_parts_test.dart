import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:audiobook_app/models/paragraph_audio.dart';
import 'package:audiobook_app/services/audio_cache_manager.dart';
import 'package:audiobook_app/services/tts/tts_engine.dart';
import 'package:audiobook_app/services/tts/wav_encoder.dart';
import 'package:flutter_test/flutter_test.dart';

/// Speaks every paragraph in [count] parts of 100 characters / 6 s, one part
/// per [step] of real time, reporting [genMs] of work for each.
class _PartsEngine extends TtsEngine {
  _PartsEngine({this.genMs = 3000});
  static const count = 4;
  final int genMs;
  static const step = Duration(milliseconds: 15);
  final spoken = <(String, int)>[];
  int _epoch = 0;
  Future<void> _tail = Future.value();

  @override
  bool get isOnDevice => true;
  @override
  void cancelPending() => _epoch++;
  @override
  Future<bool> isAvailable() async => true;
  @override
  Future<TtsAudio> synthParagraph(
          {required String text,
          required String paragraphVoice,
          required String dialogueVoice}) =>
      throw UnimplementedError();

  @override
  Future<void> synthParts({
    required String text,
    required String paragraphVoice,
    required String dialogueVoice,
    required void Function(TtsPart part) onPart,
    int from = 0,
  }) {
    final epoch = _epoch;
    // One paragraph at a time, like the real worker.
    return _tail = _tail.catchError((_) {}).then((_) async {
      for (var i = from; i < count; i++) {
        await Future<void>.delayed(step);
        if (epoch != _epoch) throw const TtsCancelledException();
        spoken.add((text, i));
        onPart(TtsPart(
          TtsAudio(encodeWavPcm16(Float32List(1200), 24000), 'wav'),
          chars: 100,
          audioMs: 6000,
          genMs: genMs,
          remaining: List.filled(count - 1 - i, 100),
        ));
      }
    });
  }
}

/// A fixed wait is too short when the machine is busy.
Future<void> _until(bool Function() ready) async {
  for (var i = 0; i < 5000 && !ready(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
}

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('parts_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  final paras = List.generate(6, (i) => 'P$i ${'x' * 397}');
  AudioCacheManager make(_PartsEngine e, {int graceMs = 5000}) =>
      AudioCacheManager(
        narratorVoice: 'a',
        dialogueVoice: 'b',
        engine: e,
        cacheDirOverride: tmp,
        config: AudioCacheConfig(
            onDevicePauseGrace: Duration(milliseconds: graceMs)),
      )..setContext('n', 1);
  Future<ParagraphAudioData?> get(AudioCacheManager c, int i) => c.getAudio(
      paragraphIndex: i, paragraphText: paras[i], allParagraphs: paras);
  Future<void> ms(int n) => Future<void>.delayed(Duration(milliseconds: n));

  test('plays after the first part, and the rest keeps arriving', () async {
    final c = make(_PartsEngine());
    final a = (await get(c, 0))!;
    expect((a.parts.length, a.isValid), (1, false));
    expect(a.partsDuration, const Duration(seconds: 24)); // estimated
    await _until(() => a.isValid);
    expect((a.parts.length, a.isValid), (4, true));
    expect(a.partsDuration, const Duration(seconds: 24));
    expect(a.files.every((f) => File(f).existsSync()), isTrue);
    await c.clearCache();
    expect(tmp.listSync(recursive: true).whereType<File>(), isEmpty);
  });

  test('a voice slower than speech holds back until it can finish in time',
      () async {
    final c = make(_PartsEngine(genMs: 8000)); // 8 s of work per 6 s of audio
    final a = (await get(c, 0))!;
    expect(a.parts.length, greaterThan(1));
    await c.clearCache();
  });

  test('faster playback waits for more parts', () async {
    final c = make(_PartsEngine(genMs: 4000))..playbackSpeed = 2;
    expect((await get(c, 0))!.parts.length, greaterThan(1));
    await c.clearCache();
  });

  test('pause stops after the current part; play continues from the next',
      () async {
    final e = _PartsEngine();
    final c = make(e, graceMs: 1);
    final a = (await get(c, 0))!;
    c.setPlaying(a);
    c.setPlaybackActive(false);
    await ms(80);
    final had = a.parts.length;
    expect(had, lessThan(4));
    expect(a.isLoading, isFalse);

    expect(c.continueParagraph(a), isTrue);
    c.setPlaybackActive(true);
    await _until(() => a.isValid);
    expect(a.isValid, isTrue);
    expect(e.spoken.where((s) => s.$1 == paras[0]).map((s) => s.$2),
        [0, 1, 2, 3]); // nothing spoken twice
    // ...and before the next paragraph.
    expect(e.spoken.take(4).map((s) => s.$1), everyElement(paras[0]));
    await c.clearCache();
  });

  test('a part-made preload is taken over, not started again', () async {
    final e = _PartsEngine();
    final c = make(e);
    await get(c, 0);
    await ms(85); // paragraph 0 done, paragraph 1 under way
    final b = (await get(c, 1))!;
    await _until(() => b.isValid);
    expect(b.isValid, isTrue);
    expect(e.spoken.where((s) => s.$1 == paras[1]).map((s) => s.$2),
        [0, 1, 2, 3]);
    await c.clearCache();
  });

  test('a paragraph from an earlier session cannot be continued', () async {
    final c = make(_PartsEngine());
    final a = (await get(c, 0))!;
    c.setPlaying(a);
    c.setContext('n', 2);
    expect(c.continueParagraph(a), isFalse);
    await c.clearCache();
  });

  test('a new voice takes over mid-paragraph without repeating or losing it',
      () async {
    final e = _PartsEngine();
    final c = make(e);
    final a = (await get(c, 0))!;
    c.setPlaying(a);
    final heard = a.parts.length;
    await c.updateVoices('c', 'd');
    await ms(1);
    expect(a.files.every((f) => File(f).existsSync()), isTrue);
    expect(c.continueParagraph(a), isTrue);
    await _until(() => a.isValid);
    expect(a.isValid, isTrue);
    expect(a.parts.length, 4);
    expect(heard, lessThan(4));
    c.setPlaying(null);
    await c.clearCache();
  });

  test('joined WAVs keep every sample', () {
    final one = encodeWavPcm16(Float32List(100), 24000);
    final all = joinWavs([one, one, one]);
    expect(all, encodeWavPcm16(Float32List(300), 24000));
  });
}
