import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, visibleForTesting;
import 'package:just_audio/just_audio.dart';

import '../models/paragraph_audio.dart';
import 'audio_cache_manager.dart';

/// What to do when a transient ([AudioInterruptionType.pause]) interruption
/// ends.
enum InterruptionResumeDecision { resume, advance, ignore }

/// Threshold under which a paused paragraph is considered effectively finished
/// (since paragraphs include 250–550ms of trailing silence and hardware/A2DP
/// buffers look ahead by ~300–500ms).
const Duration kNearParagraphEndThreshold = Duration(seconds: 1);

/// True when playback has progressed past the midpoint of the clip and has at
/// most [kNearParagraphEndThreshold] remaining. A clip sitting at
/// [Duration.zero] (e.g. newly loaded during an interruption) is never near
/// its end, even if the clip itself is under 1 second long.
@visibleForTesting
bool isNearParagraphEnd({
  required Duration position,
  required Duration? duration,
}) {
  if (duration == null || duration <= Duration.zero) return false;
  if (position <= Duration.zero) return false;
  if (position * 2 < duration) return false;
  return (duration - position) <= kNearParagraphEndThreshold;
}

/// Whether a completion signal may advance past [currentIndex].
///
/// The player still holds the *previous* paragraph's (completed) source until
/// [AudiobookHandler.playParagraph] swaps it, and any state event in that
/// window (e.g. the pause that silences it) re-reports `completed`. Only a
/// source that belongs to [currentIndex] ([loadedIndex]) may advance, and
/// only once per paragraph ([lastCompletedIndex]) — otherwise one finished
/// paragraph skips two ahead.
@visibleForTesting
bool shouldAutoAdvance({
  required int? currentIndex,
  required int? loadedIndex,
  required int? lastCompletedIndex,
}) =>
    currentIndex != null &&
    loadedIndex == currentIndex &&
    lastCompletedIndex != currentIndex;

/// Decides how to resume when a transient interruption ends.
///
/// Keyed on *intent* ([wantsPlayback]) rather than the player's momentary
/// `playing` flag, because an interruption often lands between paragraphs —
/// while the next one is being synthesized the player is deliberately paused,
/// yet the user still expects narration to continue afterwards.
///
/// - Not wanting playback (user paused, before or during the interruption)
///   → stay paused.
/// - A paragraph load is still in flight → do nothing here; that load starts
///   playback itself once it completes, now that the interruption is over.
///   (Advancing here would skip the paragraph being loaded.)
/// - The source already finished or is within [kNearParagraphEndThreshold] of
///   the end → take the normal auto-advance path so playback does not get
///   stuck on a completed/silent tail.
/// - Otherwise → resume the loaded source.
@visibleForTesting
InterruptionResumeDecision decideInterruptionResume({
  required bool wantsPlayback,
  required bool loadInFlight,
  required ProcessingState processingState,
  Duration position = Duration.zero,
  Duration? duration,
}) {
  if (!wantsPlayback || loadInFlight) return InterruptionResumeDecision.ignore;
  if (processingState == ProcessingState.completed ||
      isNearParagraphEnd(position: position, duration: duration)) {
    return InterruptionResumeDecision.advance;
  }
  return InterruptionResumeDecision.resume;
}

/// Callback contract used by the UI / providers layer.
/// These are fired by the handler at key state transitions.
class AudiobookCallbacks {
  /// Called when a paragraph finishes and we should load the next one.
  /// If the returned bool is false, playback stops (end of chapter etc.).
  final Future<bool> Function(int fromIndex, int toIndex)? onAutoAdvance;

  /// Called when the "next" media action is triggered (from notification, etc.)
  final Future<void> Function()? onRemoteNext;

  /// Called when the "previous" media action is triggered.
  final Future<void> Function()? onRemotePrevious;

  /// Called when the OS stop control (notification swipe / remote stop)
  /// is invoked. Coordinator should reset UI state to match.
  final Future<void> Function()? onRemoteStop;

  /// Whether the next chapter is being fetched. It starts by itself when it
  /// arrives, unless the listener paused meanwhile.
  final bool Function()? isFetchingChapter;

