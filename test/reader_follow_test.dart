import 'package:audiobook_app/lumen/aura_palette.dart';
import 'package:audiobook_app/lumen/lumen_root.dart';
import 'package:audiobook_app/lumen/lumen_settings.dart';
import 'package:audiobook_app/models/chapter.dart';
import 'package:audiobook_app/models/novel.dart';
import 'package:audiobook_app/providers/ai_providers.dart';
import 'package:audiobook_app/providers/audio_providers.dart';
import 'package:audiobook_app/providers/progress_providers.dart';
import 'package:audiobook_app/screens/reader_screen.dart';
import 'package:audiobook_app/services/api_client.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Paragraph lengths of Wuthering Heights, chapter II: the last ones are
/// long, so estimates from the top fall far short.
const _lengths = [
  10, 812, 315, 347, 124, 68, 94, 49, 65, 779, 170, 163, 60, 162, 93, 107, //
  110, 58, 145, 114, 785, 67, 41, 142, 44, 31, 66, 158, 928, 188, 339, 113,
  18, 58, 7, 119, 56, 424, 262, 415, 111, 37, 177, 407, 549, 290, 119, 275,
  212, 24, 24, 109, 86, 109, 407, 275, 204, 151, 53, 639, 236, 524, 76, 242,
  306, 297, 170, 139, 85, 207, 78, 32, 20, 47, 67, 259, 49, 166, 357, 47, 124,
  152, 90, 145, 93, 187, 145, 695, 560, 294, 199, 324,
];

const _novel = Novel(
  id: 'b',
  title: 'Book',
  author: 'A',
  chapterCount: 10,
  source: NovelSource.cloudflareD1,
  slug: 'b',
  description: null,
  isPublic: true,
);
const _chapter = Chapter(chapterNumber: 3, chapterTitle: 'CHAPTER II');

class _Progress extends ProgressNotifier {
  _Progress() : super(null);
  @override
  Future<void> updateProgress(String slug, int chapter, [int? p]) async {}
}

void main() {
  testWidgets('reader opens at the spoken paragraph and follows it',
      (t) async {
    SharedPreferences.setMockInitialValues({});
    t.view.physicalSize = const Size(1272, 2772);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final content = [
      for (final (i, n) in _lengths.indexed) 'p$i ${'word ' * (n ~/ 5)}',
    ];
    final fake = InterceptorsWrapper(onRequest: (o, h) {
      h.resolve(Response(requestOptions: o, statusCode: 200, data: {
        'chapterNumber': 3,
        'chapterTitle': 'CHAPTER II',
        'content': o.path == '/chapter' ? content : const [],
      }));
    });
    apiClient.interceptors.insert(0, fake);
    addTearDown(() => apiClient.interceptors.remove(fake));

    final c = ProviderContainer(overrides: [
      lumenSettingsProvider.overrideWith((_) =>
          LumenSettingsNotifier(load: false)
            ..state = const LumenSettings(enabled: true)),
      progressProvider.overrideWith((_) => _Progress()),
      auraForSlugProvider.overrideWith((_, _) async => AuraColors.fallback),
      recapProvider.overrideWith((_, _) async => null),
      aiFeaturesProvider.overrideWith((_) async => const <String>{}),
    ]);
    addTearDown(c.dispose);
    final audio = c.read(audioStateProvider.notifier);
    audio.loadChapter(
        novel: _novel, chapter: _chapter, content: ['CHAPTER II', ...content]);
    audio.setCurrentIndex(90);

    await t.pumpWidget(UncontrolledProviderScope(
      container: c,
      child: MaterialApp(
        theme: buildLumenTheme(),
        home: const ReaderScreen(
          novel: _novel,
          chapter: _chapter,
          startParagraph: 90,
          chapters: [_chapter],
        ),
      ),
    ));
    Future<void> settle() async {
      for (var i = 0; i < 80; i++) {
        await t.pump(const Duration(milliseconds: 16));
      }
    }

    void expectOnScreen(int index) {
      final p = find.textContaining('p${index - 1} ', findRichText: true);
      expect(p, findsOneWidget, reason: 'paragraph $index is built');
      final r = t.getRect(p);
      expect(r.top < 900 && r.bottom > 100, isTrue,
          reason: 'paragraph $index at $r');
    }

    await t.runAsync(() => Future.delayed(const Duration(milliseconds: 100)));
    await settle();
    expectOnScreen(90);
    for (final i in [91, 20, 60, 89, 2, 92]) {
      audio.setCurrentIndex(i);
      await settle();
      expectOnScreen(i);
    }
    // The text runs under the bar, to the top of the screen.
    expect(t.getRect(find.byType(ListView)).top, 0);
    expect(find.byType(AppBar), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  });
}
