import 'dart:async';

import 'package:audiobook_app/models/user_progress.dart';
import 'package:dio/dio.dart';
import 'package:audiobook_app/providers/progress_providers.dart';
import 'package:audiobook_app/services/user_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// In-memory stand-in for the backend's user_progress row per novel, with
/// the same "omit paragraph keeps it for the same chapter" rule.
class FakeProgressApi extends UserApi {
  final Map<String, (int, int?)> rows = {};
  final List<(String, int, int?)> writes = [];
  int clock = 0;

  /// When set, getUserProgress waits on it (to simulate a slow GET).
  Completer<void>? holdReads;

  /// Fail this many upcoming writes with [failWith] (default: no response).
  int failWrites = 0;
  Object failWith = DioException(requestOptions: RequestOptions());

  /// Store the next write, but lose the answer on the way back.
  bool loseAnswer = false;

  /// Real server timestamps per novel (overrides the synthetic clock).
  final Map<String, DateTime> stamps = {};

  UserProgress _row(String slug) => UserProgress(
        novelName: slug,
        lastChapterRead: rows[slug]!.$1,
        lastParagraphIndex: rows[slug]!.$2,
        lastReadDate:
            stamps[slug] ?? DateTime(2026, 1, 1).add(Duration(seconds: clock)),
      );

  @override
  Future<UserProgress?> saveProgress({
    required String novelSlug,
    required int lastChapterRead,
    int? paragraphIndex,
  }) async {
    writes.add((novelSlug, lastChapterRead, paragraphIndex));
    if (failWrites > 0) {
      failWrites--;
      throw failWith;
    }
    final old = rows[novelSlug];
    final para = paragraphIndex ??
        (old != null && old.$1 == lastChapterRead ? old.$2 : null);
    rows[novelSlug] = (lastChapterRead, para);
    clock++;
    if (loseAnswer) {
      loseAnswer = false;
      throw failWith;
    }
    return _row(novelSlug);
  }

  bool failReads = false;

  @override
  Future<List<UserProgress>> getUserProgress() async {
    if (failReads) throw DioException(requestOptions: RequestOptions());
    final snapshot = {for (final k in rows.keys) k: _row(k)};
    await holdReads?.future;
    return snapshot.values.toList();
  }

  @override
  Future<UserProgress?> getNovelProgress({required String novelSlug}) async =>
      rows.containsKey(novelSlug) ? _row(novelSlug) : null;

  /// Another device (the website) writing directly to the server.
  void writeFromWebsite(String slug, int chapter, int? paragraph,
      {DateTime? at}) {
    rows[slug] = (chapter, paragraph);
    if (at != null) stamps[slug] = at;
    clock++;
  }
}