  const AudiobookCallbacks({
    this.isFetchingChapter,
    this.onAutoAdvance,
    this.onRemoteNext,
    this.onRemotePrevious,
    this.onRemoteStop,
  });
}

/// Single source of truth for playback. Drives just_audio and publishes
/// MediaSession state via audio_service.
class AudiobookHandler extends BaseAudioHandler with SeekHandler {
  /// just_audio's built-in interruption handling is disabled: it keeps its
  /// own "was playing" flag that knows nothing about paragraph transitions,
  /// and running it alongside [onInterruption] made the two fight (each
  /// pausing/resuming on different state). This handler is the sole owner.
  final AudioPlayer _player = AudioPlayer(handleInterruptions: false);
  final AudioCacheManager cache;

  List<String> _paragraphs = const [];
  int? _currentIndex;
  int? _loadedIndex;

  String _novelName = '';
  String _chapterTitle = '';
  String? _artworkUri;

  double _playbackSpeed = 1.0;
  bool _rateApplied = false;

  AudiobookCallbacks _callbacks = const AudiobookCallbacks();

  /// Guards against multiple completion triggers for the same paragraph.
  int? _lastCompletedIndex;

  /// Bumped by [setParagraphs] (new chapter loaded) and [stop]. [playParagraph]
  /// captures this on entry and re-checks it after every `await` — a mismatch
  /// means a chapter switch (or stop) happened while this call was in flight,
  /// so its result is discarded instead of being played. This is what stops
  /// audio from a stale request ever reaching the player.
  int _generation = 0;

  /// Re-entrancy guard for [stop] — when the coordinator initiates a stop
  /// it sets this so the handler doesn't fire `onRemoteStop` back into the
  /// coordinator (which would loop).
  bool _suppressRemoteStop = false;

  StreamSubscription<AudioInterruptionEvent>? _interruptionSub;
  StreamSubscription<void>? _becomingNoisySub;

  /// Set while we've ducked the volume for an [AudioInterruptionType.duck]
  /// interruption (e.g. a notification chime), so we know to restore it —
  /// and only it, not a user-chosen volume — when the interruption ends.
  bool _duckedByInterruption = false;

  /// Whether narration *should* be playing — true from a play request
  /// ([playParagraph], [play]) until the user pauses/stops or a load fails.
  /// Unlike `_player.playing`, this stays true across the deliberate pause
  /// between paragraphs, so an interruption that lands during a paragraph
  /// transition still resumes afterwards; a manual pause clears it so the
  /// interruption ending never overrides the user.
  bool _wantsPlayback = false;

  /// Set while a transient interruption ([AudioInterruptionType.pause], e.g.
  /// a phone call or notification sound) is in progress. Blocks
  /// [playParagraph] from starting playback mid-interruption — the loaded
  /// paragraph waits and plays when the interruption ends.
  bool _transientInterruption = false;

  /// Id of the newest [playParagraph] call; older calls still awaiting bail
  /// out when they see a newer id (same rule as [_generation], per request).
  int _request = 0;

  /// The request currently resolving audio / loading the source. Only the
  /// newest request counts: a stalled, superseded one must never make [play]
  /// think "already loading, just wait".
  int? _loadingRequest;
  bool get _loadInFlight => _loadingRequest != null;

  /// The chapter in the player is being replaced: what is loaded now must not
  /// play on, nor ask for the next chapter once more.
  bool get _fetchingChapter => _callbacks.isFetchingChapter?.call() ?? false;

  /// Loading an already-generated local file into the player. Unrelated to
  /// paragraph length; guards against the player itself hanging.
  static const _sourceTimeout = Duration(seconds: 15);

  // ---- A paragraph that arrives in parts (on-device voice) ----

  /// The paragraph in the player while it plays part by part; null when it
  /// is a single file.
  ParagraphAudioData? _entry;
  ConcatenatingAudioSource? _playlist;

  /// How many of [_entry]'s parts the player has.
  int _queued = 0;
  bool _queueing = false;

