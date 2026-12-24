import 'package:audio_service/audio_service.dart';
import 'package:audiobook_app/models/chapter.dart';
import 'package:audiobook_app/models/novel.dart';
import 'package:audiobook_app/models/user_progress.dart';
import 'package:audiobook_app/providers/audio_providers.dart';
import 'package:audiobook_app/providers/playback_coordinator.dart';
import 'package:audiobook_app/providers/progress_providers.dart';
import 'package:audiobook_app/services/audio_handler.dart';
import 'package:audiobook_app/services/user_api.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxdart/rxdart.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Handler extends Fake implements AudiobookHandler {
  @override
  final playbackState = BehaviorSubject.seeded(PlaybackState());
  @override
  void setCallbacks(AudiobookCallbacks c) {}
  @override
  bool get wantsPlayback => false; // paused
  @override
  Future<void> stopFromCoordinator() async {}
}

class _Api extends UserApi {
  bool offline = false;
  UserProgress? row;

  @override
  Future<UserProgress?> saveProgress(
      {required String novelSlug,
      required int lastChapterRead,
      int? paragraphIndex}) async {
    if (offline) throw DioException(requestOptions: RequestOptions());
    return row = UserProgress(
        novelName: novelSlug,
        lastChapterRead: lastChapterRead,
        lastParagraphIndex: paragraphIndex,
        lastReadDate: DateTime.now().toUtc());
  }

  @override
  Future<List<UserProgress>> getUserProgress() async {
    if (offline) throw DioException(requestOptions: RequestOptions());
    return [?row];
  }
}

const _novel = Novel(
  id: 'b',
  title: 'Book',
  author: 'A',
  chapterCount: 20,
  source: NovelSource.cloudflareD1,
  slug: 'b',
  description: null,
  isPublic: true,
);

/// A paused book when the app comes back to the foreground.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Api api;
  late ProviderContainer c;
  late ProgressNotifier progress;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    api = _Api();
    c = ProviderContainer(overrides: [
      audioHandlerProvider.overrideWithValue(_Handler()),
      progressProvider.overrideWith((_) => ProgressNotifier('ann', api: api)),
    ]);
    addTearDown(c.dispose);
    progress = c.read(progressProvider.notifier);
    await progress.ready;
    c.read(audioStateProvider.notifier).loadChapter(
        novel: _novel,
        chapter: const Chapter(chapterNumber: 3, chapterTitle: 'Three'),
        content: List.filled(60, 'x'),
        startIndex: 10);
    await progress.recordPosition('b', 3, 10); // the server has this one
  });

  Future<bool> stillLoadedAfterReturning() async {
    await progress.refresh(force: true);
    await c.read(playbackCoordinatorProvider).dropSessionIfMovedElsewhere();
    return c.read(audioStateProvider).novel != null;
  }

  Future<void> listenOffline() async {
    api.offline = true;
    c.read(audioStateProvider.notifier).setCurrentIndex(14);
    await progress.recordPosition('b', 3, 14);
    await progress.flush();
  }

  test('listened on without a connection: the player stays', () async {
    await listenOffline();
    expect(await stillLoadedAfterReturning(), isTrue);
    api.offline = false; // the server still has the older place
    expect(await stillLoadedAfterReturning(), isTrue);
  });

  test('moved on another device: the player goes', () async {
    await listenOffline();
    api
      ..offline = false
      ..row = UserProgress(
          novelName: 'b',
          lastChapterRead: 7,
          lastParagraphIndex: 2,
          lastReadDate: DateTime.now().toUtc().add(const Duration(minutes: 5)));
    expect(await stillLoadedAfterReturning(), isFalse);
  });
}
