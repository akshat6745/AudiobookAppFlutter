import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:audiobook_app/lumen/aura_palette.dart';
import 'package:audiobook_app/lumen/lumen_dock.dart';
import 'package:audiobook_app/lumen/lumen_root.dart';
import 'package:audiobook_app/lumen/lumen_settings.dart';
import 'package:audiobook_app/models/chapter.dart';
import 'package:audiobook_app/models/downloaded_chapter.dart';
import 'package:audiobook_app/models/novel.dart';
import 'package:audiobook_app/providers/ai_providers.dart';
import 'package:audiobook_app/providers/audio_providers.dart';
import 'package:audiobook_app/providers/playback_coordinator.dart';
import 'package:audiobook_app/providers/progress_providers.dart';
import 'package:audiobook_app/providers/reader_settings_provider.dart';
import 'package:audiobook_app/screens/reader_screen.dart';
import 'package:audiobook_app/services/api_client.dart';
import 'package:audiobook_app/services/audio_handler.dart';
import 'package:audiobook_app/services/chapter_api.dart';
import 'package:audiobook_app/services/download_service.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:rxdart/rxdart.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Handler extends Fake implements AudiobookHandler {
  @override
  final playbackState = BehaviorSubject.seeded(PlaybackState());
  @override
  bool get wantsPlayback => false;
  @override
  int? get loadedIndex => null;
  @override
  Duration get position => Duration.zero;
  @override
  Duration? get duration => null;
  @override
  String? get currentAudioUri => null;
  @override
  Duration get filePosition => Duration.zero;
}

class _Coordinator extends Fake implements PlaybackCoordinator {}

const _novel = Novel(
  id: 'b',
  title: 'Pride and Prejudice',
  author: 'A',
  chapterCount: 10,
  source: NovelSource.cloudflareD1,
  slug: 'b',
  description: null,
  isPublic: true,
);
const _chapter = Chapter(chapterNumber: 3, chapterTitle: 'Chapter 3');
const _reply = {
  'chapterNumber': 3,
  'chapterTitle': 'Chapter 3',
  'content': ['It was a bright morning.', '“Good day,” said she.', '“Is it?”'],
  'speakers': {'1': 'Elizabeth Bennet', '2': 'Mr. Darcy'},
};

class _Api extends ChapterApi {
  @override
  Future<ChapterContent> getChapterContent(
          {required int chapterNumber, required String novelSlug}) async =>
      ChapterContent.fromJson(_reply);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('odd or missing speaker data gives no names', () {
    expect(ChapterContent.fromJson({'content': ['a']}).speakers, isEmpty);
    expect(ChapterContent.speakersFromJson(['x']), isEmpty);
    expect(ChapterContent.speakersFromJson({'x': 'A', '1': 2, '2': '', '3': 'B'}),
        {3: 'B'});
  });

  test('a download keeps the names', () async {
    final dir = Directory.systemTemp.createTempSync('speakers');
    addTearDown(() => dir.deleteSync(recursive: true));
    await DownloadService(api: _Api(), docsDir: () async => dir)
        .startChapterDownload(const DownloadRequest(
            novelName: 'downloaded',
            chapterNumber: 3,
            narratorVoice: '',
            dialogueVoice: ''));
    final file = dir
        .listSync(recursive: true)
        .whereType<File>()
        .singleWhere((f) => f.path.endsWith('content.json'));
    expect(
        ChapterContent.speakersFromJson(
            (jsonDecode(file.readAsStringSync()) as Map)['speakers']),
        {1: 'Elizabeth Bennet', 2: 'Mr. Darcy'});
  });

