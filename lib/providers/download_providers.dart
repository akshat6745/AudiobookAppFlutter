import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/downloaded_chapter.dart';
import '../services/download_service.dart';

class DownloadsState {
  final List<DownloadedChapter> items;
  final Map<String, DownloadStatus> active;
  final bool isLoading;

  const DownloadsState({
    this.items = const [],
    this.active = const {},
    this.isLoading = false,
  });

  DownloadsState copyWith({
    List<DownloadedChapter>? items,
    Map<String, DownloadStatus>? active,
    bool? isLoading,
  }) =>
      DownloadsState(
        items: items ?? this.items,
        active: active ?? this.active,
        isLoading: isLoading ?? this.isLoading,
      );
}

class DownloadsNotifier extends StateNotifier<DownloadsState> {
  DownloadsNotifier({DownloadService? service})
      : _service = service ?? downloadService,
        super(const DownloadsState(isLoading: true)) {
    _resumeInterrupted();
  }

  final DownloadService _service;

  /// Chapters still marked as downloading when the app starts were cut off
  /// (app closed or killed mid-download). Nothing else would ever finish
  /// them, and their buttons are disabled, so pick them up again.
  Future<void> _resumeInterrupted() async {
    await refresh();
    final cutOff = [
      for (final d in state.items)
        if (d.status == DownloadStatusValue.pending ||
            d.status == DownloadStatusValue.processing)
          requestFor(d),
    ];
    if (cutOff.isNotEmpty) await downloadAll(cutOff);
  }

  /// The request that fetches [d] again (retry, resume).
  static DownloadRequest requestFor(DownloadedChapter d) => DownloadRequest(
        novelName: d.novelName,
        bookTitle: d.bookTitle,
        chapterNumber: d.chapterNumber,
        narratorVoice: '',
        dialogueVoice: '',
      );

  /// Downloads [reqs] one after another and returns how many failed. Runs
  /// here, not in a screen, so leaving the page doesn't stop the batch.
  Future<int> downloadAll(List<DownloadRequest> reqs) async {
    await _service.markQueued(reqs);
    await refresh();
    var failed = 0;
    for (final r in reqs) {
      if (!await _service.hasRecord(r)) continue; // removed meanwhile
      try {
        await _service.startChapterDownload(r);
      } catch (_) {
        failed++; // the record says "failed" and offers a retry
      }
      await refresh();
    }
    return failed;
  }

  Future<void> refresh() async {
    final list = await _service.getDownloadedChapters();
    if (!mounted) return;
    state = state.copyWith(items: list, isLoading: false);
  }

  bool isDownloaded(String novelName, int chapterNumber) {
    return state.items.any((d) =>
        d.novelName == novelName &&
        d.chapterNumber == chapterNumber &&
        d.status == DownloadStatusValue.completed);
  }

  Future<String> startDownload(DownloadRequest req) async {
    // Text-only download completes synchronously (no server audio pipeline);
    // audio is generated on-device at playback time. Errors surface via the
    // record's `error` status, so refresh either way.
    String downloadId = '';
    await _service.markQueued([req]);
    await refresh(); // the button changes now, not when the network is done
    try {
      final resp = await _service.startChapterDownload(req);
      downloadId = resp.downloadId;
    } finally {
      await refresh();
    }
    return downloadId;
  }

  Future<void> deleteDownload(String downloadId) async {
    await _service.deleteDownload(downloadId);
    await refresh();
  }

  /// Re-fetch any missing or corrupt paragraph files for a chapter that's
  /// already marked complete. Returns the count still missing.
  Future<int> repairChapter(String downloadId) async {
    final missing = await _service.repairChapter(downloadId);
    await refresh();
    return missing;
  }
}

final downloadsProvider =
    StateNotifierProvider<DownloadsNotifier, DownloadsState>(
  (_) => DownloadsNotifier(),
);
