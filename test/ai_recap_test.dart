import 'dart:convert';
import 'dart:typed_data';

import 'package:audiobook_app/providers/ai_providers.dart';
import 'package:audiobook_app/providers/auth_providers.dart';
import 'package:audiobook_app/providers/progress_providers.dart';
import 'package:audiobook_app/services/ai_api.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// Answers every request with one canned status + body.
class _CannedAdapter implements HttpClientAdapter {
  _CannedAdapter(this.status, [this.body]);
  final int status;
  final Object? body;
  RequestOptions? last;

  @override
  Future<ResponseBody> fetch(RequestOptions options,
      Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    last = options;
    final bytes = body == null ? <int>[] : utf8.encode(jsonEncode(body));
    return ResponseBody.fromBytes(bytes, status, headers: {
      Headers.contentTypeHeader: ['application/json'],
    });
  }

  @override
  void close({bool force = false}) {}
}

AiApi _api(_CannedAdapter adapter) =>
    AiApi(Dio(BaseOptions(baseUrl: 'https://example.test'))
      ..httpClientAdapter = adapter);

const _recapJson = {
  'novel': 'book',
  'currentChapter': 5,
  'chapters': [
    {'chapterNumber': 3, 'title': 'Three', 'summary': 'Mara reached the city.'},
    {'chapterNumber': 4, 'title': null, 'summary': '  '},
    {'chapterNumber': 4, 'summary': 'The guard let her in.'},
  ],
};

class _Progress extends ProgressNotifier {
  _Progress() : super(null);
  void put(String slug, ReadingPosition p) => state = {...state, slug: p};
}

class _Auth extends AuthNotifier {
  _Auth() : super(initialUser: 'first');
  void become(String user) => state = AuthState(user: user);
}

class _FakeAi extends AiApi {
  _FakeAi(this.recap);
  final Recap? recap;
  int calls = 0;
  @override
  Future<Recap?> getRecap(String novelSlug) async {
    calls++;
    return recap;
  }
}

