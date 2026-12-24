import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/downloaded_chapter.dart';
import 'chapter_api.dart';
import 'storage.dart';

/// Offline downloads store the chapter's **text only**. Audio is synthesized
/// on-device by the TTS engine at playback time (see [AudioCacheManager]), so a
/// "download" just persists the chapter's paragraphs to `content.json`. This
/// keeps downloads instant and fully offline — no server-side audio, no MP3s.
class DownloadService {
  /// [api] and [docsDir] are for tests; the app uses [instance].
  DownloadService({ChapterApi? api, Future<Directory> Function()? docsDir})
      : _api = api ?? chapterApi,
        _docsDir = docsDir ?? getApplicationDocumentsDirectory;
  static final DownloadService instance = DownloadService();

  final ChapterApi _api;
  final Future<Directory> Function() _docsDir;

  /// Record chapters as waiting before any of them is fetched, so the UI
  /// answers the tap at once and an interrupted batch can be resumed.
  Future<void> markQueued(List<DownloadRequest> reqs) async {
    for (final r in reqs) {
      await _saveRecord(_newRecord(r, DownloadStatusValue.pending));
    }
  }

  DownloadedChapter _newRecord(DownloadRequest req, DownloadStatusValue s) =>
      DownloadedChapter(
        downloadId: _localId(req.novelName, req.chapterNumber),
        novelName: req.novelName,
        bookTitle: req.bookTitle,
        chapterNumber: req.chapterNumber,
        status: s,
        progress: 0,
        downloadDate: DateTime.now(),
        totalFiles: 1,
        completedFiles: 0,
      );

  /// False once the user removed the chapter from Downloads.
  Future<bool> hasRecord(DownloadRequest req) async =>
      await _findRecord(_localId(req.novelName, req.chapterNumber)) != null;

  /// Fetch a chapter's text and store it for offline reading + on-device audio.
  /// Idempotent per (novel, chapter). The returned response is already
  /// completed — there is nothing further to poll.
  Future<DownloadResponse> startChapterDownload(DownloadRequest req) async {
    final downloadId = _localId(req.novelName, req.chapterNumber);

    await _saveRecord(_newRecord(req, DownloadStatusValue.processing));

    try {
      await _fetchAndStoreContent(downloadId, req.novelName, req.chapterNumber);
    } catch (e) {
      await _updateRecord(
        downloadId,
        (r) => r.copyWith(status: DownloadStatusValue.error),
      );
      rethrow;
    }

    return DownloadResponse(
      downloadId: downloadId,
      status: 'completed',
      message: 'Chapter text saved for offline playback',
    );
  }

  /// Re-fetch the chapter text if the local copy is missing or unreadable.
  /// Returns 0 on success, -1 if the record/content can't be recovered.
  Future<int> repairChapter(String downloadId) async {
    final record = await _findRecord(downloadId);
    if (record == null) return -1;
    try {
      await _fetchAndStoreContent(
        downloadId,
        record.novelName,
        record.chapterNumber,
      );
      return 0;
    } catch (_) {
      return -1;
    }
  }

  Future<List<DownloadedChapter>> getDownloadedChapters() async {
    final raw = await Storage.getString(StorageKeys.downloadedChapters);
    if (raw == null) return [];
    return (jsonDecode(raw) as List<dynamic>)
        .map((e) => DownloadedChapter.fromJson(e as Map<String, dynamic>))
        .toList(growable: false);
  }

  Future<bool> isChapterDownloaded(String novelName, int chapterNumber) async {
    final list = await getDownloadedChapters();
    return list.any((d) =>
        d.novelName == novelName &&
        d.chapterNumber == chapterNumber &&
        d.status == DownloadStatusValue.completed);
  }

  Future<void> deleteDownload(String downloadId) async {
    final dir = await _chapterDir(downloadId);
    final d = Directory(dir);
    if (d.existsSync()) {
      await d.delete(recursive: true);
    }
    await _editRecords(
        (list) => [...list.where((e) => e.downloadId != downloadId)]);
  }

  // ---- Internals ----

  /// Fetch chapter content over the network and write `content.json` in the
  /// shape [OfflineContentService] reads (`chapter_title` + `paragraphs`), then
  /// mark the record complete.
  Future<void> _fetchAndStoreContent(
    String downloadId,
    String novelName,
    int chapterNumber,
  ) async {
    final content = await _api.getChapterContent(
      chapterNumber: chapterNumber,
      novelSlug: novelName,
    );
    if (content.content.isEmpty) {
      throw StateError('Chapter has no content');
    }

    // Removed while it was being fetched: don't leave files behind.
    if (await _findRecord(downloadId) == null) return;

    final dir = await _chapterDir(downloadId);
    await Directory(dir).create(recursive: true);
    await File(p.join(dir, 'content.json')).writeAsString(
      jsonEncode({
        'chapter_title': content.chapterTitle ?? '',
        'paragraphs': content.content,
        'speakers': {
          for (final e in content.speakers.entries) '${e.key}': e.value,
        },
      }),
    );

    await _updateRecord(
      downloadId,
      (r) => r.copyWith(
        status: DownloadStatusValue.completed,
        chapterTitle: content.chapterTitle,
        progress: 100,
        totalFiles: 1,
        completedFiles: 1,
      ),
    );
  }

  /// Deterministic local id per (novel, chapter) so re-downloading is idempotent.
  String _localId(String novel, int chapter) =>
      'local_${novel}_$chapter'.replaceAll(RegExp(r'[^A-Za-z0-9_]'), '_');

  Future<String> _chapterDir(String downloadId) async {
    final docs = await _docsDir();
    return p.join(docs.path, 'downloads', downloadId);
  }

  Future<DownloadedChapter?> _findRecord(String downloadId) async {
    final list = await getDownloadedChapters();
    for (final r in list) {
      if (r.downloadId == downloadId) return r;
    }
    return null;
  }

  /// The last change to the stored list, for all instances.
  static Future<void> _lastEdit = Future.value();

  /// Changes the stored list, one change after the other: each reads the
  /// whole list and writes it back, so two at once would lose one of them.
  Future<void> _editRecords(
    List<DownloadedChapter> Function(List<DownloadedChapter> list) edit,
  ) {
    final done = _lastEdit.then((_) async {
      final updated = edit(await getDownloadedChapters());
      await Storage.setString(
        StorageKeys.downloadedChapters,
        jsonEncode(updated.map((e) => e.toJson()).toList()),
      );
    });
    _lastEdit = done.catchError((_) {}); // one failure must not block the rest
    return done;
  }

  Future<void> _saveRecord(DownloadedChapter record) => _editRecords((list) {
        final idx = list.indexWhere((e) => e.downloadId == record.downloadId);
        return idx < 0 ? [...list, record] : ([...list]..[idx] = record);
      });

  Future<void> _updateRecord(
    String downloadId,
    DownloadedChapter Function(DownloadedChapter rec) patch,
  ) =>
      _editRecords((list) => [
            for (final r in list) r.downloadId == downloadId ? patch(r) : r,
          ]);
}

final downloadService = DownloadService.instance;
