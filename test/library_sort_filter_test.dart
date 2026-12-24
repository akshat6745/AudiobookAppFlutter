import 'package:audiobook_app/lumen/aura_palette.dart';
import 'package:audiobook_app/lumen/lumen_root.dart';
import 'package:audiobook_app/lumen/lumen_settings.dart';
import 'package:audiobook_app/models/novel.dart';
import 'package:audiobook_app/providers/ai_providers.dart';
import 'package:audiobook_app/providers/library_provider.dart';
import 'package:audiobook_app/providers/progress_providers.dart';
import 'package:audiobook_app/screens/novel_list_screen.dart';
import 'package:audiobook_app/services/storage.dart';
import 'package:audiobook_app/theme/app_theme.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Progress extends ProgressNotifier {
  _Progress() : super(null) {
    state = {
      'emma': ReadingPosition(chapter: 1, updatedAt: DateTime.utc(2026, 1, 1)),
      'walden': ReadingPosition(chapter: 2, updatedAt: DateTime.utc(2026, 2, 1)),
    };
  }
}

Novel _book(String title, String? author, {bool mine = false}) => Novel(
      id: title,
      title: title,
      author: author,
      chapterCount: 9,
      source: NovelSource.cloudflareD1,
      slug: title.toLowerCase(),
      description: null,
      isPublic: true,
      isOwner: mine,
    );

/// In the order the server sends them.
final _books = [
  _book('Emma', 'Jane Austen'),
  _book('dracula', null, mine: true),
  _book('Walden', 'Henry Thoreau'),
  _book('Carmilla', 'le Fanu'),
];

Future<void> _open(WidgetTester t,
    {required bool lumen, Future<List<Novel>> Function()? load}) async {
  t.view.physicalSize = const Size(412, 2400);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final router = GoRouter(initialLocation: '/novels', routes: [
    GoRoute(
        path: '/novels',
        builder: (_, _) => const Scaffold(body: NovelListScreen())),
  ]);
  addTearDown(router.dispose);
  await t.pumpWidget(ProviderScope(
    overrides: [
      progressProvider.overrideWith((_) => _Progress()),
      libraryNovelsProvider.overrideWith((_) => (load ?? () async => _books)()),
      lumenSettingsProvider.overrideWith((_) =>
          LumenSettingsNotifier(load: false)
            ..state = LumenSettings(enabled: lumen)),
      auraForSlugProvider.overrideWith((_, _) async => AuraColors.fallback),
      recapProvider.overrideWith((_, _) async => null),
      aiFeaturesProvider.overrideWith((_) async => const <String>{}),
    ],
    child: MaterialApp.router(
      theme: lumen ? buildLumenTheme() : buildTheme(),
      routerConfig: router,
    ),
  ));
  await _settle(t);
}

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 8; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

/// Every book on the main shelf, first to last. A book that also appears in
/// the resume card or the Continue row counts where it stands lowest.
List<String> _shelf(WidgetTester t) {
  final at = <String, Offset>{};
  for (final b in _books) {
    // Covers without art also print the title.
    for (final e in find.text(b.title).evaluate()) {
      final o = (e.renderObject! as RenderBox).localToGlobal(Offset.zero);
      final old = at[b.title];
      if (old == null || o.dy > old.dy) at[b.title] = o;
    }
  }
  return at.keys.toList()
    ..sort((a, b) {
      final dy = at[a]!.dy.compareTo(at[b]!.dy);
      return (at[a]!.dy - at[b]!.dy).abs() > 60
          ? dy
          : at[a]!.dx.compareTo(at[b]!.dx);
    });
}

Future<void> _choose(WidgetTester t, String option) async {
  await t.tap(find.byTooltip('Sort and filter'));
  await _settle(t);
  // The whole menu row takes the tap, not its text.
  await t.tap(find.text(option).last, warnIfMissed: false);
  await _settle(t);
}

