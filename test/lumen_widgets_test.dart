import 'package:audiobook_app/lumen/aura_palette.dart';
import 'package:audiobook_app/lumen/chapter_names.dart';
import 'package:audiobook_app/lumen/lumen_book_header.dart';
import 'package:audiobook_app/lumen/lumen_chapter_tile.dart';
import 'package:audiobook_app/lumen/lumen_library.dart';
import 'package:audiobook_app/lumen/lumen_player.dart';
import 'package:audiobook_app/lumen/lumen_root.dart';
import 'package:audiobook_app/lumen/lumen_settings.dart';
import 'package:audiobook_app/lumen/lumen_tokens.dart';
import 'package:audiobook_app/lumen/playback_pulse.dart';
import 'package:audiobook_app/lumen/removal_fade.dart';
import 'package:audiobook_app/models/chapter.dart';
import 'package:audiobook_app/models/novel.dart';
import 'package:audiobook_app/providers/ai_providers.dart';
import 'package:audiobook_app/providers/audio_providers.dart';
import 'package:audiobook_app/providers/progress_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _Progress extends ProgressNotifier {
  _Progress(Map<String, ReadingPosition> p) : super(null) {
    state = p;
  }
}

Novel _book(String slug, {int chapters = 10}) => Novel(
      id: slug,
      title: 'The $slug',
      author: 'An Author',
      chapterCount: chapters,
      source: NovelSource.cloudflareD1,
      slug: slug,
      description: null,
      isPublic: true,
    );

Widget _app(Widget child,
        {Map<String, ReadingPosition> progress = const {},
        double textScale = 1}) =>
    ProviderScope(
      overrides: [
        lumenSettingsProvider.overrideWith((_) =>
            LumenSettingsNotifier(load: false)
              ..state = const LumenSettings(enabled: true)),
        progressProvider.overrideWith((_) => _Progress(progress)),
        auraForSlugProvider.overrideWith((_, _) async => AuraColors.fallback),
        recapProvider.overrideWith((_, _) async => null),
        chapterInfoProvider.overrideWith((_, key) => Chapter(
            chapterNumber: key.$2,
            chapterTitle: 'CHAPTER II. THE STORM',
            wordCount: 1600)),
      ],
      child: MaterialApp(
        theme: buildLumenTheme(),
        home: MediaQuery.withClampedTextScaling(
          minScaleFactor: textScale,
          child: Scaffold(body: child),
        ),
      ),
    );

