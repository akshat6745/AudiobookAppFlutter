import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:audiobook_app/models/paragraph_audio.dart';
import 'package:audiobook_app/services/audio_cache_manager.dart';
import 'package:audiobook_app/services/tts/tts_engine.dart';
import 'package:audiobook_app/services/tts/wav_encoder.dart';
import 'package:flutter_test/flutter_test.dart';

/// Fails every paragraph except those in [ok] (a dead server / no network).
class _FailingEngine extends TtsEngine {
  _FailingEngine(this.ok);
  final Set<String> ok;
  int calls = 0;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<TtsAudio> synthParagraph({
    required String text,
    required String paragraphVoice,
    required String dialogueVoice,
  }) async {
    calls++;
    await Future<void>.delayed(const Duration(milliseconds: 1));
    if (!ok.contains(text)) throw StateError('server down');
    return TtsAudio(encodeWavPcm16(Float32List(2400), 24000), 'wav');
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
  setUp(() => tmp = Directory.systemTemp.createTempSync('cache_load_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  test('a failing preload is not retried in a tight loop', () async {
    final paras = List.generate(10, (i) => 'P$i ${'x' * 96}');
    final engine = _FailingEngine({paras[0]});
    final cache = AudioCacheManager(
      narratorVoice: 'a',
      dialogueVoice: 'b',
      engine: engine,
      cacheDirOverride: tmp,
      config: const AudioCacheConfig(preloadCharacterThreshold: 500),
    );
    cache.setContext('n', 1);
    await cache.getAudio(
        paragraphIndex: 0, paragraphText: paras[0], allParagraphs: paras);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(engine.calls, lessThanOrEqualTo(1 + 5));
    await cache.clearCache();
  });

  group('on-device engine', () {
    AudioCacheManager make(_SlowDeviceEngine e,
            {Duration grace = const Duration(seconds: 5)}) => AudioCacheManager(
          narratorVoice: 'a',
          dialogueVoice: 'b',
          engine: e,
          cacheDirOverride: tmp,
          config: AudioCacheConfig(onDevicePauseGrace: grace),
        );
    final paras = List.generate(30, (i) => 'P$i ${'x' * 497}');

    test('preloads one at a time, and not while paused', () async {
      final e = _SlowDeviceEngine();
      final cache = make(e)..setContext('n', 1);
      await cache.getAudio(
          paragraphIndex: 0, paragraphText: paras[0], allParagraphs: paras);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      cache.setPlaybackActive(false);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      final whenPaused = e.started.length;
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(e.started.length, whenPaused);
      expect(e.peak, 1);

      cache.setPlaybackActive(true);
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(e.started.length, 1 + 5, reason: '2500 characters ahead');
      await cache.clearCache();
    });

    test('pausing drops the paragraph in progress, play starts it again',
        () async {
      final e = _SlowDeviceEngine();
      final cache = make(e, grace: const Duration(milliseconds: 2))
        ..setContext('n', 1);
      await cache.getAudio(
          paragraphIndex: 0, paragraphText: paras[0], allParagraphs: paras);
      await _until(() => e.pending == 1);
      expect(e.pending, 1);
      cache.setPlaybackActive(false);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(e.pending, 0);
      cache.setPlaybackActive(true);
      await _until(() => e.pending == 1);
      expect(e.pending, 1);
      expect(e.started.last, paras[1]);
      await cache.clearCache();
    });

    test('pausing while waiting for a paragraph being preloaded stops it',
        () async {
      final e = _SlowDeviceEngine();
      final cache = make(e, grace: const Duration(milliseconds: 2))
        ..setContext('n', 1);
      await cache.getAudio(
          paragraphIndex: 0, paragraphText: paras[0], allParagraphs: paras);
      await _until(() => e.pending == 1);
      expect(e.pending, 1); // paragraph 1 is preloading
      final waiting = cache.getAudio(
          paragraphIndex: 1, paragraphText: paras[1], allParagraphs: paras);
      cache.setPlaybackActive(false);
      expect(await waiting, isNull);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(e.pending, 0);
      await cache.clearCache();
    });

    test('a new chapter does not wait for the old chapter', () async {
      final e = _SlowDeviceEngine();
      final cache = make(e)..setContext('n', 1);
      await cache.getAudio(
          paragraphIndex: 0, paragraphText: paras[0], allParagraphs: paras);
      await _until(() => e.pending == 1);
      cache.setContext('n', 2);
      expect(e.pending, 0);
      final other = List.generate(3, (i) => 'Q$i');
      final a = await cache.getAudio(
          paragraphIndex: 0, paragraphText: other[0], allParagraphs: other);
      expect(a?.isValid, isTrue);
      await cache.clearCache();
    });

    test('tapping a far paragraph drops the preload in progress', () async {
      final e = _SlowDeviceEngine();
      final cache = make(e)..setContext('n', 1);
      await cache.getAudio(
          paragraphIndex: 0, paragraphText: paras[0], allParagraphs: paras);
      await _until(() => e.pending == 1);
      final a = await cache.getAudio(
          paragraphIndex: 20, paragraphText: paras[20], allParagraphs: paras);
      expect(a?.isValid, isTrue);
      expect(e.cancelled, 1);
      expect(e.started.last, paras[20]);
      // A cancelled preload is not a failure: buffering goes on from here.
      await _until(() => e.started.contains(paras[21]));
      expect(e.started, contains(paras[21]));
      await cache.clearCache();
    });
  });
}

/// 20 ms per paragraph; counts overlap and cancelled requests.
class _SlowDeviceEngine extends TtsEngine {
  final started = <String>[];
  final _open = <Completer<TtsAudio>>{};
  int peak = 0;
  int cancelled = 0;
  int get pending => _open.length;

  @override
  bool get isOnDevice => true;

  @override
  void cancelPending() {
    final open = _open.toList();
    _open.clear();
    for (final c in open) {
      cancelled++;
      c.completeError(const TtsCancelledException());
    }
  }

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<TtsAudio> synthParagraph({
    required String text,
    required String paragraphVoice,
    required String dialogueVoice,
  }) {
    started.add(text);
    final c = Completer<TtsAudio>();
    _open.add(c);
    if (_open.length > peak) peak = _open.length;
    Timer(const Duration(milliseconds: 20), () {
      if (_open.remove(c)) {
        c.complete(TtsAudio(encodeWavPcm16(Float32List(2400), 24000), 'wav'));
      }
    });
    return c.future;
  }
}