  /// More of this paragraph is still to come, so reaching the end of what
  /// the player has is not the end of the paragraph.
  bool get _moreParts {
    final e = _entry;
    return e != null && (!e.isValid || _queued < e.parts.length);
  }

  /// The player ran out of parts and waits for the voice.
  bool get _starved =>
      _moreParts && _player.processingState == ProcessingState.completed;

  void _dropParts() {
    _entry?.removeListener(_onParts);
    cache.setPlaying(null);
    _entry = null;
    _playlist = null;
    _queued = 0;
  }

  Duration get _partOffset {
    final e = _entry;
    if (e == null) return Duration.zero;
    final n = (_player.currentIndex ?? 0).clamp(0, e.parts.length);
    return Duration(
        milliseconds: e.parts.take(n).fold(0, (sum, p) => sum + p.ms));
  }

  /// Length of the paragraph, only when known exactly.
  Duration? get _exactDuration =>
      _entry == null ? _player.duration : (_moreParts ? null : duration);

  void _onParts() {
    final e = _entry;
    if (e == null) return;
    if (!e.isLoading && !e.isValid && _wantsPlayback) {
      if (e.interrupted) {
        // A new voice was chosen: carry on with it.
        scheduleMicrotask(_continueParts);
      } else if (_starved) {
        // The voice failed and there is nothing left to play.
        _onLoadFailed();
        cache.setPlaybackActive(_wantsPlayback);
        _emitPlaybackState(isLoading: false);
        return;
      }
    }
    unawaited(_queueParts());
  }

  /// Hands newly spoken parts to the player, one at a time, and restarts it
  /// if it had run dry.
  Future<void> _queueParts() async {
    if (_queueing) return;
    _queueing = true;
    try {
      while (true) {
        final e = _entry;
        final list = _playlist;
        if (e == null || list == null || _queued >= e.parts.length) break;
        final i = _queued++;
        await list.add(AudioSource.uri(Uri.file(e.parts[i].uri)));
        if (!identical(list, _playlist)) continue;
        if (_player.processingState == ProcessingState.completed) {
          await _player.seek(Duration.zero, index: i);
          if (_wantsPlayback && !_transientInterruption) {
            unawaited(_player.play().catchError((Object _) {}));
          }
          // Until the player reports it left the end, the next part would
          // look like another dry spell and skip this one.
          await _player.processingStateStream
              .firstWhere((s) => s != ProcessingState.completed)
              .timeout(const Duration(seconds: 2),
                  onTimeout: () => ProcessingState.ready);
        }
      }
    } catch (_) {
      // The source was replaced while a part was being added.
    } finally {
      _queueing = false;
    }
    // The voice finished with nothing more to add after the player ran out.
    if (_entry != null &&
        !_moreParts &&
        _player.processingState == ProcessingState.completed &&
        _wantsPlayback &&
        !_transientInterruption) {
      await _triggerAutoAdvance();
    }
  }

  /// Makes sure the rest of the playing paragraph is being generated.
  void _continueParts() {
    final e = _entry;
    if (e == null || e.isValid || e.isLoading) return;
    if (!cache.continueParagraph(e)) {
      // Its session is gone (another voice was chosen): speak it again.
      final i = _currentIndex;
      if (i != null && i < _paragraphs.length) {
        unawaited(
            playParagraph(paragraphIndex: i, paragraphText: _paragraphs[i]));
      }
    }
  }

  AudiobookHandler({required this.cache}) {
    _wireStreams();
    _wireAudioSessionEvents();
  }

  // ---- Public API ----

  Future<void> setMetadata({
    required String novelName,
    required String chapterTitle,
    String? artworkUri,
  }) async {
    _novelName = novelName;
    _chapterTitle = chapterTitle;
    _artworkUri = artworkUri;
  }

  void setCallbacks(AudiobookCallbacks callbacks) {
    _callbacks = callbacks;
  }

  /// Called whenever the coordinator loads a (new) chapter's paragraphs.
  /// Starts a new playback session: bumps the generation and atomically
  /// resets the index/completion state so a stale auto-advance or in-flight
  /// [playParagraph] call from the previous chapter can never act on the new
  /// one.
  void setParagraphs(List<String> paragraphs) {
    _generation++;
    _dropParts();
    _paragraphs = paragraphs;
    _currentIndex = null;
    _loadedIndex = null;
    _lastCompletedIndex = null;
  }