  testWidgets('names under spoken paragraphs; title and player always stay',
      (t) async {
    t.view.physicalSize = const Size(1080, 2340);
    t.view.devicePixelRatio = 3;
    t.view.viewPadding = const FakeViewPadding(top: 90);
    t.view.padding = const FakeViewPadding(top: 90);
    addTearDown(t.view.reset);
    // The player's cover would look for the phone's storage: never answered.
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (_) => Completer<String>().future);
    final fake = InterceptorsWrapper(
        onRequest: (o, h) => o.path == '/chapter'
            ? h.resolve(
                Response(requestOptions: o, statusCode: 200, data: _reply))
            : h.reject(DioException(requestOptions: o)));
    apiClient.interceptors.insert(0, fake);
    addTearDown(() => apiClient.interceptors.remove(fake));
    final c = ProviderContainer(overrides: [
      audioHandlerProvider.overrideWithValue(_Handler()),
      playbackCoordinatorProvider.overrideWithValue(_Coordinator()),
      progressProvider.overrideWith((_) => ProgressNotifier(null)),
      lumenSettingsProvider.overrideWith((_) =>
          LumenSettingsNotifier(load: false)
            ..state = const LumenSettings(enabled: true)),
      auraForSlugProvider.overrideWith((_, _) async => AuraColors.fallback),
      recapProvider.overrideWith((_, _) async => null),
      aiFeaturesProvider.overrideWith((_) async => const <String>{}),
    ]);
    addTearDown(c.dispose);
    c.read(audioStateProvider.notifier)
      ..loadChapter(novel: _novel, chapter: _chapter, content: const [
        'Chapter 3',
        'It was a bright morning.',
        '“Good day,” said she.',
        '“Is it?”',
      ])
      ..setCurrentIndex(2);
    final router = GoRouter(initialLocation: '/reader', routes: [
      GoRoute(
        path: '/reader',
        builder: (_, _) => const ReaderScreen(
            novel: _novel, chapter: _chapter, chapters: [_chapter]),
      ),
    ]);
    addTearDown(router.dispose);
    await t.pumpWidget(UncontrolledProviderScope(
      container: c,
      child: MaterialApp.router(
        theme: buildLumenTheme(),
        routerConfig: router,
        // The player is one for the whole app, drawn above every page.
        builder: (_, child) =>
            Stack(children: [child!, LumenDockHost(router: router)]),
      ),
    ));
    for (var i = 0; i < 12; i++) {
      await t.pump(const Duration(milliseconds: 100));
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)));
    }

    final darcy = t.getRect(find.text('Mr. Darcy'));
    expect(darcy.top, greaterThan(t.getRect(find.text('“Is it?”')).bottom - 1));
    expect(find.text('Elizabeth Bennet'), findsOneWidget);

    final title = find.text('Pride and Prejudice').first;
    final titleTop = t.getRect(title).top;
    final textTop = t.getRect(find.text('“Is it?”')).top;
    final play = find.byTooltip('Play');
    expect(play.hitTestable(), findsOneWidget);
    final settings = find.byTooltip('Reading settings');
    expect(settings.hitTestable(), findsOneWidget);

    lumenReaderQuiet.value = true;
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(settings.hitTestable(), findsNothing);
    expect(t.getRect(title).top, closeTo(titleTop - kToolbarHeight, 0.5));
    expect(t.getRect(title).top, greaterThan(30), reason: 'below the clock');
    expect(title.hitTestable(), findsOneWidget);
    expect(find.text('Ch 3').hitTestable().evaluate().isNotEmpty ||
        find.text('Chapter 3').hitTestable().evaluate().isNotEmpty, isTrue);
    expect(t.getRect(find.text('“Is it?”')).top, textTop,
        reason: 'the text must not move');
    expect(play.hitTestable(), findsOneWidget,
        reason: 'the player stays usable');

    await t.tapAt(t.getCenter(title)); // touch brings the buttons back
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(settings.hitTestable(), findsOneWidget);

    await t.tap(settings);
    await t.pumpAndSettle();
    expect(find.textContaining('someone in disguise'), findsOneWidget);
    await t.tap(find.text('Speaker names'));
    await t.pumpAndSettle();
    expect(find.text('Mr. Darcy'), findsNothing);
    expect(find.text('“Is it?”'), findsOneWidget);
    final saved = ProviderContainer();
    addTearDown(saved.dispose);
    saved.read(readerSettingsProvider);
    await t.pump();
    expect(saved.read(readerSettingsProvider).speakerNames, isFalse,
        reason: 'the choice is remembered');
    await t.tap(find.text('Speaker names'));
    await t.pumpAndSettle();
    expect(find.text('Mr. Darcy'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  });
}
