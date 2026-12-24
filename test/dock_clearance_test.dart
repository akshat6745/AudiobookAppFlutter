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
import 'package:audiobook_app/providers/download_providers.dart';
import 'package:audiobook_app/providers/library_provider.dart';
import 'package:audiobook_app/providers/playback_coordinator.dart';
import 'package:audiobook_app/providers/progress_providers.dart';
import 'package:audiobook_app/screens/chapter_list_screen.dart';
import 'package:audiobook_app/screens/downloads_screen.dart';
import 'package:audiobook_app/screens/main_shell.dart';
import 'package:audiobook_app/screens/novel_list_screen.dart';
import 'package:audiobook_app/screens/profile_screen.dart';
import 'package:audiobook_app/screens/reader_screen.dart';
import 'package:audiobook_app/services/api_client.dart';
import 'package:audiobook_app/services/audio_cache_manager.dart';
import 'package:audiobook_app/services/audio_handler.dart';
import 'package:audiobook_app/services/download_service.dart';
import 'package:audiobook_app/theme/app_theme.dart';
import 'package:audiobook_app/widgets/bottom_player_height.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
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

class _Cache extends Fake implements AudioCacheManager {
  @override
  void warmUp() {}
}

class _Progress extends ProgressNotifier {
  _Progress() : super(null);
}

class _Downloads extends DownloadService {
  @override
  Future<List<DownloadedChapter>> getDownloadedChapters() async => [
        for (var i = 1; i <= 20; i++)
          DownloadedChapter(
            downloadId: 'd$i',
            novelName: 'book1',
            chapterNumber: i,
            chapterTitle: 'Chapter $i',
            status: DownloadStatusValue.completed,
            progress: 100,
            downloadDate: DateTime(2026),
            totalFiles: 1,
            completedFiles: 1,
          ),
      ];
}

Novel _book(int i) => Novel(
      id: '$i',
      title: 'Book $i',
      author: 'A',
      chapterCount: 20,
      source: NovelSource.cloudflareD1,
      slug: 'book$i',
      description: null,
      isPublic: true,
    );

const _inset = 48.0;

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    resetBottomPlayerHeight();
    lumenPopupObserver.open.value = 0;
  });

  // Path, page and the text the page ends with.
  final pages = <String, (Widget Function(), String)>{
    '/novels': (() => const NovelListScreen(), 'Book 40'),
    '/downloads': (() => const DownloadsScreen(), 'Chapter 20'),
    '/profile': (() => const ProfileScreen(), 'Delete account'),
    '/chapters': (() => ChapterListScreen(novel: _book(1)), 'Chapter 20'),
    '/reader': (
      () => ReaderScreen(
            novel: _book(1),
            chapter: const Chapter(chapterNumber: 1, chapterTitle: ''),
            chapters: const [
              Chapter(chapterNumber: 1, chapterTitle: 'Chapter 1'),
              Chapter(chapterNumber: 2, chapterTitle: 'Chapter 2'),
            ],
          ),
      'UP NEXT',
    ),
  };

  for (final lumen in [true, false]) {
    for (final scale in [1.0, 2.0]) {
      for (final MapEntry(key: path, value: (page, last)) in pages.entries) {
        testWidgets('$path, ${lumen ? 'Lumen' : 'Lamplight'}, ${scale}x text: '
            'the end scrolls clear of the player', (t) async {
          t.view.physicalSize = const Size(412, 892);
          t.view.devicePixelRatio = 1;
          t.view.padding = const FakeViewPadding(top: 32, bottom: _inset);
          t.view.viewPadding = const FakeViewPadding(top: 32, bottom: _inset);
          t.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(t.view.reset);
          addTearDown(t.platformDispatcher.clearAllTestValues);
          final fake = InterceptorsWrapper(onRequest: (o, h) {
            final data = switch (o.path) {
              '/chapter' => {
                  'chapterNumber': 1,
                  'chapterTitle': 'Chapter 1',
                  'content': [for (var i = 0; i < 40; i++) 'Paragraph $i'],
                },
              final p when p.startsWith('/chapters-with-pages') => {
                  'chapters': [
                    for (var i = 1; i <= 20; i++)
                      {'chapterNumber': i, 'chapterTitle': 'Chapter $i'},
                  ],
                  'total_pages': 1,
                  'current_page': 1,
                },
              _ => null,
            };
            data == null
                ? h.reject(DioException(requestOptions: o))
                : h.resolve(
                    Response(requestOptions: o, statusCode: 200, data: data));
          });
          apiClient.interceptors.insert(0, fake);
          addTearDown(() => apiClient.interceptors.remove(fake));
          final c = ProviderContainer(overrides: [
            audioHandlerProvider.overrideWithValue(_Handler()),
            audioCacheProvider.overrideWithValue(_Cache()),
            playbackCoordinatorProvider.overrideWithValue(_Coordinator()),
            progressProvider.overrideWith((_) => _Progress()),
            downloadsProvider
                .overrideWith((_) => DownloadsNotifier(service: _Downloads())),
            libraryNovelsProvider.overrideWith(
                (_) async => [for (var i = 1; i <= 40; i++) _book(i)]),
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
              novel: _book(2),
              chapter: const Chapter(chapterNumber: 3, chapterTitle: 'Three'),
              content: const ['Three', 'one', 'two'],
              startIndex: 1);
          final tab = ['/novels', '/downloads', '/profile'].contains(path);
          final route = GoRoute(path: path, builder: (_, _) => page());
          final router = GoRouter(observers: [lumenPopupObserver], initialLocation: path, routes: [
            if (tab)
              ShellRoute(
                  builder: (_, _, child) => MainShell(child: child),
                  routes: [route])
            else
              route,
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
          Future<void> settle() async {
            for (var i = 0; i < 10; i++) {
              await t.pump(const Duration(milliseconds: 100));
              if (path == '/reader') {
                await t.runAsync(() =>
                    Future<void>.delayed(const Duration(milliseconds: 5)));
              }
            }
          }

          await settle();
          final list = find
              .byWidgetPredicate((w) =>
                  w is Scrollable && w.axisDirection == AxisDirection.down)
              .first;
          for (var i = 0; i < 12; i++) {
            await t.drag(list, const Offset(0, -1500));
            await t.pump();
          }
          await settle();

          final player = find.byType(ReportBottomPlayerHeight);
          expect(player, findsOneWidget);
          final top = t.getTopLeft(player).dy;
          expect(top, lessThan(892 - 60));
          final text = find.textContaining(last);
          expect(text, findsWidgets);
          // The whole row, not only its text.
          final row = find.ancestor(of: text.last, matching: find.byType(InkWell));
          expect(
              t.getBottomLeft(row.evaluate().isEmpty ? text.last : row.first).dy,
              lessThanOrEqualTo(top));

          if (path == '/reader') {
            // The settings sheet hides the book's text and the dock.
            await t.tap(find.byTooltip('Reading settings'));
            await settle();
            final sheet = t.widget<Material>(find
                .descendant(
                    of: find.byType(BottomSheet),
                    matching: find.byType(Material))
                .first);
            final theme = lumen ? buildLumenTheme() : buildTheme();
            expect((sheet.color ?? theme.bottomSheetTheme.backgroundColor)!.a,
                1.0);
            await t.ensureVisible(find.text('2.0x'));
            await settle();
            expect(find.text('2.0x').hitTestable(), findsOneWidget);
          }
          t.takeException(); // sideways overflow at 2x is another test's job
          await t.pumpWidget(const SizedBox());
          await t.pump(const Duration(seconds: 6));
        });
      }
    }
  }
}
