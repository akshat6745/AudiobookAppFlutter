import 'dart:ui' show CheckedState, Tristate;

import 'package:audio_service/audio_service.dart';
import 'package:audiobook_app/lumen/aura_palette.dart';
import 'package:audiobook_app/lumen/lumen_dock.dart';
import 'package:audiobook_app/lumen/lumen_player.dart';
import 'package:audiobook_app/lumen/lumen_root.dart';
import 'package:audiobook_app/lumen/lumen_settings.dart';
import 'package:audiobook_app/models/chapter.dart';
import 'package:audiobook_app/models/novel.dart';
import 'package:audiobook_app/providers/ai_providers.dart';
import 'package:audiobook_app/providers/audio_providers.dart';
import 'package:audiobook_app/providers/library_provider.dart';
import 'package:audiobook_app/providers/playback_coordinator.dart';
import 'package:audiobook_app/providers/progress_providers.dart';
import 'package:audiobook_app/screens/downloads_screen.dart';
import 'package:audiobook_app/screens/novel_list_screen.dart';
import 'package:audiobook_app/screens/reader_screen.dart';
import 'package:audiobook_app/services/api_client.dart';
import 'package:audiobook_app/services/audio_handler.dart';
import 'package:audiobook_app/theme/app_theme.dart';
import 'package:audiobook_app/widgets/chapter_list/book_header.dart';
import 'package:audiobook_app/widgets/chapter_list/chapter_tile.dart';
import 'package:audiobook_app/widgets/chapter_list/pagination_bar.dart';
import 'package:audiobook_app/widgets/global_mini_player.dart';
import 'package:audiobook_app/widgets/now_playing_modal.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:rxdart/rxdart.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Handler extends Fake implements AudiobookHandler {
  @override
  final playbackState = BehaviorSubject.seeded(PlaybackState());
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

class _Coordinator extends Fake implements PlaybackCoordinator {
  @override
  bool get isPlayingRecap => false;
}

class _Progress extends ProgressNotifier {
  _Progress() : super(null) {
    state = {'b': const ReadingPosition(chapter: 3, paragraph: 2)};
  }
}

Novel _book(String slug) => Novel(
      id: slug,
      title: 'Book $slug',
      author: 'A',
      chapterCount: 9,
      source: NovelSource.cloudflareD1,
      slug: slug,
      description: 'A long story. ' * 30,
      isPublic: true,
    );
final _novel = _book('b');
const _chapter = Chapter(chapterNumber: 3, chapterTitle: 'Chapter 3');
const _next = Chapter(chapterNumber: 4, chapterTitle: 'Chapter 4');

