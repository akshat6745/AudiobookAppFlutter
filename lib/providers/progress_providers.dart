import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/user_progress.dart';
import '../services/storage.dart';
import '../services/user_api.dart';
import 'auth_providers.dart';

/// Where the user is in one novel, as the server knows it.
class ReadingPosition {
  final int chapter;

  /// App-side paragraph index: 0 is the chapter title line, k ≥ 1 is backend
  /// paragraph k-1 (same convention as `AudioState.content`). Null = start of
  /// chapter.
  final int? paragraph;

  /// Server timestamp of the last write; null for optimistic local entries
  /// the server hasn't acknowledged yet.
  final DateTime? updatedAt;

  const ReadingPosition({
    required this.chapter,
    this.paragraph,
    this.updatedAt,
  });

  bool samePlace(ReadingPosition? other) =>
      other != null && other.chapter == chapter && other.paragraph == paragraph;

  /// App index → backend index (title line maps to the first paragraph).
  static int? toBackend(int? appIndex) =>
      appIndex == null ? null : (appIndex <= 0 ? 0 : appIndex - 1);

  static int? fromBackend(int? backendIndex) =>
      backendIndex == null ? null : backendIndex + 1;

  factory ReadingPosition.fromServer(UserProgress p) => ReadingPosition(
        chapter: p.lastChapterRead,
        paragraph: fromBackend(p.lastParagraphIndex),
        updatedAt: p.lastReadDate,
      );
}

/// Map of novelSlug → [ReadingPosition].
///
/// **The server is the only store.** Nothing is persisted on the device, so
/// a position set on the website (or another phone) is what the app resumes
/// from. The local map is a cache of the server plus not-yet-sent writes.
///
/// Race rules:
///  * Writes are serialized per novel, so they reach the server in order.
///  * Paragraph changes are throttled to one write per [writeInterval] per
///    novel (trailing write guaranteed); a chapter change is sent at once.
///    [flush] sends anything pending immediately (pause, stop, app
///    backgrounded) so the server is current before the user switches device.
///  * A refresh never overwrites a novel whose local position was touched
///    after that refresh started, or that still has a write pending —
///    otherwise a slow GET could roll the user back. Everything else takes
///    the server's value as-is (an earlier chapter included: last write wins,
///    stamped by the server's clock).
class ProgressNotifier extends StateNotifier<Map<String, ReadingPosition>> {
  ProgressNotifier(
    this._username, {
    UserApi? api,
    this.writeInterval = const Duration(seconds: 10),
  })  : _api = api ?? userApi,
        super(const {}) {
    if (_username != null) {
      // Cold-start fetch — bypass throttle so the first paint after sign-in
      // shows authoritative progress without waiting for a screen event.
      refresh(force: true);
    }
  }

  final String? _username;
  final UserApi _api;
  final Duration writeInterval;

  DateTime? _lastFullRefreshAt;
  final Map<String, DateTime> _lastNovelRefreshAt = {};
  Future<void>? _inFlightFullRefresh;

  /// Bumped on every local position change; refreshes compare against it.
  int _localEpoch = 0;
  final Map<String, int> _touchedEpoch = {};

  /// Latest position waiting to be sent, per novel.
  final Map<String, ReadingPosition> _pending = {};
  final Map<String, Timer> _pendingTimers = {};
  final Map<String, DateTime> _lastSentAt = {};
  final Map<String, Future<void>> _writeChain = {};

  /// Last position the server acknowledged *from this device*. If the server
  /// later reports something else, another device moved the bookmark.
  final Map<String, ReadingPosition> _lastAcked = {};

  static const _fullRefreshThrottle = Duration(seconds: 10);
  static const _novelRefreshThrottle = Duration(seconds: 5);

  /// Older builds kept paragraph positions on the device. Drop that copy so
  /// nothing local can compete with the server.
  static Future<void> clearLegacyLocalPositions() =>
      Storage.remove('last_positions');

  ReadingPosition? lastAckedFromThisDevice(String slug) => _lastAcked[slug];

  /// Device time (UTC) each pending position was recorded.
  final Map<String, DateTime> _recordedAt = {};

  /// Consecutive failed writes per novel (drives retry backoff).
  final Map<String, int> _failures = {};

  /// Novels with a write on the wire right now.
  final Set<String> _inFlight = {};