void main() {
  testWidgets('a stop between paragraphs is not a pause; a real pause is',
      (t) async {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    c.listen(steadyNarratingProvider, (_, _) {});
    final audio = c.read(audioStateProvider.notifier);
    audio.setIsPlaying(true);
    await t.pump();
    expect(c.read(steadyNarratingProvider), isTrue);
    // Next paragraph: stopped for 150 ms, then playing again.
    audio.setIsPlaying(false);
    await t.pump(const Duration(milliseconds: 150));
    expect(c.read(steadyNarratingProvider), isTrue);
    audio.setIsPlaying(true);
    await t.pump(const Duration(seconds: 2));
    expect(c.read(steadyNarratingProvider), isTrue);
    // A real pause settles to off.
    audio.setIsPlaying(false);
    await t.pump(const Duration(seconds: 1));
    expect(c.read(steadyNarratingProvider), isFalse);
    // A tap shows at once.
    c.read(steadyNarratingProvider.notifier).now(true);
    expect(c.read(steadyNarratingProvider), isTrue);
  });

  testWidgets('a spring back to 0 ends dismissed (player layer closes)', (t) async {
    final c = AnimationController(vsync: const TestVSync(), value: 1);
    final seen = <AnimationStatus>[];
    c.addStatusListener(seen.add);
    LumenMotion.run(c, 0, LumenSpring.morph);
    for (var i = 0; i < 60; i++) {
      await t.pump(const Duration(milliseconds: 50));
      c.value; // keep reading
    }
    expect(c.value, closeTo(0, 0.001));
    expect(c.status, AnimationStatus.dismissed);
    c.dispose();
  });

  testWidgets('chapter row: own number, length, tap opens, menu listens',
      (t) async {
    var opened = 0, played = 0, downloaded = 0;
    await t.pumpWidget(_app(LumenChapterTile(
      slug: 'b',
      chapter: const Chapter(
          chapterNumber: 4, chapterTitle: 'CHAPTER II. THE STORM', wordCount: 1600),
      isLastRead: true,
      isRead: false,
      downloaded: false,
      downloading: false,
      onOpen: () => opened++,
      onPlay: () => played++,
      onDownload: () => downloaded++,
    )));
    await t.pump();
    expect(find.text('2'), findsOneWidget);
    expect(find.text('10 min'), findsOneWidget);
    await t.tap(find.text('The Storm'));
    expect(opened, 1);
    for (final item in ['Listen', 'Download']) {
      await t.tap(find.byTooltip('Options for Chapter 2'));
      await t.pumpAndSettle();
      await t.tap(find.text(item));
      await t.pumpAndSettle();
    }
    expect((opened, played, downloaded), (1, 1, 1));
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets('library and book header fit at ${scale}x text', (t) async {
      t.view.physicalSize = const Size(360, 760);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final books = [for (var i = 0; i < 9; i++) _book('book$i')];
      Novel? opened;
      await t.pumpWidget(_app(
        LumenLibraryView(
          books: books,
          resume: (books[0], const ReadingPosition(chapter: 4, paragraph: 3)),
          selecting: false,
          selected: const {},
          onOpen: (n) => opened = n,
          onSelect: (_) => null,
          onRefresh: () async {},
        ),
        progress: {
          'book0': const ReadingPosition(chapter: 4, paragraph: 3),
          'book5': const ReadingPosition(chapter: 5),
        },
        textScale: scale,
      ));
      await t.pump(const Duration(milliseconds: 100));
      expect(t.takeException(), isNull);
      expect(find.text('Resume'), findsOneWidget);
      expect(find.text('Chapter 2\n40% of the book'), findsOneWidget);
      expect(find.text('Continue'), findsOneWidget);
      await t.tap(find.text('The book5').first);
      expect(opened?.slug, 'book5');

      await t.pumpWidget(_app(
        SingleChildScrollView(
          child: LumenBookHeader(
            novel: books[0],
            description: 'A long story. ' * 30,
            action: 'Resume chapter 2',
            onListen: () {},
            onDownloadNext: () {},
            downloadingNext: false,
          ),
        ),
        textScale: scale,
      ));
      await t.pump(const Duration(milliseconds: 100));
      expect(t.takeException(), isNull);
      expect(find.text('Resume chapter 2'), findsOneWidget);
    });
  }

  testWidgets('RemovalFade fades out and comes back', (t) async {
    await t.pumpWidget(_app(const RemovalFade(id: 'x', child: Text('x'))));
    double opacity() =>
        t.widget<AnimatedOpacity>(find.byType(AnimatedOpacity).first).opacity;
    var done = false;
    RemovalFade.out(['x', 'unknown']).then((_) => done = true);
    await t.pump(const Duration(milliseconds: 200));
    expect((done, opacity()), (true, 0));
    RemovalFade.restore(['x']);
    await t.pumpAndSettle();
    expect(opacity(), 1);
  });

  test('player labels', () {
    expect([1.0, 1.25, 1.5, 0.75].map(speedLabel),
        ['1×', '1.25×', '1.5×', '0.75×']);
    expect(voiceLabel('am_michael'), 'Michael');
    expect(voiceLabel('en-US-AriaNeural'), 'Aria');
    expect(voiceLabel('en-US-AndrewMultilingualNeural'), 'Andrew');
  });
}
