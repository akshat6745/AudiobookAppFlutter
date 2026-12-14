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
  _FakeAi({this.features = const {'recap', 'ask'}, this.cast});
  final Set<String> features;
  final List<CastMember>? cast;
  final asked = <(String, int)>[];
  final spoilerFlags = <bool>[];

  @override
  Future<Set<String>> getFeatures() async => features;
  @override
  Future<List<CastMember>?> getCast(String novelSlug) async => cast;
  @override
  Future<AskTurn> ask(
    String novelSlug,
    String question,
    List<AskTurn> history, {
    bool spoilers = false,
  }) async {
    asked.add((question, history.length));
    spoilerFlags.add(spoilers);
    if (question == 'fail') throw AskError('Back tomorrow!');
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
      'features are empty when the server has none or is unreachable',
      () async {
        expect(
          await _api(
            _Canned(200, {
              'features': ['ask', 'recap'],
            }),
          ).getFeatures(),
          {'ask', 'recap'},
        );
        expect(await _api(_Canned(500)).getFeatures(), isEmpty);
      },
    );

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
        find.text('Knows only what you\'ve heard. No spoilers.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Allow spoilers'));
      await tester.pumpAndSettle();
      expect(
        find.text('Spoilers on: answers can reveal what happens later.'),
        findsOneWidget,
      );
      await tester.tap(find.text('What just happened?'));
      await tester.pumpAndSettle();
      expect(ai.spoilerFlags, [true]);
      expect(find.text('Spoilers · Based on Chapter 2'), findsOneWidget);
    });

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