  static bool isRetryable(Object error) {
    if (error is! DioException) return true;
    final code = error.response?.statusCode;
    if (code == null) return true; // no response: network / timeout
    return code >= 500 || code == 408 || code == 429 || code == 401;
  }

  static Duration retryDelay(int failures) {
    final secs = 15 * (1 << (failures - 1).clamp(0, 5));
    return Duration(seconds: secs.clamp(15, 300));
  }

  bool _protectedLocally(String slug, int refreshEpoch) =>
      _pending.containsKey(slug) ||
      _inFlight.contains(slug) ||
      (_touchedEpoch[slug] ?? -1) > refreshEpoch;

  /// Another device wrote after this one recorded its unsent position (e.g.
  /// the phone was offline while the user read on the website): the newer
  /// write wins and the stale one is dropped instead of retried over it.
  bool _supersededByServer(String slug, ReadingPosition server) {
    if (!_pending.containsKey(slug)) return false;
    final recorded = _recordedAt[slug];
    final serverAt = server.updatedAt;
    if (recorded == null || serverAt == null) return false;
    if (!serverAt.isAfter(recorded)) return false;
    _pendingTimers.remove(slug)?.cancel();
    _pending.remove(slug);
    _pendingSendsParagraph.remove(slug);
    _recordedAt.remove(slug);
    _failures.remove(slug);
    return true;
  }

  Future<void> refresh({bool force = false}) async {
    if (_username == null) return;

    if (!force) {
      final last = _lastFullRefreshAt;
      if (last != null &&
          DateTime.now().difference(last) < _fullRefreshThrottle) {
        return;
      }
    }

    // De-dupe concurrent refreshes.
    final inFlight = _inFlightFullRefresh;
    if (inFlight != null) return inFlight;

    final completer = Completer<void>();
    _inFlightFullRefresh = completer.future;
    final epoch = _localEpoch;
    try {
      final list = await _api.getUserProgress();
      if (!mounted) return;
      final next = <String, ReadingPosition>{
        for (final p in list) p.novelName: ReadingPosition.fromServer(p),
      };
      // Keep local entries the server can't know about yet, unless another
      // device has since written something newer.
      for (final e in state.entries) {
        final server = next[e.key];
        if (server != null && _supersededByServer(e.key, server)) continue;
        if (_protectedLocally(e.key, epoch)) next[e.key] = e.value;
      }
      state = next;
      _lastFullRefreshAt = DateTime.now();
    } catch (_) {
      // Best-effort: keep showing what we have.
    } finally {
      _inFlightFullRefresh = null;
      if (!completer.isCompleted) completer.complete();
    }
  }

  /// Refresh a single novel (cheaper than [refresh]).
  Future<void> refreshNovel(String novelSlug, {bool force = false}) async {
    if (_username == null) return;

    if (!force) {
      final last = _lastNovelRefreshAt[novelSlug];
      if (last != null &&
          DateTime.now().difference(last) < _novelRefreshThrottle) {
        return;
      }
    }

    final epoch = _localEpoch;
    final progress = await _api.getNovelProgress(novelSlug: novelSlug);
    _lastNovelRefreshAt[novelSlug] = DateTime.now();
    if (!mounted || progress == null) return;
    final server = ReadingPosition.fromServer(progress);
    if (!_supersededByServer(novelSlug, server) &&
        _protectedLocally(novelSlug, epoch)) {
      return;
    }
    state = {...state, novelSlug: server};
  }

  /// The user opened a chapter (no paragraph known). The server keeps its
  /// stored paragraph if the chapter is unchanged.
  Future<void> updateProgress(String novelSlug, int chapterNumber) {
    final current = state[novelSlug];
    final keepParagraph =
        current?.chapter == chapterNumber ? current?.paragraph : null;
    // A throttled paragraph write for this same chapter must still go out
    // with its paragraph, or the server would keep an older one.
    final pending = _pending[novelSlug];
    final carryPendingParagraph = pending != null &&
        pending.chapter == chapterNumber &&
        (_pendingSendsParagraph[novelSlug] ?? false);
    return _record(
      novelSlug,
      ReadingPosition(chapter: chapterNumber, paragraph: keepParagraph),
      sendParagraph: carryPendingParagraph,
    );
  }

  /// The user is at [paragraph] (app index) of [chapterNumber].
  Future<void> recordPosition(
    String novelSlug,
    int chapterNumber,
    int paragraph,
  ) {
    return _record(
      novelSlug,
      ReadingPosition(chapter: chapterNumber, paragraph: paragraph),
      sendParagraph: true,
    );
  }