  int? get currentIndex => _currentIndex;

  /// The newest [playParagraph] ended without audio (network or voice
  /// error), as opposed to being paused or replaced by a newer one.
  bool get lastLoadFailed => _lastLoadFailed;
  bool _lastLoadFailed = false;

  /// No audio for the current paragraph, so playback stops. Not while its
  /// chapter is being replaced: that would look like the listener's pause,
  /// and the new chapter would not start.
  void _onLoadFailed() {
    if (_fetchingChapter) return;
    _lastLoadFailed = _wantsPlayback;
    _wantsPlayback = false;
  }

  /// Read-only playback facts for visuals (Lumen orb / word light). They
  /// never drive playback decisions.
  Duration get position => _partOffset + _player.position;
  Duration? get duration =>
      _entry == null ? _player.duration : _entry!.partsDuration;

  /// The file being played, and the position within it.
  String? get currentAudioUri {
    final e = _entry;
    final i = _player.currentIndex ?? 0;
    return e != null && i < e.parts.length ? e.parts[i].uri : _currentAudioUri;
  }

  Duration get filePosition => _player.position;

  /// Paragraph whose audio is loaded in the player (null while switching).
  int? get loadedIndex => _loadedIndex;
  String? _currentAudioUri;
  double get playbackSpeed => _playbackSpeed;
  bool get wantsPlayback => _wantsPlayback;

  /// Whether the player is actively producing sound (excludes the post-EOF
  /// state where just_audio keeps `playing == true` at `completed`).
  bool get _isEffectivelyPlaying =>
      _player.playing && _player.processingState != ProcessingState.completed;

  /// True when audio is actively playing or a paragraph load is in flight
  /// that intends to play as soon as it finishes.
  bool get _shouldPauseOnToggle =>
      _isEffectivelyPlaying ||
      ((_loadInFlight || _starved || _fetchingChapter) &&
          _wantsPlayback &&
          !_transientInterruption);

  /// Silences the player before loading a new chapter/paragraph without
  /// clearing [_wantsPlayback], so auto-advance and in-flight interruptions
  /// never mistake an internal transition for a manual user pause.
  Future<void> pauseForTransition() => _player.pause();

