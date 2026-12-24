import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:audiobook_app/models/chapter.dart';
import 'package:audiobook_app/models/downloaded_chapter.dart';
import 'package:audiobook_app/providers/download_providers.dart';
import 'package:audiobook_app/providers/library_provider.dart';
import 'package:audiobook_app/providers/tts_engine_provider.dart';
import 'package:audiobook_app/screens/downloads_screen.dart';
import 'package:audiobook_app/services/chapter_api.dart';
import 'package:audiobook_app/services/download_service.dart';
import 'package:audiobook_app/services/storage.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Api extends ChapterApi {
  final Set<int> failing = {};
  Completer<void>? hold;

  @override
  Future<ChapterContent> getChapterContent({
    required int chapterNumber,
    required String novelSlug,
  }) async {
    await hold?.future;
    if (failing.contains(chapterNumber)) throw StateError('offline');
    return ChapterContent(
      content: ['text $chapterNumber'],
      chapterNumber: chapterNumber,
      chapterTitle: 'T$chapterNumber',
    );
  }
}

DownloadRequest _req(int n) => DownloadRequest(
    novelName: 'book', chapterNumber: n, narratorVoice: '', dialogueVoice: '');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  late _Api api;
  late DownloadService service;

  Map<int, DownloadStatusValue> statuses(DownloadsNotifier n) =>
      // ignore: invalid_use_of_protected_member
      {for (final d in n.state.items) d.chapterNumber: d.status};
  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 100));

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('downloads_test_');
    SharedPreferences.setMockInitialValues({});
    await Storage.remove(StorageKeys.downloadedChapters);
    api = _Api();
    service = DownloadService(api: api, docsDir: () async => tmp);
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  test('a tap shows at once, before the network answers', () async {
    final n = DownloadsNotifier(service: service);
    await settle();
    api.hold = Completer();
    final done = n.downloadAll([_req(1), _req(2)]);
    await settle();
    expect(statuses(n), {
      1: DownloadStatusValue.pending,
      2: DownloadStatusValue.pending,
    });
    api.hold!.complete();
    expect(await done, 0);
    expect(statuses(n).values.toSet(), {DownloadStatusValue.completed});
  });

  test('chapters cut off by closing the app are finished on next start',
      () async {
    await service.markQueued([_req(1), _req(2)]);
    final n = DownloadsNotifier(service: service);
    await settle();
    expect(statuses(n), {
      1: DownloadStatusValue.completed,
      2: DownloadStatusValue.completed,
    });
  });

  test('one failure does not stop the batch and can be retried', () async {
    final n = DownloadsNotifier(service: service);
    await settle();
    api.failing.add(2);
    expect(await n.downloadAll([_req(1), _req(2), _req(3)]), 1);
    expect(statuses(n)[2], DownloadStatusValue.error);
    expect(statuses(n)[3], DownloadStatusValue.completed);
    api.failing.clear();
    expect(await n.downloadAll([_req(2)]), 0);
    expect(statuses(n)[2], DownloadStatusValue.completed);
  });

  test('removing a chapter while it downloads leaves nothing behind',
      () async {
    final n = DownloadsNotifier(service: service);
    await settle();
    api.hold = Completer();
    final done = n.downloadAll([_req(1), _req(2)]);
    await settle();
    await n.deleteDownload('local_book_1');
    await n.deleteDownload('local_book_2');
    api.hold!.complete();
    await done;
    expect(statuses(n), isEmpty);
    expect(jsonDecode(await Storage.getString(StorageKeys.downloadedChapters) ??
        '[]'), isEmpty);
    expect(Directory('${tmp.path}/downloads').existsSync(), isFalse);
  });

  testWidgets('without the library (offline) the book keeps its real title',
      (t) async {
    await t.runAsync(() async {
      // The server's address for a Hindi book holds nothing of its title.
      await service.startChapterDownload(const DownloadRequest(
          novelName: 'book-3fa9c1',
          bookTitle: 'गोदान',
          chapterNumber: 1,
          narratorVoice: '',
          dialogueVoice: ''));
      // Fetched again (retry, resume): still known.
      final d = (await service.getDownloadedChapters()).single;
      await service.startChapterDownload(DownloadsNotifier.requestFor(d));
      // Saved before titles were stored.
      await service.startChapterDownload(_req(1));
    });
    await t.pumpWidget(ProviderScope(
      overrides: [
        downloadsProvider.overrideWith((_) => DownloadsNotifier(service: service)),
        libraryNovelsProvider.overrideWith((_) async => throw 'offline'),
        ttsModelPathsProvider.overrideWith((_) async => null),
      ],
      child: const MaterialApp(home: Scaffold(body: DownloadsScreen())),
    ));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await t.pump();
    expect(find.text('गोदान'), findsOneWidget);
    expect(find.text('Book'), findsOneWidget);
  });

  test('chapters that finish at the same moment are all kept', () async {
    await Future.wait([
      for (var i = 1; i <= 5; i++) service.startChapterDownload(_req(i)),
    ]);
    final done = await service.getDownloadedChapters();
    expect({for (final d in done) d.chapterNumber: d.status}, {
      for (var i = 1; i <= 5; i++) i: DownloadStatusValue.completed,
    });

    // Another part of the app may hold its own service.
    final other = DownloadService(api: api, docsDir: () async => tmp);
    await Future.wait([
      service.deleteDownload('local_book_1'),
      other.startChapterDownload(_req(6)),
      service.deleteDownload('local_book_2'),
    ]);
    expect([
      for (final d in await service.getDownloadedChapters()) d.chapterNumber
    ], unorderedEquals([3, 4, 5, 6]));
  });
}