void main() {
  testWidgets('Lumen: the shelf cannot be filtered while picking books',
      (t) async {
    await _open(t, lumen: true);
    await t.longPress(find.text('dracula').last);
    await _settle(t);
    expect(find.text('1 selected'), findsOneWidget);
    await t.tap(find.byTooltip('Sort and filter'));
    await _settle(t);
    expect(find.text('Not started'), findsNothing);
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await (await Storage.prefs).clear();
  });

  for (final lumen in [true, false]) {
    final look = lumen ? 'Lumen' : 'Lamplight';

    testWidgets('$look: sorts by title, author and last read', (t) async {
      await _open(t, lumen: lumen);
      expect(_shelf(t), ['Emma', 'dracula', 'Walden', 'Carmilla']);

      await _choose(t, 'Title');
      expect(_shelf(t), ['Carmilla', 'dracula', 'Emma', 'Walden']);

      await _choose(t, 'Author');
      expect(_shelf(t), ['Walden', 'Emma', 'Carmilla', 'dracula'],
          reason: 'capitals ignored, no author last');

      await _choose(t, 'Recently read');
      expect(_shelf(t), ['Walden', 'Emma', 'dracula', 'Carmilla'],
          reason: 'unread books keep their order at the end');
    });

    testWidgets('$look: the chosen order is still there next time', (t) async {
      await _open(t, lumen: lumen);
      await _choose(t, 'Title');
      await t.pumpWidget(const SizedBox());
      await _open(t, lumen: lumen);
      expect(_shelf(t), ['Carmilla', 'dracula', 'Emma', 'Walden']);
    });

    testWidgets('$look: filters, and says so when nothing is left', (t) async {
      await _open(t, lumen: lumen);
      await _choose(t, 'Not started');
      expect(_shelf(t), ['dracula', 'Carmilla']);
      await _choose(t, 'Started');
      expect(_shelf(t), ['Emma', 'Walden']);
      await _choose(t, 'My uploads');
      expect(_shelf(t), ['dracula']);

      if (lumen) await t.tap(find.byTooltip('Search your library'));
      await _settle(t);
      await t.enterText(find.byType(TextField), 'emma');
      await _settle(t);
      expect(find.text('No matches'), findsOneWidget);
      await t.tap(find.text('Show all books'));
      await _settle(t);
      expect(_shelf(t), ['Emma']);
    });

    testWidgets('$look: a failed pull to refresh keeps the books and says why',
        (t) async {
      DioException? error;
      await _open(t, lumen: lumen, load: () async {
        if (error != null) throw error!;
        return _books;
      });
      error = DioException(requestOptions: RequestOptions());
      await t.fling(find.text('dracula').last, const Offset(0, 600), 2000);
      await _settle(t);
      await t.pump(const Duration(seconds: 1));
      expect(_shelf(t), hasLength(4));
      expect(find.textContaining('Check your connection'), findsOneWidget);
      error = null;
      await t.fling(find.text('dracula').last, const Offset(0, 600), 2000);
      await _settle(t);
      expect(_shelf(t), hasLength(4));
    });

    testWidgets('$look: a server that fails is not called a bad connection',
        (t) async {
      final o = RequestOptions();
      await _open(t, lumen: lumen, load: () async => throw DioException(
          requestOptions: o,
          response: Response(requestOptions: o, statusCode: 502)));
      expect(find.textContaining("server isn't responding"), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
    });

    testWidgets('$look: one tap clears the search', (t) async {
      await _open(t, lumen: lumen);
      if (lumen) await t.tap(find.byTooltip('Search your library'));
      await _settle(t);
      expect(find.byTooltip('Clear search'), findsNothing);
      await t.enterText(find.byType(TextField), 'walden');
      await _settle(t);
      expect(_shelf(t), ['Walden']);

      await t.tap(find.byTooltip('Clear search'));
      await _settle(t);
      expect(t.widget<TextField>(find.byType(TextField)).controller!.text, '');
      expect(_shelf(t), hasLength(4));
      expect(find.byTooltip('Clear search'), findsNothing);
      expect(t.testTextInput.isVisible, isTrue, reason: 'ready to type again');
    });
  }
}