  /// Play a specific paragraph. Resolves audio via the cache manager then
  /// swaps the just_audio source.
  ///
  /// Session-safe: captures the current generation and the requested index
  /// up front, then re-validates both after every `await`. If a chapter
  /// switch happened ([setParagraphs]/[stop] bumped the generation) or a
  /// newer `playParagraph` call has since taken over `_currentIndex` while
  /// this call was awaiting, it bails out without touching the player —
  /// the most recent request always wins, and a late-resolving stale one
  /// can never play its audio over the current session.
  Future<bool> playParagraph({
    required int paragraphIndex,
    required String paragraphText,
    bool fresh = false,
  }) async {
    final gen = _generation;
    final req = ++_request;
    _loadingRequest = req;
    bool current() => _isCurrent(gen, paragraphIndex) && req == _request;
    try {
      _currentIndex = paragraphIndex;
      _dropParts();
      // The player's source no longer matches _currentIndex until
      // setAudioSource below succeeds; this blocks its stale `completed`.
      _loadedIndex = null;
      _lastCompletedIndex = null;
      _wantsPlayback = true;
      _lastLoadFailed = false;
      cache.setPlaybackActive(true);
      _emitPlaybackState(isLoading: true);

      // Silence whatever is currently playing without clearing _wantsPlayback.
      await _player.pause();
      if (!current()) return false;

      final audio = await cache
          .getAudio(
            paragraphIndex: paragraphIndex,
            paragraphText: paragraphText,
            allParagraphs: _paragraphs,
            fresh: fresh,
          );

      if (!current()) return false;

      if (audio == null || (!audio.isValid && audio.parts.isEmpty)) {
        _onLoadFailed();
        _emitPlaybackState(isLoading: false);
        return false;
      }

      final preview = paragraphText.length > 120
          ? '${paragraphText.substring(0, 120)}...'
          : paragraphText;

      final audioUri = audio.audioUri!;
      final mediaItem = MediaItem(
        id: 'paragraph_${audio.paragraphIndex}',
        title: _chapterTitle.isNotEmpty
            ? _chapterTitle
            : 'Paragraph ${audio.paragraphIndex + 1}',
        artist: preview,
        album: _novelName.isNotEmpty ? _novelName : 'Audiobook Reader',
        artUri: _artworkUri != null ? Uri.parse(_artworkUri!) : null,
        duration: audio.duration,
      );

      // Use AudioSource.uri so the same code path handles local file paths
      // (mobile/desktop) and data:/http: URIs (web).
      final uri = (audioUri.startsWith('data:') || audioUri.startsWith('http'))
          ? Uri.parse(audioUri)
          : Uri.file(audioUri);
      final inParts = !audio.isValid || audio.parts.length > 1;
      final AudioSource source;
      if (inParts) {
        _entry = audio;
        cache.setPlaying(audio);
        _queued = audio.parts.length;
        source = _playlist = ConcatenatingAudioSource(
          useLazyPreparation: false,
          children: [
            for (final p in audio.parts) AudioSource.uri(Uri.file(p.uri)),
          ],
        );
      } else {
        source = AudioSource.uri(uri);
      }
      await _player.setAudioSource(source).timeout(_sourceTimeout);

      if (!current()) return false;
      if (inParts) {
        audio.addListener(_onParts);
        unawaited(_queueParts()); // whatever arrived while loading
      }
      _loadedIndex = paragraphIndex;
      _currentAudioUri = audioUri;

      this.mediaItem.add(mediaItem);

      if (!_rateApplied) {
        await _player.setSpeed(_playbackSpeed);
        _rateApplied = true;
      }

      if (!current()) return false;

      // Mid-interruption (e.g. on a call): keep the paragraph loaded but
      // silent; [onInterruption] resumes it when the interruption ends.
      // Likewise if the user paused (or headphones were unplugged) while
      // this paragraph was loading.
      if (_transientInterruption || !_wantsPlayback) {
        _emitPlaybackState();
        return _wantsPlayback;
      }

      // Not awaited: just_audio's play() only completes once playback
      // pauses or stops, which would keep this load counted as in flight.
      unawaited(_player.play().catchError((Object _) {}));
      return true;
    } catch (_) {
      // A superseded request failing (e.g. the stuck one that was just
      // restarted) must not touch the newer request's state.
      if (!current()) return false;
      _onLoadFailed();
      _emitPlaybackState(isLoading: false);
      return false;
    } finally {
      if (_loadingRequest == req) _loadingRequest = null;
    }
  }

  /// Whether [gen]/[paragraphIndex] still describe the session and request
  /// this call was made for — false means a newer chapter or a newer
  /// `playParagraph` call has since taken over.
  bool _isCurrent(int gen, int paragraphIndex) =>
      gen == _generation && _currentIndex == paragraphIndex;