  /// Send every pending write now.
  Future<void> flush() async {
    final slugs = _pending.keys.toList();
    await Future.wait(slugs.map(_sendPending));
  }

  /// Positions the user chose without a paragraph are sent without one, so
  /// the server can apply its "same chapter keeps paragraph" rule.
  final Map<String, bool> _pendingSendsParagraph = {};

  Future<void> _record(
    String slug,
    ReadingPosition pos, {
    required bool sendParagraph,
  }) async {
    if (_username == null) return;
    final previous = state[slug];
    _touchedEpoch[slug] = ++_localEpoch;
    state = {...state, slug: pos};

    _pending[slug] = pos;
    _pendingSendsParagraph[slug] = sendParagraph;
    _recordedAt[slug] = DateTime.now().toUtc();

    final chapterChanged = previous?.chapter != pos.chapter;
    final lastSent = _lastSentAt[slug];
    final due = lastSent == null ||
        DateTime.now().difference(lastSent) >= writeInterval;
    if (chapterChanged || due) {
      await _sendPending(slug);
      return;
    }
    // Throttled: make sure the latest position goes out at the interval.
    _pendingTimers[slug] ??= Timer(
      writeInterval - DateTime.now().difference(lastSent),
      () => _sendPending(slug),
    );
  }

  Future<void> _sendPending(String slug) {
    _pendingTimers.remove(slug)?.cancel();
    final pos = _pending.remove(slug);
    final withParagraph = _pendingSendsParagraph.remove(slug) ?? true;
    final recordedAt = _recordedAt.remove(slug);
    if (pos == null) return _writeChain[slug] ?? Future.value();
    _lastSentAt[slug] = DateTime.now();

    final previous = _writeChain[slug] ?? Future.value();
    final next = previous.then((_) async {
      _inFlight.add(slug);
      try {
        final echoed = await _api.saveProgress(
          novelSlug: slug,
          lastChapterRead: pos.chapter,
          paragraphIndex:
              withParagraph ? ReadingPosition.toBackend(pos.paragraph) : null,
        );
        final acked = echoed != null
            ? ReadingPosition.fromServer(echoed)
            : ReadingPosition(
                chapter: pos.chapter,
                paragraph: pos.paragraph,
              );
        _lastAcked[slug] = acked;
        _failures.remove(slug);
        // Adopt the server's timestamp unless the user has moved on since.
        if (mounted && !_pending.containsKey(slug) && pos.samePlace(state[slug])) {
          state = {...state, slug: acked};
        }
      } catch (e) {
        // Offline / timeout / 5xx: keep the position queued and retry with
        // backoff (and on the next flush). A newer local position replaces
        // it; a newer write from another device drops it (see refresh).
        // A 4xx (book removed, rejected payload) won't succeed on retry.
        if (!mounted || _username == null || !isRetryable(e)) return;
        if (!_pending.containsKey(slug)) {
          _pending[slug] = pos;
          _pendingSendsParagraph[slug] = withParagraph;
          if (recordedAt != null) _recordedAt[slug] = recordedAt;
        }
        final n = (_failures[slug] ?? 0) + 1;
        _failures[slug] = n;
        _pendingTimers[slug]?.cancel();
        _pendingTimers[slug] = Timer(retryDelay(n), () => _sendPending(slug));
      } finally {
        _inFlight.remove(slug);
      }
    });
    _writeChain[slug] = next;
    return next;
  }

  @override
  void dispose() {
    for (final t in _pendingTimers.values) {
      t.cancel();
    }
    // Last-chance send so a sign-out / account switch doesn't drop the
    // final position. Fire-and-forget: the notifier is going away.
    for (final slug in _pending.keys.toList()) {
      final pos = _pending[slug]!;
      unawaited(_api
          .saveProgress(
            novelSlug: slug,
            lastChapterRead: pos.chapter,
            paragraphIndex: (_pendingSendsParagraph[slug] ?? true)
                ? ReadingPosition.toBackend(pos.paragraph)
                : null,
          )
          .then((_) {}, onError: (Object _) {}));
    }
    super.dispose();
  }
}

final progressProvider =
    StateNotifierProvider<ProgressNotifier, Map<String, ReadingPosition>>(
        (ref) {
  final user = ref.watch(authProvider).user;
  return ProgressNotifier(user);
});
