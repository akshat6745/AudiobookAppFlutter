import 'dart:convert';
import 'dart:typed_data';

import 'package:audiobook_app/models/novel.dart';
import 'package:audiobook_app/providers/ai_providers.dart';
import 'package:audiobook_app/providers/progress_providers.dart';
import 'package:audiobook_app/services/ai_api.dart';
import 'package:audiobook_app/theme/app_theme.dart';
import 'package:audiobook_app/widgets/story_sheet.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _Canned implements HttpClientAdapter {
  _Canned(this.status, [this.body]);
  final int status;
  final Object? body;
  RequestOptions? last;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    last = options;
    final bytes = body == null ? <int>[] : utf8.encode(jsonEncode(body));
    return ResponseBody.fromBytes(
      bytes,
      status,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

AiApi _api(_Canned a) => AiApi(
  Dio(BaseOptions(baseUrl: 'https://example.test'))..httpClientAdapter = a,
);

const _castJson = {
  'novel': 'book',
  'currentChapter': 3,
  'characters': [
    {
      'name': 'Vin',
      'role': 'street thief',
      'aliases': [],
      'facts': ['Hears Reen'],
      'appearances': 3,
      'firstChapter': 1,
      'firstChapterLabel': 'Chapter 1',
    },
    {
      'name': 'Kelsier',
      'role': 'crew leader',
      'aliases': ['the Survivor'],
      'facts': ['Survived the Pits of Hathsin'],
      'appearances': 1,
      'firstChapter': 2,
      'firstChapterLabel': 'Chapter 2',
    },
    {'name': '  ', 'role': 'ignored'},
  ],
};

class _Progress extends ProgressNotifier {
  _Progress() : super(null);
}

class _FakeAi extends AiApi {
  _FakeAi({
    this.features = const {'recap', 'ask'},
    this.cast,
    this.freeLeft,
  });
  int? freeLeft;
  int casts = 0;
  final Set<String> features;
  final List<CastMember>? cast;
  final asked = <(String, int)>[];
  final spoilerFlags = <bool>[];

  @override
  Future<AiStatus> getStatus() async => AiStatus(
    features: features,
    freeAsksLeft: freeLeft,
    askDailyLimit: freeLeft == null ? null : 5,
  );
  @override
  Future<List<CastMember>?> getCast(String novelSlug) async {
    casts++;
    return cast;
  }
  @override
  Future<AskTurn> ask(
    String novelSlug,
    String question,
    List<AskTurn> history, {
    bool spoilers = false,
  }) async {
    asked.add((question, history.length));
    spoilerFlags.add(spoilers);
    if (question == 'broken') throw TypeError();
    if (question == 'fail') throw AskError('Back tomorrow!');
    if (freeLeft != null) freeLeft = freeLeft! - 1;
    return AskTurn(
      question,
      answer: 'Answer to $question',
      source: 'model',
      chapterLabels: const ['Chapter 2'],
      spoilers: spoilers,
    );
  }
}

const _novel = Novel(
  id: 'book',
  title: 'The Book',
  author: null,
  chapterCount: 10,
  source: NovelSource.cloudflareD1,
  slug: 'book',
  description: null,
  isPublic: true,
);

void main() {
  group('AiApi', () {
    test('parses the cast, dropping nameless entries', () async {
      final cast = await _api(_Canned(200, _castJson)).getCast('book');
      expect(cast!.map((c) => c.name), ['Vin', 'Kelsier']);
      expect(cast[1].aliases, ['the Survivor']);
      expect(cast[1].firstChapterLabel, 'Chapter 2');
      expect(cast[1].matches('survivor'), isTrue);
      expect(cast[0].matches('survivor'), isFalse);
    });

    test('no cast when AI is off or nothing is known', () async {
      expect(
        await _api(_Canned(404, {'detail': 'off'})).getCast('book'),
        isNull,
      );
      expect(await _api(_Canned(204)).getCast('book'), isNull);
    });

    test(
      'status reads features and the free questions left',
      () async {
        final free = await _api(
          _Canned(200, {
            'features': ['ask', 'recap'],
            'plan': 'free',
            'ask_daily_limit': 5,
            'free_asks_left': 0,
          }),
        ).getStatus();
        expect(free.features, {'ask', 'recap'});
        expect(free.needsPro, isTrue);
        final pro = await _api(
          _Canned(200, {
            'features': ['ask'],
            'plan': 'pro',
            'ask_daily_limit': null,
            'free_asks_left': null,
          }),
        ).getStatus();
        expect(pro.freeAsksLeft, isNull);
        expect(pro.needsPro, isFalse);
        // An older backend sends only the features.
        final old = await _api(
          _Canned(200, {
            'features': ['ask'],
          }),
        ).getStatus();
        expect(old.needsPro, isFalse);
        expect(_api(_Canned(500)).getStatus(), throwsA(isA<DioException>()));
      },
    );

    test('analysis progress reads as one line, or nothing', () async {
      final all = await _api(
        _Canned(200, {
          'novels': {
            'done': {'analysed': 96, 'active': 0},
            'part': {'analysed': 12, 'active': 0},
            'busy': {'analysed': 12, 'active': 3},
          },
        }),
      ).getAnalysis();
      expect(all['done']!.label(100), 'Recaps and characters ready');
      expect(all['part']!.label(100), 'Recaps for 12 of 100 chapters');
      expect(all['busy']!.label(100), 'Preparing recaps · 12 of 100 chapters');
      expect(const BookAnalysis(analysed: 0).label(100), isNull);
      expect(await _api(_Canned(500)).getAnalysis(), isEmpty);
    });

    test("a server crash never shows the exception's text", () async {
      expect(
        () => _api(
          _Canned(500, {'detail': 'UNIQUE constraint failed'}),
        ).ask('book', 'Q', const []),
        throwsA(
          isA<AskError>().having(
            (e) => e.message,
            'message',
            isNot(contains('UNIQUE')),
          ),
        ),
      );
    });

    test(
      'ask sends answered history and shows the server reason on errors',
      () async {
        final a = _Canned(200, {
          'answer': ' He is a thief. ',
          'source': 'glossary',
          'chapters': [2],
          'chapterLabels': ['Chapter 2'],
        });
        final t = await _api(a).ask('book', 'Who?', const [
          AskTurn('Before?', answer: 'Yes.'),
          AskTurn('Failed?', error: 'x'),
        ]);
        expect(t.answer, 'He is a thief.');
        expect(t.sourceNote, 'From the character notes · Chapter 2');
        expect((a.last!.data as Map)['history'], [
          {'question': 'Before?', 'answer': 'Yes.'},
        ]);
        expect(
          () => _api(
            _Canned(429, {'detail': 'Back tomorrow!'}),
          ).ask('book', 'Q', const []),
          throwsA(
            isA<AskError>().having(
              (e) => e.message,
              'message',
              'Back tomorrow!',
            ),
          ),
        );
      },
    );

    test('one field of the wrong type does not lose the rest', () async {
      final turn = await _api(
        _Canned(200, {
          'answer': 'A thief.',
          'source': 7,
          'chapterLabels': 'Chapter 2',
        }),
      ).ask('book', 'Who is Vin?', const []);
      expect((turn.answer, turn.source), ('A thief.', null));

      final cast = await _api(
        _Canned(200, {
          'characters': [
            {
              'name': 'Vin',
              'role': 1,
              'appearances': '3',
              'firstChapterLabel': 2,
            },
          ],
        }),
      ).getCast('book');
      expect(cast!.single.name, 'Vin');

      final recap = await _api(
        _Canned(200, {
          'currentChapter': '3',
          'chapters': [
            {'chapterNumber': 1, 'title': 5, 'summary': 'It began.'},
          ],
        }),
      ).getRecap('book');
      expect(recap!.chapters.single.summary, 'It began.');

      final analysis = await _api(
        _Canned(200, {
          'novels': {
            'a': {'analysed': '3'},
            'b': {'analysed': 4},
          },
        }),
      ).getAnalysis();
      expect(analysis['b']!.analysed, 4);
    });

    test('Ask never stays on "Thinking" after an unexpected error', () async {
      final c = ProviderContainer(
        overrides: [aiApiProvider.overrideWithValue(_FakeAi())],
      );
      addTearDown(c.dispose);
      c.listen(askProvider('book'), (_, _) {});
      final ask = c.read(askProvider('book').notifier);
      await ask.send('broken');
      expect(ask.busy, isFalse);
      expect(c.read(askProvider('book')).last.error, isNotNull);
    });

    test('source notes name the chapters', () {
      expect(
        const AskTurn(
          'q',
          answer: 'a',
          chapterLabels: ['Chapter 3', 'Chapter 5', 'Prologue'],
        ).sourceNote,
        'Based on Chapter 3, Chapter 5 and Prologue',
      );
      expect(
        const AskTurn('q', answer: 'a').sourceNote,
        'Based on the story so far',
      );
    });
  });

  group('providers', () {
    ProviderContainer make(_FakeAi ai) {
      final c = ProviderContainer(
        overrides: [
          progressProvider.overrideWith((_) => _Progress()),
          aiApiProvider.overrideWithValue(ai),
        ],
      );
      addTearDown(c.dispose);
      return c;
    }

    test('cast is not fetched when recaps are off', () async {
      final c = make(
        _FakeAi(
          features: {'ask'},
          cast: const [CastMember(name: 'Vin')],
        ),
      );
      expect(await c.read(castProvider('book').future), isNull);
    });

    test(
      'conversation keeps answers and errors, sending answered history',
      () async {
        final ai = _FakeAi();
        final c = make(ai);
        final n = c.read(askProvider('book').notifier);
        await n.send('one');
        await n.send('fail');
        await n.send('two');
        final turns = c.read(askProvider('book'));
        expect(turns.map((t) => t.answer ?? t.error), [
          'Answer to one',
          'Back tomorrow!',
          'Answer to two',
        ]);
        expect(ai.asked, [('one', 0), ('fail', 1), ('two', 1)]);
      },
    );

    test(
      'spoiler answers are sent as history only while spoilers are on',
      () async {
        final ai = _FakeAi();
        final c = make(ai);
        final n = c.read(askProvider('book').notifier);
        expect(c.read(askSpoilersProvider('book')), isFalse);
        c.read(askSpoilersProvider('book').notifier).state = true;
        await n.send('one');
        await n.send('two');
        c.read(askSpoilersProvider('book').notifier).state = false;
        await n.send('three');
        expect(ai.spoilerFlags, [true, true, false]);
        expect(ai.asked, [('one', 0), ('two', 1), ('three', 0)]);
        expect(c.read(askProvider('book')).map((t) => t.spoilers), [
          true,
          true,
          false,
        ]);
        expect(c.read(askSpoilersProvider('other')), isFalse);
      },
    );
  });

  group('StorySheet', () {
    Future<void> pump(WidgetTester tester, _FakeAi ai) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            progressProvider.overrideWith((_) => _Progress()),
            aiApiProvider.overrideWithValue(ai),
          ],
          child: MaterialApp(
            theme: buildTheme(),
            home: const Scaffold(body: StorySheet(novel: _novel)),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('asks, then shows the cast with details on tap', (
      tester,
    ) async {
      final cast = CastMember.listFromJson(_castJson);
      await pump(tester, _FakeAi(cast: cast));
      expect(find.text('Ask'), findsWidgets);
      await tester.tap(find.text('What just happened?'));
      await tester.pumpAndSettle();
      expect(find.text('Answer to What just happened?'), findsOneWidget);
      expect(find.text('Based on Chapter 2'), findsOneWidget);

      await tester.tap(find.text('Characters'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Kelsier'));
      await tester.pumpAndSettle();
      expect(find.text('Survived the Pits of Hathsin'), findsOneWidget);
      expect(find.text('Also called the Survivor'), findsOneWidget);
      expect(find.text('First met in Chapter 2'), findsOneWidget);
    });

    testWidgets('spoilers switch changes the header and marks answers', (
      tester,
    ) async {
      final ai = _FakeAi();
      await pump(tester, ai);
      expect(
        find.textContaining('Only what you\'ve heard'),
        findsOneWidget,
      );
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('The whole book'),
        findsOneWidget,
      );
      await tester.tap(find.text('What just happened?'));
      await tester.pumpAndSettle();
      expect(ai.spoilerFlags, [true]);
      expect(find.text('Spoilers · Based on Chapter 2'), findsOneWidget);
    });

    testWidgets('counts free questions down, then shows the Pro card', (
      tester,
    ) async {
      final ai = _FakeAi(
        freeLeft: 2,
        cast: CastMember.listFromJson(_castJson),
      );
      await pump(tester, ai);
      expect(find.text('2 free questions left today'), findsOneWidget);
      await tester.tap(find.text('What just happened?'));
      await tester.pumpAndSettle();
      expect(find.text('1 free question left today'), findsOneWidget);
      await tester.tap(find.text("Remind me who's who so far"));
      await tester.pumpAndSettle();
      expect(find.text("That's today's free questions"), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      expect(find.text("Answer to Remind me who's who so far"), findsOneWidget);
      expect(ai.casts, 1); // a new count doesn't refetch the characters
    });

    testWidgets('a failed question can be asked again', (tester) async {
      final ai = _FakeAi();
      await pump(tester, ai);
      await tester.enterText(find.byType(TextField), 'fail');
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(ai.asked.map((a) => a.$1), ['fail', 'fail']);
      expect(find.text('fail'), findsOneWidget);
    });

    for (final (screen, keyboard, scale) in [
      (const Size(800, 360), 200.0, 1.0), // a phone on its side
      (const Size(800, 360), 200.0, 2.0),
      (const Size(360, 640), 280.0, 1.0),
      (const Size(360, 640), 280.0, 2.0),
    ]) {
      testWidgets('the question field stays in view while typing at '
          '${screen.width.round()}x${screen.height.round()}, ${scale}x text', (
        tester,
      ) async {
        tester.view
          ..physicalSize = screen
          ..devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearAllTestValues);
        final ai = _FakeAi(
          freeLeft: 5,
          cast: CastMember.listFromJson(_castJson),
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              progressProvider.overrideWith((_) => _Progress()),
              aiApiProvider.overrideWithValue(ai),
            ],
            child: MaterialApp(
              theme: buildTheme(),
              home: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () => showStorySheet(context, _novel),
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        final field = find.byType(TextField);
        await tester.ensureVisible(field);
        await tester.tap(field);
        await tester.pump();
        tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.enterText(field, 'Who is Vin?');
        await tester.pump();
        final box = tester.getRect(field);
        expect(box.top, greaterThanOrEqualTo(0));
        expect(box.bottom, lessThanOrEqualTo(screen.height - keyboard));
        await tester.tap(find.byTooltip('Ask'));
        await tester.pumpAndSettle();
        expect(ai.asked.single.$1, 'Who is Vin?');
        // The rest is back when the keyboard is gone.
        tester.view.viewInsets = FakeViewPadding.zero;
        await tester.pumpAndSettle();
        expect(find.byType(Switch), findsOneWidget);
        expect(find.byTooltip('Close'), findsOneWidget);
      });
    }

    testWidgets('cast only: no tabs', (tester) async {
      await pump(
        tester,
        _FakeAi(features: {'recap'}, cast: CastMember.listFromJson(_castJson)),
      );
      expect(find.byType(TabBar), findsNothing);
      expect(find.text('Vin'), findsOneWidget);
    });
  });
}