  /// An explicit play request (UI, notification, headset) — the user's
  /// choice overrides any interruption in progress.
  @override
  Future<void> play() async {
    _wantsPlayback = true;
    _transientInterruption = false;
    // Before the cache wakes up, so this paragraph is generated first.
    _continueParts();
    cache.setPlaybackActive(true);

    if (_fetchingChapter) {
      _emitPlaybackState(isLoading: true);
      return;
    }

    // 1. If a paragraph load is already in flight (e.g. paused while the next
    //    paragraph was being fetched/synthesized), flipping _wantsPlayback
    //    back to true lets playParagraph() start playback once it finishes.
    //    Long paragraphs may take minutes and that's fine; only a load that
    //    has stopped receiving audio is stuck — restart that one fresh.
    if (_loadInFlight) {
      final idx = _currentIndex;
      final stuck = idx != null && cache.isStalled(idx);
      if (!stuck || idx >= _paragraphs.length) {
        _emitPlaybackState(isLoading: true);
        return;
      }
      await playParagraph(
        paragraphIndex: idx,
        paragraphText: _paragraphs[idx],
        fresh: true,
      );
      return;
    }

    // 2. If _currentIndex was set but its audio hasn't been loaded into
    //    _player yet (e.g. a load failed or was interrupted before
    //    setAudioSource), load and play _currentIndex now.
    if (_currentIndex != null &&
        _currentIndex! < _paragraphs.length &&
        (_loadedIndex != _currentIndex ||
            _player.processingState == ProcessingState.idle)) {
      await playParagraph(
        paragraphIndex: _currentIndex!,
        paragraphText: _paragraphs[_currentIndex!],
      );
      return;
    }

    // Waiting for the voice mid-paragraph: it plays on when a part arrives.
    if (_starved) {
      _emitPlaybackState();
      unawaited(_queueParts());
      return;
    }

    // 3. If the loaded paragraph already reached completed, or was paused in
    //    its final <=1s (which is mostly trailing silence / A2DP buffer tail),
    //    calling _player.play() would either no-op at STATE_ENDED or play a
    //    brief blip of silence. Advance directly to the next paragraph.
    if (_player.processingState == ProcessingState.completed ||
        isNearParagraphEnd(
          position: position,
          duration: _exactDuration,
        )) {
      _lastCompletedIndex = null;
      await _triggerAutoAdvance();
      return;
    }

    _lastCompletedIndex = null;
    // Not awaited: just_audio's play() only completes once playback pauses
    // or stops.
    unawaited(_player.play().catchError((Object _) {}));
  }

  @override
  Future<void> pause() async {
    _wantsPlayback = false;
    cache.setPlaybackActive(false);
    await _player.pause();
    _emitPlaybackState();
  }

  @override
  Future<void> click([MediaButton button = MediaButton.media]) async {
    switch (button) {
      case MediaButton.media:
        await toggle();
        break;
      case MediaButton.next:
        await skipToNext();
        break;
      case MediaButton.previous:
        await skipToPrevious();
        break;
    }
  }

  @override
  Future<void> stop() async {
    // Track whether this stop originated from a remote/notification action
    // so we can fire the coordinator callback exactly once.
    final wasActive = _currentIndex != null;
    _wantsPlayback = false;
    _transientInterruption = false;
    // Reset state up-front so any in-flight stream events — or a
    // `playParagraph` call already in flight — don't re-trigger auto-advance
    // or a stale play against an index/session that no longer exists.
    _generation++;
    _dropParts();
    _currentIndex = null;
    _loadedIndex = null;
    _lastCompletedIndex = null;
    _paragraphs = const [];
    cache.cancelPendingWork();
    await _player.stop();
    // Drop the current MediaItem so the OS notification / lock-screen
    // controls can be dismissed cleanly.
    mediaItem.add(null);
    // Push an explicit idle state so platform UI (notification, widget,
    // mini-player StreamBuilders) all flip to "not playing" immediately.
    playbackState.add(
      PlaybackState(
        controls: const [],
        systemActions: const {},
        processingState: AudioProcessingState.idle,
        playing: false,
        updatePosition: Duration.zero,
        speed: _playbackSpeed,
      ),
    );
    await super.stop();

    // Notify the coordinator if this came from outside (notification stop,
    // remote command). The coordinator uses this to reset the UI-facing
    // audio state. Guarded by `wasActive` and `_suppressRemoteStop` so
    // coordinator-initiated stops don't loop back into themselves.
    if (wasActive && !_suppressRemoteStop && _callbacks.onRemoteStop != null) {
      await _callbacks.onRemoteStop!();
    }
  }

  /// Coordinator-driven stop. Skips the `onRemoteStop` callback (the
  /// coordinator already knows it initiated the stop). Use this from the
  /// app's UI/coordinator path; reserve [stop] for OS / notification
  /// triggers where we need to bubble the event back up.
  Future<void> stopFromCoordinator() async {
    _suppressRemoteStop = true;
    try {
      await stop();
    } finally {
      _suppressRemoteStop = false;
    }
  }

