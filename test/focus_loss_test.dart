// The player's own test seam comes with just_audio.
// ignore_for_file: depend_on_referenced_packages
import 'package:audio_session/audio_session.dart';
import 'package:audiobook_app/models/paragraph_audio.dart';
import 'package:audiobook_app/services/audio_cache_manager.dart';
import 'package:audiobook_app/services/audio_handler.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';

import 'fake_player.dart';

class _Cache extends Fake implements AudioCacheManager {
  @override
  void setPlaybackActive(bool active) {}
  @override
  void setPlaying(ParagraphAudioData? entry) {}
  @override
  Future<ParagraphAudioData?> getAudio(
          {required int paragraphIndex,
          required String paragraphText,
          required List<String> allParagraphs,
          bool fresh = false}) async =>
      ParagraphAudioData(
          paragraphIndex: paragraphIndex,
          paragraphText: paragraphText,
          audioReceived: true,
          audioUri: '/audio/$paragraphIndex.mp3');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AudiobookHandler h;

  setUp(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('com.ryanheise.audio_session'),
            (_) async => null);
    JustAudioPlatform.instance = FakePlayerPlatform();
    h = AudiobookHandler(cache: _Cache())..setParagraphs(['one', 'two']);
    await h.playParagraph(paragraphIndex: 0, paragraphText: 'one');
    await pumpEventQueue();
    expect(h.playbackState.value.playing, isTrue);
  });
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  Future<bool> playingAfter(bool begin, AudioInterruptionType type) async {
    h.onInterruption(AudioInterruptionEvent(begin, type));
    await pumpEventQueue();
    return h.playbackState.value.playing;
  }

  Future<bool> tapSecond() async {
    await h.playParagraph(paragraphIndex: 1, paragraphText: 'two');
    await pumpEventQueue();
    return h.playbackState.value.playing;
  }

  // Android sends no end event when another app takes the sound for good.
  test('Android: a tap plays after another app (a video) took the sound',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(await playingAfter(true, AudioInterruptionType.unknown), isFalse);
    expect(await tapSecond(), isTrue);
  });

  test('a phone call: silent until it ends, then goes on', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(await playingAfter(true, AudioInterruptionType.pause), isFalse);
    expect(await tapSecond(), isFalse);
    expect(await playingAfter(false, AudioInterruptionType.pause), isTrue);
  });

  test('iPhone: goes on when the interruption ends', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    expect(await playingAfter(true, AudioInterruptionType.unknown), isFalse);
    expect(await playingAfter(false, AudioInterruptionType.pause), isTrue);
  });
}