/// Everything a screen reader can activate that is neither announced as a
/// control nor named.
List<String> _unmarked(WidgetTester t) {
  final bad = <String>[];
  void walk(SemanticsNode n) {
    final d = n.getSemanticsData();
    final f = d.flagsCollection;
    final control = f.isButton ||
        f.isTextField ||
        f.isSlider ||
        f.isLink ||
        f.isToggled != Tristate.none ||
        f.isChecked != CheckedState.none ||
        f.isInMutuallyExclusiveGroup;
    if (d.hasAction(SemanticsAction.tap) && !f.isHidden) {
      final name = '${d.label} ${d.tooltip} ${d.value}'.trim();
      // Flutter's own ExpansionTile header has no role; it says "expand".
      final expands = name.startsWith('Voices & narration');
      if (!control && !expands) bad.add('not a control: "$name"');
      if (name.isEmpty) bad.add('no name: ${n.rect}');
    }
    n.visitChildren((c) {
      walk(c);
      return true;
    });
  }

  walk(t.binding.pipelineOwner.semanticsOwner?.rootSemanticsNode ??
      t.binding.renderViews.first.owner!.semanticsOwner!.rootSemanticsNode!);
  return bad;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  final pages = <String, Widget Function()>{
    'library': () => const Scaffold(body: NovelListScreen()),
    'book': () => Scaffold(
          body: ListView(children: [
            BookHeader(
              novel: _novel,
              position: const ReadingPosition(chapter: 3),
              resumeLabel: 'Chapter 3',
              lumenAction: 'Resume chapter 3',
              onListen: () {},
              onDownloadNext: () {},
              downloadingNext: false,
            ),
            ChapterTile(
              slug: 'b',
              chapter: _chapter,
              isLastRead: true,
              download: null,
              onOpen: () {},
              onPlay: () {},
              onDownload: () {},
            ),
            PaginationBar(
              currentPage: 1,
              totalPages: 3,
              isLoading: false,
              onPrev: () {},
              onNext: () {},
              onJump: () {},
            ),
          ]),
        ),
    'reader': () => ReaderScreen(
        novel: _novel, chapter: _chapter, chapters: const [_chapter, _next]),
    'player': () => Scaffold(
        body: LumenPlayer(
            onClose: () {}, onDragUpdate: (_) {}, onDragEnd: (_) {})),
    'old player': () => const Scaffold(body: NowPlayingModal()),
    'mini player': () => const Scaffold(body: GlobalMiniPlayer()),
    'downloads': () => const Scaffold(body: DownloadsScreen()),
  };

  for (final lumen in [true, false]) {
    for (final MapEntry(key: name, value: page) in pages.entries) {
      // Each look has its own player.
      if (lumen ? name.endsWith('i player') || name.startsWith('old') : name == 'player') {
        continue;
      }
      testWidgets('$name, ${lumen ? 'Lumen' : 'Lamplight'}: '
          'every control is named and announced as one', (t) async {
        final semantics = t.ensureSemantics();
        t.view.physicalSize = const Size(412, 2400);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        final fake = InterceptorsWrapper(
            onRequest: (o, h) => o.path == '/chapter'
                ? h.resolve(Response(requestOptions: o, statusCode: 200, data: {
                    'chapterNumber': 3,
                    'chapterTitle': 'Chapter 3',
                    'content': ['one', 'two'],
                  }))
                : h.reject(DioException(requestOptions: o)));
        apiClient.interceptors.insert(0, fake);
        addTearDown(() => apiClient.interceptors.remove(fake));
        final c = ProviderContainer(overrides: [
          audioHandlerProvider.overrideWithValue(_Handler()),
          playbackCoordinatorProvider.overrideWithValue(_Coordinator()),
          progressProvider.overrideWith((_) => _Progress()),
          libraryNovelsProvider
              .overrideWith((_) async => [_novel, _book('c')]),
          lumenSettingsProvider.overrideWith((_) =>
              LumenSettingsNotifier(load: false)
                ..state = LumenSettings(enabled: lumen)),
          auraForSlugProvider
              .overrideWith((_, _) async => AuraColors.fallback),
          recapProvider.overrideWith((_, _) async => null),
          aiFeaturesProvider.overrideWith((_) async => const <String>{}),
        ]);
        addTearDown(c.dispose);
        c.read(audioStateProvider.notifier).loadChapter(
            novel: _novel,
            chapter: _chapter,
            content: const ['Chapter 3', 'one', 'two'],
            startIndex: 1);
        final router = GoRouter(initialLocation: '/novels', routes: [
          GoRoute(path: '/novels', builder: (_, _) => page()),
        ]);
        addTearDown(router.dispose);
        await t.pumpWidget(UncontrolledProviderScope(
          container: c,
          child: MaterialApp.router(
            theme: lumen ? buildLumenTheme() : buildTheme(),
            routerConfig: router,
            builder: (_, child) => Stack(children: [
              child!,
              if (lumen) LumenDockHost(router: router),
            ]),
          ),
        ));
        for (var i = 0; i < 8; i++) {
          await t.pump(const Duration(milliseconds: 100));
          if (name == 'reader') {
            await t.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 10)));
          }
        }
        if (name == 'old player') {
          await t.tap(find.text('Voices & narration'));
          await t.pump(const Duration(seconds: 1));
        }
        expect(_unmarked(t), isEmpty);
        semantics.dispose();
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 6));
      });
    }
  }
}