  @override
  Future<void> seek(Duration position) async {
    final e = _entry;
    if (e == null) return _player.seek(position);
    var ms = position.inMilliseconds;
    var i = 0;
    while (i < _queued - 1 && ms >= e.parts[i].ms) {
      ms -= e.parts[i++].ms;
    }
    await _player.seek(Duration(milliseconds: ms), index: i);
  }

  @override
  Future<void> skipToNext() async {
    if (_callbacks.onRemoteNext != null) {
      await _callbacks.onRemoteNext!();
    }
  }

  @override
  Future<void> skipToPrevious() async {
    if (_callbacks.onRemotePrevious != null) {
      await _callbacks.onRemotePrevious!();
    }
  }

  @override
  Future<void> setSpeed(double speed) async {
    final clamped = speed.clamp(0.25, 4.0);
    _playbackSpeed = clamped;
    cache.playbackSpeed = clamped;
    await _player.setSpeed(clamped);
    _rateApplied = true;
    _emitPlaybackState();
  }

  Future<void> toggle() async {
    if (_shouldPauseOnToggle) {
      await pause();
    } else {
      await play();
    }
  }

  Future<void> disposeHandler() async {
    await _interruptionSub?.cancel();
    await _becomingNoisySub?.cancel();
    await _player.dispose();
  }

  // ---- Internals ----

  void _wireStreams() {
    // Playback state feedback to audio_service.
    _player.playerStateStream.listen(_onPlayerStateChanged);
    _player.playbackEventStream.listen((e) => _emitPlaybackState());
  }

  /// Subscribes to `audio_session`'s interruption + route-change streams.
  /// The session itself is configured once in `main.dart` before this
  /// handler is constructed; here we only react to it. Fire-and-forget from
  /// the constructor is intentional — these are best-effort OS integrations,
  /// not required for the handler to function.
  Future<void> _wireAudioSessionEvents() async {
    final session = await AudioSession.instance;
    _interruptionSub = session.interruptionEventStream.listen(onInterruption);
    _becomingNoisySub = session.becomingNoisyEventStream.listen((_) {
      // Headphones/Bluetooth disconnected — pause immediately so audio
      // doesn't suddenly blast out of the speaker.
      // Also covers the gap while the next paragraph is loading (player
      // paused but [_wantsPlayback] still set), so it doesn't start on the
      // speaker once loaded.
      pause();
    });
  }

  @visibleForTesting
  void onInterruption(AudioInterruptionEvent event) {
    if (event.begin) {
      switch (event.type) {
        case AudioInterruptionType.duck:
          // Another app needs to be briefly heard (e.g. a nav prompt) —
          // lower volume rather than pausing narration.
          _duckedByInterruption = true;
          _player.setVolume(0.3);
          break;
        case AudioInterruptionType.pause:
          // Transient: phone call, alarm, or a notification sound (the
          // speech session config pauses rather than ducks for those).
          // Android always follows up with an end event.
          _transientInterruption = true;
          _player.pause();
          _emitPlaybackState();
          break;
        case AudioInterruptionType.unknown:
          // Android: another app took focus permanently. No end event
          // follows, so this is a pause: whatever the user plays next plays.
          if (defaultTargetPlatform == TargetPlatform.android) {
            _transientInterruption = false;
            unawaited(pause());
            break;
          }
          // iOS: any interruption beginning (its end may still ask us to
          // resume).
          _transientInterruption = true;
          _player.pause();
          _emitPlaybackState();
          break;
      }
    } else {
      switch (event.type) {
        case AudioInterruptionType.duck:
          if (_duckedByInterruption) {
            _duckedByInterruption = false;
            _player.setVolume(1.0);
          }
          break;
        case AudioInterruptionType.pause:
          // Android: transient focus regained. iOS: interruption ended
          // with `shouldResume`.
          _transientInterruption = false;
          final decision = decideInterruptionResume(
            wantsPlayback: _wantsPlayback,
            loadInFlight: _loadInFlight || _starved || _fetchingChapter,
            processingState: _player.processingState,
            position: position,
            duration: _exactDuration,
          );
          switch (decision) {
            case InterruptionResumeDecision.resume:
              play();
              break;
            case InterruptionResumeDecision.advance:
              _lastCompletedIndex = null;
              _triggerAutoAdvance();
              break;
            case InterruptionResumeDecision.ignore:
              _emitPlaybackState();
              break;
          }
          break;
        case AudioInterruptionType.unknown:
          // iOS ended without `shouldResume` — stay paused.
          _transientInterruption = false;
          _emitPlaybackState();
          break;
      }
    }
  }

