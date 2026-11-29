import 'dart:async';

import 'package:audiobook_app/models/user_progress.dart';
import 'package:audiobook_app/providers/progress_providers.dart';
import 'package:audiobook_app/services/user_api.dart';
import 'package:flutter_test/flutter_test.dart';

/// In-memory stand-in for the backend's user_progress row per novel, with
/// the same "omit paragraph keeps it for the same chapter" rule.
class FakeProgressApi extends UserApi {
  final Map<String, (int, int?)> rows = {};
  final List<(String, int, int?)> writes = [];
  int clock = 0;

  /// When set, getUserProgress waits on it (to simulate a slow GET).
  Completer<void>? holdReads;

  UserProgress _row(String slug) => UserProgress(
        novelName: slug,
        lastChapterRead: rows[slug]!.$1,
        lastParagraphIndex: rows[slug]!.$2,
        lastReadDate: DateTime(2026, 1, 1).add(Duration(seconds: clock)),
      );

  @override
  Future<UserProgress?> saveProgress({
    required String novelSlug,
    required int lastChapterRead,
    int? paragraphIndex,
  }) async {
    writes.add((novelSlug, lastChapterRead, paragraphIndex));
    final old = rows[novelSlug];
    final para = paragraphIndex ??
        (old != null && old.$1 == lastChapterRead ? old.$2 : null);
    rows[novelSlug] = (lastChapterRead, para);
    clock++;
    return _row(novelSlug);
  }

  @override
  Future<List<UserProgress>> getUserProgress() async {
    final snapshot = {for (final k in rows.keys) k: _row(k)};
    await holdReads?.future;
    return snapshot.values.toList();
  }

  @override
  Future<UserProgress?> getNovelProgress({required String novelSlug}) async =>
      rows.containsKey(novelSlug) ? _row(novelSlug) : null;

  /// Another device (the website) writing directly to the server.
  void writeFromWebsite(String slug, int chapter, int? paragraph) {
    rows[slug] = (chapter, paragraph);
    clock++;
  }
}

Future<void> pump() => Future<void>.delayed(Duration.zero);

void main() {
  late FakeProgressApi api;
  late ProgressNotifier notifier;

  setUp(() async {
    api = FakeProgressApi();
    notifier = ProgressNotifier('reader', api: api,
        writeInterval: const Duration(milliseconds: 60));
    await pump();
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
}
