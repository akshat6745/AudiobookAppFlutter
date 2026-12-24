// The player's own test seam comes with just_audio.
// ignore_for_file: depend_on_referenced_packages
import 'package:audiobook_app/models/chapter.dart';
import 'package:audiobook_app/models/novel.dart';
import 'package:audiobook_app/models/paragraph_audio.dart';
import 'package:audiobook_app/providers/audio_providers.dart';
import 'package:audiobook_app/providers/playback_coordinator.dart';
import 'package:audiobook_app/providers/progress_providers.dart';
import 'package:audiobook_app/services/audio_cache_manager.dart';
import 'package:audiobook_app/services/audio_handler.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_player.dart';

class _Cache extends Fake implements AudioCacheManager {
  @override
  double playbackSpeed = 1;
  @override
  void setPlaybackActive(bool active) {}
  @override
  void setPlaying(ParagraphAudioData? entry) {}
  @override
  void setContext(String novelName, int chapterNumber) {}
  @override
  void cancelPendingWork() {}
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

/// What the Android home-screen widget is told. Real coordinator and handler.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final shown = <String, Object?>{};
  late PlaybackCoordinator playback;
  late AudiobookHandler h;

  /// The widget is told 300 ms after the last change.
  Future<void> settle() => Future<void>.delayed(const Duration(seconds: 1));

  setUp(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    SharedPreferences.setMockInitialValues({});
    shown.clear();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
        const MethodChannel('com.ryanheise.audio_session'), (_) async => null);
    messenger.setMockMethodCallHandler(const MethodChannel('home_widget'),
        (call) async {
      if (call.method == 'saveWidgetData') {
        shown[call.arguments['id'] as String] = call.arguments['data'];
      }
      return true;
    });
    JustAudioPlatform.instance = FakePlayerPlatform();
    final cache = _Cache();
    h = AudiobookHandler(cache: cache);
    final c = ProviderContainer(overrides: [
      audioHandlerProvider.overrideWithValue(h),
      progressProvider.overrideWith((_) => ProgressNotifier(null)),
      audioCacheProvider.overrideWithValue(cache),
    ]);
    addTearDown(c.dispose);
    playback = c.read(playbackCoordinatorProvider);
    await playback.playChapterParagraph(
        novel: const Novel(
          id: 'b',
          title: 'Book',
          author: 'A',
          chapterCount: 200,
          source: NovelSource.cloudflareD1,
          slug: 'b',
          description: null,
          isPublic: true,
        ),
        chapter: const Chapter(chapterNumber: 5, chapterTitle: 'Five'),
        paragraphIndex: 1,
        content: ['one', 'two']);
    await settle();
  });

  test('shows what plays', () {
    expect(shown, {
      'widget_novel_title': 'Book',
      'widget_chapter_title': 'Five',
      'widget_paragraph_text': 'one',
      'widget_is_playing': true,
      'widget_speed': 1.0,
    });
  });

  test('play, pause and next from the notification or the widget', () async {
    await h.click();
    await settle();
    expect(shown['widget_is_playing'], isFalse);
    await h.skipToNext();
    await settle();
    expect(shown['widget_paragraph_text'], 'two');
    expect(shown['widget_is_playing'], isTrue);
  });

  test('a new speed shows at once, paused too, and stays after a stop',
      () async {
    await playback.pause();
    await settle();
    await playback.setSpeed(1.5);
    await settle();
    expect(shown['widget_speed'], 1.5);
    await playback.stop();
    await settle();
    expect(shown, {
      'widget_novel_title': '',
      'widget_chapter_title': '',
      'widget_paragraph_text': '',
      'widget_is_playing': false,
      'widget_speed': 1.5,
    });
  });
}