  Future<void> _onPlayerStateChanged(PlayerState state) async {
    _emitPlaybackState();

    // The end of the parts so far is not the end of the paragraph.
    if (state.processingState == ProcessingState.completed && _moreParts) {
      if (_wantsPlayback) _continueParts();
      unawaited(_queueParts());
      return;
    }

    // Auto-advance trigger. just_audio fires processingState == completed
    // reliably on both Android (ExoPlayer) and iOS (AVAudioPlayer) — no
    // polling workaround needed.
    // Only auto-advance when playback is still wanted and not paused for an
    // interruption; if the last <1s drains into `completed` while paused or
    // interrupted, leave `_lastCompletedIndex` unconsumed so resuming
    // advances cleanly to the next paragraph.
    if (state.processingState == ProcessingState.completed &&
        _wantsPlayback &&
        !_transientInterruption) {
      await _triggerAutoAdvance();
    }
  }

  /// Advances to the next paragraph past [_currentIndex]. Shared by the
  /// natural-completion listener, [play], and the interruption-end handler
  /// (which needs the same path when a paragraph finished during/around an
  /// interruption). Guarded by [_lastCompletedIndex] so it can never fire
  /// twice for the same paragraph.
  Future<void> _triggerAutoAdvance() async {
    if (!shouldAutoAdvance(
      currentIndex: _currentIndex,
      loadedIndex: _loadedIndex,
      lastCompletedIndex: _lastCompletedIndex,
    )) {
      return;
    }
    _lastCompletedIndex = _currentIndex;
    final fromIndex = _currentIndex!;
    final toIndex = fromIndex + 1;
    if (_callbacks.onAutoAdvance != null) {
      await _callbacks.onAutoAdvance!(fromIndex, toIndex);
    }
  }

  void _emitPlaybackState({bool? isLoading}) {
    final playing = _isEffectivelyPlaying;
    final processingState = _player.processingState;
    final bufferedPosition = _partOffset + _player.bufferedPosition;
    final position = this.position;

    playbackState.add(
      PlaybackState(
        controls: [
          MediaControl.skipToPrevious,
          playing ? MediaControl.pause : MediaControl.play,
          MediaControl.skipToNext,
          MediaControl.stop,
        ],
        systemActions: const {
          MediaAction.seek,
          MediaAction.skipToNext,
          MediaAction.skipToPrevious,
          MediaAction.play,
          MediaAction.pause,
          MediaAction.playPause,
        },
        androidCompactActionIndices: const [0, 1, 2],
        processingState: _mapProcessingState(
            processingState, isLoading ?? (_starved && _wantsPlayback ? true : null)),
        playing: playing,
        updatePosition: position,
        bufferedPosition: bufferedPosition,
        speed: _playbackSpeed,
      ),
    );
  }

  AudioProcessingState _mapProcessingState(
    ProcessingState s,
    bool? forcedLoading,
  ) {
    if (forcedLoading == true) return AudioProcessingState.loading;
    switch (s) {
      case ProcessingState.idle:
        // The player is idle for a moment before each paragraph. Android's
        // audio service shuts down when told "idle", and once the screen was
        // closed with Back nothing else keeps it alive: only [stop] says so.
        if (_currentIndex == null) return AudioProcessingState.idle;
        return _wantsPlayback
            ? AudioProcessingState.loading
            : AudioProcessingState.ready;
      case ProcessingState.loading:
      case ProcessingState.buffering:
        return AudioProcessingState.loading;
      case ProcessingState.ready:
        return AudioProcessingState.ready;
      case ProcessingState.completed:
        return AudioProcessingState.completed;
    }
  }
}