Future<void> pump() => Future<void>.delayed(Duration.zero);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeProgressApi api;
  late ProgressNotifier notifier;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    api = FakeProgressApi();
    notifier = ProgressNotifier('reader', api: api,
        writeInterval: const Duration(milliseconds: 60));
    await notifier.ready;
  });

  tearDown(() => notifier.dispose());

  test('index conversion: app index 0 is the title line', () {
    expect(ReadingPosition.toBackend(0), 0);
    expect(ReadingPosition.toBackend(5), 4);
    expect(ReadingPosition.fromBackend(4), 5);
    expect(ReadingPosition.toBackend(null), isNull);
    expect(ReadingPosition.fromBackend(null), isNull);
  });

  test('a position set on the website wins on refresh, even an earlier one',
      () async {
    await notifier.recordPosition('wok', 12, 30);
    api.writeFromWebsite('wok', 9, 4); // went back a few chapters on laptop
    await notifier.refresh(force: true);
    expect(notifier.state['wok']!.chapter, 9);
    expect(notifier.state['wok']!.paragraph, 5); // backend 4 → app 5
  });

  test('positions are written to the server with the backend index', () async {
    await notifier.recordPosition('wok', 3, 8);
    expect(api.writes.single, ('wok', 3, 7));
    expect(api.rows['wok'], (3, 7));
  });

  test('paragraph writes are throttled; the latest one is guaranteed',
      () async {
    await notifier.recordPosition('wok', 3, 1); // sent now (first write)
    await notifier.recordPosition('wok', 3, 2); // throttled
    await notifier.recordPosition('wok', 3, 3); // throttled, replaces 2
    expect(api.writes.length, 1);
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(api.writes.length, 2);
    expect(api.rows['wok'], (3, 2)); // app 3 → backend 2
  });

  test('a chapter change is sent immediately, bypassing the throttle',
      () async {
    await notifier.recordPosition('wok', 3, 1);
    await notifier.recordPosition('wok', 4, 1);
    expect(api.writes.map((w) => w.$2), [3, 4]);
  });

  test('flush sends the pending position right away', () async {
    await notifier.recordPosition('wok', 3, 1);
    await notifier.recordPosition('wok', 3, 9);
    expect(api.writes.length, 1);
    await notifier.flush();
    expect(api.writes.length, 2);
    expect(api.rows['wok'], (3, 8));
  });

  test('a slow refresh cannot roll back a newer local position', () async {
    await notifier.recordPosition('wok', 3, 1);
    api.holdReads = Completer<void>();
    final refreshing = notifier.refresh(force: true); // snapshot: ch3 p1
    await notifier.recordPosition('wok', 5, 2); // user moves on meanwhile
    api.holdReads!.complete();
    await refreshing;
    expect(notifier.state['wok']!.chapter, 5);
    expect(notifier.state['wok']!.paragraph, 2);
  });

  test('a pending (unsent) write is not overwritten by refresh', () async {
    await notifier.recordPosition('wok', 3, 1);
    await notifier.recordPosition('wok', 3, 6); // throttled, pending
    api.writeFromWebsite('wok', 3, 0);
    await notifier.refresh(force: true);
    expect(notifier.state['wok']!.paragraph, 6);
    await notifier.flush();
    expect(api.rows['wok'], (3, 5));
  });

  test('opening the same chapter keeps the server paragraph', () async {
    api.writeFromWebsite('wok', 7, 20);
    await notifier.refresh(force: true);
    await notifier.updateProgress('wok', 7);
    expect(api.writes.last, ('wok', 7, null)); // no paragraph sent
    expect(api.rows['wok'], (7, 20)); // server kept it
    expect(notifier.state['wok']!.paragraph, 21);
  });

  test('opening a chapter does not drop a pending paragraph write', () async {
    await notifier.recordPosition('wok', 7, 1);
    await notifier.recordPosition('wok', 7, 15); // pending
    await notifier.updateProgress('wok', 7);
    await notifier.flush();
    expect(api.rows['wok'], (7, 14));
  });

  test('detects when another device moved the bookmark', () async {
    await notifier.recordPosition('wok', 7, 10);
    expect(notifier.lastAckedFromThisDevice('wok')!
        .samePlace(notifier.state['wok']), isTrue);
    api.writeFromWebsite('wok', 9, 0);
    await notifier.refresh(force: true);
    expect(notifier.lastAckedFromThisDevice('wok')!
        .samePlace(notifier.state['wok']), isFalse);
  });

  group('failed writes', () {
    test('a failed write stays queued and goes out on the next flush',
        () async {
      api.failWrites = 1;
      await notifier.recordPosition('wok', 3, 8);
      expect(api.rows['wok'], isNull); // first attempt failed
      await notifier.flush();
      expect(api.rows['wok'], (3, 7));
      expect(api.writes.length, 2);
    });

    test('refresh does not roll back an unsent position', () async {
      api.writeFromWebsite('wok', 1, 0,
          at: DateTime.now().toUtc().subtract(const Duration(hours: 1)));
      api.failWrites = 1;
      await notifier.recordPosition('wok', 3, 8);
      await notifier.refresh(force: true);
      expect(notifier.state['wok']!.chapter, 3);
      expect(notifier.state['wok']!.paragraph, 8);
      await notifier.flush();
      expect(api.rows['wok'], (3, 7));
    });

    test('a newer write from another device beats the stale retry', () async {
      api.failWrites = 1;
      await notifier.recordPosition('wok', 3, 8); // phone offline
      api.writeFromWebsite('wok', 9, 2,
          at: DateTime.now().toUtc().add(const Duration(seconds: 5)));
      await notifier.refresh(force: true);
      expect(notifier.state['wok']!.chapter, 9);
      final before = api.writes.length;
      await notifier.flush();
      expect(api.writes.length, before); // nothing resent
      expect(api.rows['wok'], (9, 2));
    });

    test('the retry itself notices a newer write from another device',
        () async {
      api.failWrites = 1;
      await notifier.recordPosition('wok', 3, 8); // phone offline
      api.writeFromWebsite('wok', 9, 2,
          at: DateTime.now().toUtc().add(const Duration(seconds: 5)));
      await notifier.flush(); // back online, before any refresh
      expect(api.rows['wok'], (9, 2));
      expect(notifier.state['wok']!.chapter, 9);
      expect(notifier.hasUnsent('wok'), isFalse);
      // Listening on here is newer again.
      api.stamps.clear();
      await notifier.recordPosition('wok', 9, 4);
      await notifier.flush();
      expect(api.rows['wok'], (9, 3));
    });

    test('a write whose answer got lost is still ours', () async {
      await notifier.recordPosition('wok', 3, 7);
      for (final paragraph in [0, 8]) {
        api.loseAnswer = true;
        api.stamps['wok'] =
            DateTime.now().toUtc().add(const Duration(seconds: 1));
        await notifier.recordPosition('wok', 3, paragraph);
        await notifier.flush(); // the write itself
        await notifier.flush(); // the retry
        // Otherwise a paused player closes: "moved on another device".
        final here = notifier.lastAckedFromThisDevice('wok');
        expect(notifier.state['wok']!.samePlace(here), isTrue);
        expect(notifier.hasUnsent('wok'), isFalse);
      }
    });

    test("a phone clock running slow doesn't drop its own place", () async {
      await notifier.recordPosition('wok', 3, 7);
      // By the server's clock, that was written after what follows.
      api.stamps['wok'] = DateTime.now().toUtc().add(const Duration(hours: 1));
      api.failWrites = 1;
      await notifier.recordPosition('wok', 3, 8);
      await notifier.flush();
      await notifier.refresh(force: true);
      await notifier.flush();
      expect(notifier.state['wok']!.paragraph, 8);
      expect(api.rows['wok'], (3, 7));
    });

    test('a 4xx is not retried', () async {
      final req = RequestOptions(path: '/user/progress');
      api.failWith = DioException(
          requestOptions: req,
          response: Response(requestOptions: req, statusCode: 404));
      api.failWrites = 1;
      await notifier.recordPosition('gone', 1, 1);
      await notifier.flush();
      expect(api.writes.length, 1);
    });

    test('retry backoff doubles from 15 s and caps at 5 min', () {
      expect(ProgressNotifier.retryDelay(1), const Duration(seconds: 15));
      expect(ProgressNotifier.retryDelay(2), const Duration(seconds: 30));
      expect(ProgressNotifier.retryDelay(20), const Duration(minutes: 5));
    });
  });

  test('server times without a zone are read as UTC', () {
    final t = UserProgress.parseServerTime('2026-11-30 07:13:59')!;
    expect(t.isUtc, isTrue);
    expect(t, DateTime.utc(2026, 11, 30, 7, 13, 59));
    expect(UserProgress.parseServerTime('2026-11-30T07:13:59Z'),
        DateTime.utc(2026, 11, 30, 7, 13, 59));
    expect(UserProgress.parseServerTime('2026-11-30T12:43:59+05:30'),
        DateTime.utc(2026, 11, 30, 7, 13, 59));
    expect(UserProgress.parseServerTime(''), isNull);
    expect(UserProgress.parseServerTime(null), isNull);
  });

  group('closed while offline', () {
    /// The app is closed and opened again (as [user]).
    Future<ProgressNotifier> reopen([String user = 'reader']) async {
      final n = ProgressNotifier(user, api: api);
      addTearDown(n.dispose);
      await n.ready;
      await pump();
      return n;
    }

    Future<void> listenOffline() async {
      api.failWrites = 1;
      await notifier.recordPosition('wok', 12, 40);
      await pump();
    }

    test('the place is back and reaches the server', () async {
      await listenOffline();
      final again = await reopen();
      expect(again.state['wok']!.chapter, 12);
      expect(again.state['wok']!.paragraph, 40);
      expect(api.rows['wok'], (12, 39));
      // Acknowledged: a third start restores nothing.
      api.writeFromWebsite('wok', 2, 0);
      expect((await reopen()).state['wok']!.chapter, 2);
    });

    test('still offline: the place shows but nothing is sent unchecked',
        () async {
      await listenOffline();
      api.writes.clear();
      api.failReads = true;
      final again = await reopen();
      expect(again.state['wok']!.paragraph, 40);
      await again.flush();
      expect(api.writes, isEmpty);
      api.failReads = false;
      await again.refresh(force: true);
      await pump();
      expect(api.rows['wok'], (12, 39));
    });

    test('a later place from another device wins', () async {
      await listenOffline();
      api.writeFromWebsite('wok', 20, 5,
          at: DateTime.now().toUtc().add(const Duration(minutes: 1)));
      final again = await reopen();
      expect(again.state['wok']!.chapter, 20);
      expect(api.rows['wok'], (20, 5));
    });

    test('another account gets nothing', () async {
      await listenOffline();
      api.writes.clear();
      final other = await reopen('someone-else');
      expect(other.state, isEmpty);
      expect(api.writes, isEmpty);
    });
  });
}
