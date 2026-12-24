// The player's own test seam comes with just_audio.
// ignore_for_file: depend_on_referenced_packages
import 'dart:async';

import 'package:audio_session/audio_session.dart';
import 'package:audiobook_app/models/chapter.dart';
import 'package:audiobook_app/models/novel.dart';
import 'package:audiobook_app/models/paragraph_audio.dart';
import 'package:audiobook_app/providers/audio_providers.dart';
import 'package:audiobook_app/providers/playback_coordinator.dart';
import 'package:audiobook_app/providers/progress_providers.dart';
import 'package:audiobook_app/services/api_client.dart';
import 'package:audiobook_app/services/audio_cache_manager.dart';
import 'package:audiobook_app/services/audio_handler.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_player.dart';

class _Cache extends Fake implements AudioCacheManager {
  final played = <String>[];

  /// When set, audio waits for it and then fails.
  Completer<void>? failing;
  @override
  double playbackSpeed = 1;
  @override
  void setPlaybackActive(bool active) {}
  @override
  void setPlaying(ParagraphAudioData? entry) {}
  @override
  void setContext(String novelName, int chapterNumber) {}
  @override
  Future<ParagraphAudioData?> getAudio(
      {required int paragraphIndex,
      required String paragraphText,
      required List<String> allParagraphs,
      bool fresh = false}) async {
    played.add(paragraphText);
    if (failing case final f?) {
      await f.future;
      return null;
    }
    return ParagraphAudioData(
        paragraphIndex: paragraphIndex,
        paragraphText: paragraphText,
        audioReceived: true,
        audioUri: '/audio/$paragraphIndex.mp3');
  }
}

const _novel = Novel(
  id: 'b',
  title: 'Book',
  author: 'A',
  chapterCount: 200,
  source: NovelSource.cloudflareD1,
  slug: 'b',
  description: null,
  isPublic: true,
);

Chapter _ch(int n) => Chapter(chapterNumber: n, chapterTitle: 'Chapter $n');

/// Play/pause (screen, headset, notification) while the text of the next
/// chapter is being fetched. Real coordinator and handler, fake player.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Cache cache;
  late AudiobookHandler h;
  late FakePlayerPlatform platform;
  late ProviderContainer c;
  late PlaybackCoordinator playback;
  late List<(RequestOptions, RequestInterceptorHandler)> asked;

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 30));

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('com.ryanheise.audio_session'),
            (_) async => null);
    JustAudioPlatform.instance = platform = FakePlayerPlatform();
    asked = [];
    final server =
        InterceptorsWrapper(onRequest: (o, h) => asked.add((o, h)));
    apiClient.interceptors.insert(0, server);
    addTearDown(() => apiClient.interceptors.remove(server));
    cache = _Cache();
    h = AudiobookHandler(cache: cache);
    c = ProviderContainer(overrides: [
      audioHandlerProvider.overrideWithValue(h),
      progressProvider.overrideWith((_) => ProgressNotifier(null)),
      audioCacheProvider.overrideWithValue(cache),
    ]);
    addTearDown(c.dispose);
    playback = c.read(playbackCoordinatorProvider);
    await playback.playChapterParagraph(
        novel: _novel, chapter: _ch(5), paragraphIndex: 1, content: ['last']);
    await settle();
    expect(h.playbackState.value.playing, isTrue);
    cache.played.clear();
  });

  /// A fixed wait is too short when the machine is busy.
  Future<void> request() async {
    for (var i = 0; i < 200 && asked.isEmpty; i++) {
      await settle();
    }
    expect(asked, hasLength(1));
  }

  Future<void> answer() async {
    await request();
    final (o, handler) = asked.removeLast();
    final number = o.queryParameters['chapterNumber'];
    handler.resolve(Response(requestOptions: o, statusCode: 200, data: {
      'chapterNumber': number,
      'chapterTitle': 'T$number',
      'content': ['text of $number'],
    }));
    await settle();
  }

  Future<void> tap() async {
    unawaited(playback.toggle());
    await settle();
  }

  /// The ways the next chapter gets asked for while the book plays.
  final ways = <String, Future<void> Function()>{
    'chapter 5 ended': () async => platform.player.finish(),
    '"next" on the last paragraph': () async =>
        unawaited(playback.playNext()),
    'a chapter chosen in the list': () async =>
        unawaited(playback.playChapterParagraph(
            novel: _novel, chapter: _ch(6), paragraphIndex: 0)),
  };
  for (final MapEntry(key: name, value: ask) in ways.entries) {
    group(name, () {
      setUp(() async {
        await ask();
        await request();
      });

      test('play/pause pauses', () async {
        await tap();
        expect(asked, hasLength(1)); // not asked for again
        expect(h.wantsPlayback, isFalse);
        await answer();
        expect(cache.played, isEmpty);
        expect(h.playbackState.value.playing, isFalse);
      });

      test('a second press takes the pause back', () async {
        await tap();
        await tap();
        expect(asked, hasLength(1));
        expect(h.playbackState.value.playing, isFalse); // not the old chapter
        await answer();
        expect(cache.played, ['Chapter 6: T6']);
        expect(h.playbackState.value.playing, isTrue);
      });

      test('after a call it goes on by itself, asked for once', () async {
        h.onInterruption(
            AudioInterruptionEvent(true, AudioInterruptionType.pause));
        await settle();
        h.onInterruption(
            AudioInterruptionEvent(false, AudioInterruptionType.pause));
        await settle();
        expect(asked, hasLength(1));
        expect(h.playbackState.value.playing, isFalse);
        await answer();
        expect(cache.played, ['Chapter 6: T6']);
        expect(h.playbackState.value.playing, isTrue);
      });
    });
  }

  test('a paragraph of the old chapter tapped meanwhile can be paused', () async {
    platform.player.finish();
    await request();
    unawaited(playback.playChapterParagraph(
        novel: _novel, chapter: _ch(5), paragraphIndex: 0));
    await settle();
    expect(h.playbackState.value.playing, isTrue);
    await tap();
    expect(h.playbackState.value.playing, isFalse);
    await tap();
    expect(h.playbackState.value.playing, isTrue);
  });

  test('old audio failing meanwhile does not stop the chosen chapter',
      () async {
    final voice = cache.failing = Completer();
    unawaited(playback.playPrevious());
    await settle();
    unawaited(playback.playChapterParagraph(
        novel: _novel, chapter: _ch(6), paragraphIndex: 0));
    await request();
    voice.complete();
    cache.failing = null;
    await settle();
    await answer();
    expect(cache.played.last, 'Chapter 6: T6');
    expect(h.playbackState.value.playing, isTrue);
    expect(c.read(playbackErrorProvider), 0);
  });

  test('a chapter that cannot be fetched can be asked for again', () async {
    platform.player.finish();
    await request();
    final (o, handler) = asked.removeLast();
    handler.reject(DioException(requestOptions: o));
    await settle();
    expect(h.wantsPlayback, isFalse);
    await tap();
    await answer();
    expect(cache.played, ['Chapter 6: T6']);
  });
}