void main() {
  group('Recap.fromJson', () {
    test('keeps chapters with a summary, in order', () {
      final r = Recap.fromJson(_recapJson)!;
      expect(r.currentChapter, 5);
      expect(r.chapters.map((c) => c.chapterNumber), [3, 4]);
      expect(r.chapters.first.title, 'Three');
      expect(r.narrationLines('Book'), [
        'Previously, in Book.',
        'Mara reached the city.',
        'The guard let her in.',
      ]);
    });

    test('adds what happened so far in this chapter', () {
      final r = Recap.fromJson({
        'currentChapter': 6,
        'chapters': [],
        'soFar': {
          'sections': ['She found the door.', ' '],
        },
      })!;
      expect(r.narrationLines('Book'), [
        'Previously, in Book.',
        'So far in this chapter.',
        'She found the door.',
      ]);
      expect(r.description, 'Recap of this chapter so far');
    });

    test("is described with the book's own chapter numbers", () {
      final r = Recap.fromJson({
        'currentChapter': 9,
        'chapters': [
          {'chapterNumber': 7, 'title': 'III', 'summary': 'a'},
          {'chapterNumber': 8, 'title': 'CHAPTER IV.', 'summary': 'b'},
        ],
        'soFar': null,
      })!;
      expect(r.description, 'Recap of Chapter 3 to Chapter 4');
    });

    test('is null for empty or malformed bodies', () {
      expect(Recap.fromJson(null), isNull);
      expect(Recap.fromJson('nope'), isNull);
      expect(Recap.fromJson({'chapters': []}), isNull);
      expect(Recap.fromJson({'chapters': 'x'}), isNull);
    });
  });

  group('AiApi.getRecap', () {
    test('parses a 200 and sends the novel slug', () async {
      final adapter = _CannedAdapter(200, _recapJson);
      final r = await _api(adapter).getRecap('book');
      expect(r!.chapters, hasLength(2));
      expect(adapter.last!.path, '/ai/recap');
      expect(adapter.last!.queryParameters, {'novel': 'book'});
    });

    test('is null when nothing is ready (204)', () async {
      expect(await _api(_CannedAdapter(204)).getRecap('book'), isNull);
    });

    test('is null when the server has AI off (404) or errors', () async {
      expect(await _api(_CannedAdapter(404, {'detail': 'off'})).getRecap('b'),
          isNull);
      expect(await _api(_CannedAdapter(500)).getRecap('b'), isNull);
    });
  });

  group('recapDue', () {
    final now = DateTime.utc(2026, 12, 1, 12);
    test('only after more than a day', () {
      expect(recapDue(null, now), isFalse);
      expect(recapDue(now.subtract(const Duration(hours: 23)), now), isFalse);
      expect(recapDue(now.subtract(const Duration(hours: 25)), now), isTrue);
    });
  });

  group('recap providers', () {
    late _Progress progress;
    late ProviderContainer c;
    late _FakeAi ai;

    void setUpWith(Recap? recap) {
      progress = _Progress();
      ai = _FakeAi(recap);
      c = ProviderContainer(overrides: [
        progressProvider.overrideWith((_) => progress),
        aiApiProvider.overrideWithValue(ai),
      ]);
      addTearDown(c.dispose);
    }

    final old = DateTime.now().subtract(const Duration(days: 3));
    final recap = Recap.fromJson(_recapJson);

    test('no gap: no fetch, nothing shown', () async {
      setUpWith(recap);
      progress.put('book', ReadingPosition(chapter: 5, updatedAt: DateTime.now()));
      expect(await c.read(recapProvider('book').future), isNull);
      expect(ai.calls, 0);
    });

    test('a day-old listen fetches the recap', () async {
      setUpWith(recap);
      progress.put('book', ReadingPosition(chapter: 5, updatedAt: old));
      expect(await c.read(recapProvider('book').future), isNotNull);
      expect(ai.calls, 1);
    });

    test('the gap survives playback refreshing the timestamp', () {
      setUpWith(recap);
      progress.put('book', ReadingPosition(chapter: 5, updatedAt: old));
      expect(c.read(recapDueProvider('book')), isTrue);
      progress.put('book', ReadingPosition(chapter: 5, updatedAt: DateTime.now()));
      expect(c.read(recapDueProvider('book')), isTrue);
      // A new foreground session measures afresh.
      c.read(recapSessionStampsProvider).clear();
      c.invalidate(recapDueProvider('book'));
      expect(c.read(recapDueProvider('book')), isFalse);
    });

    test('hidden once played this session', () {
      setUpWith(recap);
      progress.put('book', ReadingPosition(chapter: 5, updatedAt: old));
      expect(c.read(recapDueProvider('book')), isTrue);
      c.read(recapPlayedProvider.notifier).update((s) => {...s, 'book'});
      expect(c.read(recapDueProvider('book')), isFalse);
    });

    test('the gap and "played" belong to one account', () async {
      final auth = _Auth();
      progress = _Progress();
      c = ProviderContainer(overrides: [
        authProvider.overrideWith((_) => auth),
        progressProvider.overrideWith((_) => progress),
        aiApiProvider.overrideWithValue(_FakeAi(recap)),
      ]);
      addTearDown(c.dispose);
      progress.put('book', ReadingPosition(chapter: 5, updatedAt: old));
      progress.put('other', ReadingPosition(chapter: 5, updatedAt: old));
      expect(c.read(recapDueProvider('book')), isTrue);
      c.read(recapPlayedProvider.notifier).update((s) => {...s, 'other'});
      expect(c.read(recapDueProvider('other')), isFalse);
      auth.become('second'); // who listened to the first a minute ago
      progress.put('book', ReadingPosition(chapter: 5, updatedAt: DateTime.now()));
      expect(c.read(recapDueProvider('book')), isFalse);
      expect(c.read(recapDueProvider('other')), isTrue);
    });
  });
}
