import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:audiobook_app/models/chapter.dart';
import 'package:audiobook_app/models/novel.dart';
import 'package:audiobook_app/providers/audio_providers.dart';
import 'package:audiobook_app/providers/playback_coordinator.dart';
import 'package:audiobook_app/providers/progress_providers.dart';
import 'package:audiobook_app/services/api_client.dart';
import 'package:audiobook_app/services/audio_cache_manager.dart';
import 'package:audiobook_app/services/audio_handler.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxdart/rxdart.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Handler extends Fake implements AudiobookHandler {
  final played = <String>[];
  late AudiobookCallbacks callbacks;
  @override
  bool wantsPlayback = false;
  @override
  bool lastLoadFailed = false;
  @override
  final playbackState = BehaviorSubject.seeded(PlaybackState());
  @override
  void setCallbacks(AudiobookCallbacks c) => callbacks = c;
  @override
  Future<void> pauseForTransition() async {}
  @override
  void setParagraphs(List<String> paragraphs) {}
  @override
  Future<void> setMetadata(
      {required String novelName,
      required String chapterTitle,
      String? artworkUri}) async {}
  @override
  Future<void> pause() async => wantsPlayback = false;
  @override
  Future<bool> playParagraph(
      {required int paragraphIndex,
      required String paragraphText,
      bool fresh = false}) async {
    wantsPlayback = true;
    played.add(paragraphText);
    return true;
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

/// What happens while the text of the next chapter is still being fetched.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Handler h;
  late ProviderContainer c;
  late PlaybackCoordinator playback;

  /// Chapters asked for, each waiting for [answer] or [fail].
  late Map<int, (RequestOptions, RequestInterceptorHandler)> asked;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    asked = {};
    final server = InterceptorsWrapper(
        onRequest: (o, h) =>
            asked[o.queryParameters['chapterNumber'] as int] = (o, h));
    apiClient.interceptors.insert(0, server);
    addTearDown(() => apiClient.interceptors.remove(server));
    h = _Handler();
    c = ProviderContainer(overrides: [
      audioHandlerProvider.overrideWithValue(h),
      progressProvider.overrideWith((_) => ProgressNotifier(null)),
      audioCacheProvider.overrideWithValue(AudioCacheManager(
          narratorVoice: 'a',
          dialogueVoice: 'b',
          cacheDirOverride: Directory.systemTemp)),
    ]);
    addTearDown(c.dispose);
    playback = c.read(playbackCoordinatorProvider);
  });

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 30));

  /// A fixed wait is too short when the machine is busy.
  Future<void> request(int number) async {
    for (var i = 0; i < 200 && !asked.containsKey(number); i++) {
      await settle();
    }
    expect(asked.keys, [number]);
  }

  Future<void> answer(int number) async {
    await request(number);
    final (o, handler) = asked.remove(number)!;
    handler.resolve(Response(requestOptions: o, statusCode: 200, data: {
      'chapterNumber': number,
      'chapterTitle': 'T$number',
      'content': ['text of $number'],
    }));
    await settle();
  }

  Future<void> fail(int number) async {
    await request(number);
    final (o, handler) = asked.remove(number)!;
    handler.reject(DioException(requestOptions: o));
    await settle();
  }

  /// Chapter 5 is heard to its end; chapter 6 is being fetched.
  Future<void> reachEndOf5() async {
    await playback.playChapterParagraph(
        novel: _novel, chapter: _ch(5), paragraphIndex: 1, content: ['last']);
    unawaited(h.callbacks.onAutoAdvance!(1, 2));
    await request(6);
    h.played.clear();
  }

  test('the next chapter follows by itself', () async {
    await reachEndOf5();
    await answer(6);
    expect(h.played, ['Chapter 6: T6']);
  });

  test('a pause while the next chapter loads stays a pause', () async {
    await reachEndOf5();
    await playback.pause(); // the sleep timer, or headphones pulled out
    await answer(6);
    expect(h.played, isEmpty);
    expect(h.wantsPlayback, isFalse);
    // Play: the player is at the end of chapter 5, so it moves on.
    unawaited(h.callbacks.onAutoAdvance!(1, 2));
    await settle();
    await answer(6);
    expect(h.played, ['Chapter 6: T6']);
  });

  test('"next" on a paused book still plays the next chapter', () async {
    await playback.playChapterParagraph(
        novel: _novel, chapter: _ch(5), paragraphIndex: 1, content: ['last']);
    await playback.pause();
    unawaited(playback.playNext());
    await settle();
    await answer(6);
    expect(h.played.last, 'Chapter 6: T6');
  });

  test('a late failure does not stop the chapter chosen meanwhile', () async {
    await reachEndOf5();
    await playback.playChapterParagraph(
        novel: _novel, chapter: _ch(9), paragraphIndex: 1, content: ['nine']);
    await fail(6);
    expect(h.played, ['nine']);
    expect(h.wantsPlayback, isTrue);
    expect(c.read(playbackErrorProvider), 0);
  });

  test('a recap started while a chapter loads is not cut off by it', () async {
    unawaited(playback.playChapterParagraph(
        novel: _novel, chapter: _ch(40), paragraphIndex: 1));
    await request(40);
    await playback.playRecap(
        novel: _novel,
        lines: ['Previously'],
        resumeChapter: _ch(40),
        resumeParagraph: 1);
    await answer(40);
    expect(h.played, ['Previously']);
    expect(playback.isPlayingRecap, isTrue);
  });

  group('after a recap', () {
    Future<void> finishRecap() async {
      await playback.playRecap(
          novel: _novel,
          lines: ['Previously'],
          resumeChapter: _ch(40),
          resumeParagraph: 1);
      h.played.clear();
      unawaited(
          h.callbacks.onAutoAdvance!(0, 1).catchError((Object _) => false));
      await request(40);
    }

    test('the book goes on where it was', () async {
      await finishRecap();
      await answer(40);
      expect(h.played, ['text of 40']);
      expect(playback.isPlayingRecap, isFalse);
    });

    test('a failed chapter is reported, and play tries the same one again',
        () async {
      await finishRecap();
      await fail(40);
      expect(c.read(playbackErrorProvider), 1);
      expect(h.wantsPlayback, isFalse);
      unawaited(h.callbacks.onAutoAdvance!(0, 1));
      await request(40); // not chapter 1
      await answer(40);
      expect(h.played, ['text of 40']);
    });
  });
}
