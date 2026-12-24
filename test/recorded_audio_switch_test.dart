import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:audiobook_app/lumen/aura_palette.dart';
import 'package:audiobook_app/lumen/lumen_root.dart';
import 'package:audiobook_app/lumen/lumen_settings.dart';
import 'package:audiobook_app/models/chapter.dart';
import 'package:audiobook_app/models/novel.dart';
import 'package:audiobook_app/providers/ai_providers.dart';
import 'package:audiobook_app/providers/audio_providers.dart';
import 'package:audiobook_app/providers/playback_coordinator.dart';
import 'package:audiobook_app/providers/progress_providers.dart';
import 'package:audiobook_app/providers/tts_engine_provider.dart';
import 'package:audiobook_app/screens/reader_screen.dart';
import 'package:audiobook_app/services/api_client.dart';
import 'package:audiobook_app/services/audio_cache_manager.dart';
import 'package:audiobook_app/services/audio_handler.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxdart/rxdart.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Handler extends Fake implements AudiobookHandler {
  final played = <String>[];

  /// Runs while a chapter is loaded but not yet playing.
  void Function()? onMetadata;
  @override
  Future<void> pauseForTransition() async {}
  @override
  void setParagraphs(List<String> paragraphs) {}
  @override
  Future<void> setMetadata(
          {required String novelName,
          required String chapterTitle,
          String? artworkUri}) async =>
      onMetadata?.call();
  @override
  bool wantsPlayback = false;
  @override
  bool lastLoadFailed = false;
  @override
  final playbackState = BehaviorSubject.seeded(PlaybackState());
  @override
  void setCallbacks(AudiobookCallbacks c) {}
  @override
  Future<bool> playParagraph(
      {required int paragraphIndex,
      required String paragraphText,
      bool fresh = false}) async {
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  ProviderContainer container(_Handler handler) {
    final c = ProviderContainer(overrides: [
      audioHandlerProvider.overrideWithValue(handler),
      progressProvider.overrideWith((_) => ProgressNotifier(null)),
      audioCacheProvider.overrideWithValue(AudioCacheManager(
          narratorVoice: 'a',
          dialogueVoice: 'b',
          cacheDirOverride: Directory.systemTemp)),
      lumenSettingsProvider.overrideWith((_) =>
          LumenSettingsNotifier(load: false)
            ..state = const LumenSettings(enabled: true)),
      auraForSlugProvider.overrideWith((_, _) async => AuraColors.fallback),
      recapProvider.overrideWith((_, _) async => null),
      aiFeaturesProvider.overrideWith((_) async => const <String>{}),
    ]);
    addTearDown(c.dispose);
    return c;
  }

  void load(ProviderContainer c, int chapter) {
    c.read(savedAudioTargetProvider.notifier).set(
        slug: 'b', chapterNumber: chapter, lines: ['three']);
    c.read(audioStateProvider.notifier)
      ..loadChapter(
          novel: _novel, chapter: _ch(chapter), content: ['T', 'three'])
      ..setCurrentIndex(1);
  }

  test('a switch of audio source restarts only a book that is playing',
      () async {
    final h = _Handler();
    final c = container(h);
    load(c, 3);
    final playback = c.read(playbackCoordinatorProvider);
    await playback.onAudioSourceChanged();
    expect(h.played, isEmpty);
    h.wantsPlayback = true;
    await playback.onAudioSourceChanged();
    expect(h.played, ['three']);
    // The recorded file was missing: the generated voice takes over.
    h
      ..wantsPlayback = false
      ..lastLoadFailed = true;
    await playback.onAudioSourceChanged();
    expect(h.played, ['three', 'three']);
  });

  test('a new chapter never keeps the old paragraph number', () async {
    final h = _Handler();
    final c = container(h);
    c.read(audioStateProvider.notifier)
      ..loadChapter(
          novel: _novel, chapter: _ch(1), content: List.filled(60, 'x'))
      ..setCurrentIndex(57);
    int? whileLoading = -1;
    h.onMetadata =
        () => whileLoading = c.read(audioStateProvider).currentIndex;
    await c.read(playbackCoordinatorProvider).playChapterParagraph(
        novel: _novel,
        chapter: _ch(2),
        paragraphIndex: 2,
        content: ['one', 'two', 'three']);
    expect(whileLoading, 2);
    expect(h.played, ['two']);
    // Loaded without a place to start: nothing is highlighted.
    c.read(audioStateProvider.notifier).loadChapter(
        novel: _novel, chapter: _ch(3), content: ['a', 'b', 'c']);
    expect(c.read(audioStateProvider).currentIndex, isNull);
  });

  Future<void> openReader(
      WidgetTester t, ProviderContainer c, int number) async {
    t.view.physicalSize = const Size(1272, 2772);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final fake = InterceptorsWrapper(onRequest: (o, h) {
      if (o.path != '/chapter') {
        return h.reject(DioException(requestOptions: o)); // list unavailable
      }
      h.resolve(Response(requestOptions: o, statusCode: 200, data: {
        'chapterNumber': number,
        'chapterTitle': 'Chapter $number',
        'content': ['one', 'two'],
      }));
    });
    apiClient.interceptors.insert(0, fake);
    addTearDown(() => apiClient.interceptors.remove(fake));
    await t.pumpWidget(UncontrolledProviderScope(
      container: c,
      child: MaterialApp(
        theme: buildLumenTheme(),
        home: ReaderScreen(
          novel: _novel,
          chapter: _ch(number),
          chapters: [for (var i = 1; i <= 100; i++) _ch(i)],
        ),
      ),
    ));
    for (var i = 0; i < 12; i++) {
      await t.pump(const Duration(milliseconds: 100));
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)));
    }
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  }

  testWidgets('reading another chapter leaves the loaded one its audio',
      (t) async {
    final c = container(_Handler());
    load(c, 3);
    await openReader(t, c, 4);
    expect(find.textContaining('two'), findsWidgets);
    expect(c.read(savedAudioTargetProvider)!.chapterNumber, 3);
    await close(t);
  });

  for (final (number, last) in [(100, false), (120, false), (200, true)]) {
    testWidgets('chapter $number of 200, first 100 listed: end=$last',
        (t) async {
      final c = container(_Handler());
      await openReader(t, c, number);
      expect(find.textContaining('reached the end'),
          last ? findsOneWidget : findsNothing);
      expect(find.text('UP NEXT'), last ? findsNothing : findsOneWidget);
      expect(c.read(savedAudioTargetProvider)!.chapterNumber, number);
      await close(t);
    });
  }
}
