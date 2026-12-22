import 'dart:async';
import 'dart:math' as math;

import 'package:audio_service/audio_service.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/audio_providers.dart';
import '../providers/playback_coordinator.dart';

import '../services/audio_handler.dart';
import 'lumen_fx.dart';
import 'loudness_envelope.dart';

/// One source of playback visuals: position, duration, smoothed loudness.
/// Ticks on a timer at [fps] (set from the quality tier) only while
/// narration plays, something is listening and the app is in the
/// foreground, so an idle or backgrounded app does no work. Each tick asks
/// for exactly one frame (a per-vsync frame callback would redraw the whole
/// screen at the display's 90-120 Hz). Read-only: it never touches playback.
class PlaybackPulse extends ChangeNotifier {
  PlaybackPulse(this._handler) {
    _sub = _handler.playbackState.listen(_onState);
    _life = AppLifecycleListener(
      onResume: _schedule,
      onHide: _stop,
      onPause: _stop,
    );
  }

  /// Visual update rate: 30 on Full, 15 on Lite, 0 (no animation) on Still.
  static int fps = 30;

  late final AppLifecycleListener _life;

  final AudiobookHandler _handler;
  late final StreamSubscription<PlaybackState> _sub;

  bool playing = false;
  bool loading = false;
  Duration position = Duration.zero;
  Duration? duration;

  /// Smoothed 0..1 narrator loudness.
  double level = 0;

  /// Paragraph whose audio the player has loaded (null while switching).
  int? get loadedIndex => _handler.loadedIndex;

  /// 0..1 share of the current paragraph already spoken.
  double get progress {
    final d = duration?.inMilliseconds ?? 0;
    if (d <= 0) return 0;
    return (position.inMilliseconds / d).clamp(0.0, 1.0);
  }

  late final FramePacer _pacer = FramePacer((_) => _tick());

  bool get _live => playing || loading || level > 0.01;

  void _schedule() {
    final f = fps;
    if (f <= 0 || !hasListeners || !_live) return _stop();
    final state = WidgetsBinding.instance.lifecycleState;
    if (state != null && state != AppLifecycleState.resumed) return _stop();
    _pacer
      ..fps = f
      ..start();
  }

  void _stop() => _pacer.stop();

  void _tick() {
    if (!hasListeners || fps <= 0) return _stop();
    _pacer.fps = fps;
    _sample(paused: !playing);
    notifyListeners();
    if (!_live) _stop();
  }

  // Between paragraphs the player stops and loads the next file for a
  // moment. Visually that's still narration: hold "playing" through short
  // gaps, and only show loading if it lasts, so the orb doesn't flip shape.
  static const _grace = Duration(milliseconds: 900);
  Timer? _settle;

  void _onState(PlaybackState ps) {
    final wasLive = playing || loading;
    final isLoading = !ps.playing &&
        (ps.processingState == AudioProcessingState.loading ||
            ps.processingState == AudioProcessingState.buffering);
    if (ps.playing) {
      _settle?.cancel();
      _settle = null;
      playing = true;
      loading = false;
    } else if (playing && _settle == null) {
      _settle = Timer(_grace, () {
        _settle = null;
        final now = _handler.playbackState.valueOrNull;
        if (now?.playing ?? false) return;
        playing = false;
        loading = now != null &&
            (now.processingState == AudioProcessingState.loading ||
                now.processingState == AudioProcessingState.buffering);
        _sample(paused: true);
        notifyListeners();
      });
      return;
    } else if (!playing) {
      loading = isLoading;
    }
    if (!wasLive && (playing || loading)) _schedule();
    if (!playing && _settle == null) {
      _sample(paused: true);
      notifyListeners();
    }
  }

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    if (playing || loading || level > 0.01) _schedule();
  }

  void _sample({required bool paused}) {
    position = _handler.position;
    duration = _handler.duration;
    final env = loudnessCache.lookup(_handler.currentAudioUri);
    final target = paused ? 0.0 : (env?.at(_handler.filePosition) ?? 0.35);
    // Fast attack, slow release: syllables pop, gaps breathe out.
    final k = target > level ? 0.55 : 0.12;
    level += (target - level) * k;
    if (level < 0.005) level = 0;
    level = math.min(level, 1);
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (!hasListeners) _stop();
  }

  @override
  void dispose() {
    _settle?.cancel();
    _stop();
    _life.dispose();
    _sub.cancel();
    super.dispose();
  }
}

final playbackPulseProvider = Provider<PlaybackPulse>((ref) {
  final pulse = PlaybackPulse(ref.watch(audioHandlerProvider));
  ref.onDispose(pulse.dispose);
  return pulse;
});

/// "Is narration going on", ignoring the split-second stops between
/// paragraphs. Turns on at once, off only after a real pause. For visuals
/// that shouldn't flicker on every paragraph (the reader's focus mode).
final steadyNarratingProvider =
    StateNotifierProvider<_SteadyNarrating, bool>((ref) {
  // Loading a paragraph counts as narrating: jumping to paragraph 80 loads
  // for a second or two, and focus mode must not drop out meanwhile.
  bool live(AudioState s) => s.isPlaying || s.isLoading;
  final n = _SteadyNarrating(live(ref.read(audioStateProvider)));
  ref.listen<bool>(audioStateProvider.select(live), (_, on) => n.set(on));
  return n;
});

class _SteadyNarrating extends StateNotifier<bool> {
  _SteadyNarrating(super.initial);
  Timer? _t;

  /// A user's own play/pause shows at once (no grace period).
  void now(bool playing) {
    _t?.cancel();
    state = playing;
  }

  void set(bool playing) {
    _t?.cancel();
    if (playing) {
      state = true;
    } else {
      _t = Timer(PlaybackPulse._grace, () => state = false);
    }
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }
}

/// Play/pause from a Lumen control: toggles and updates the steady state
/// immediately, so the icon answers the tap without waiting.
void lumenToggle(WidgetRef ref) {
  final playing = ref.read(audioStateProvider).isPlaying;
  ref.read(steadyNarratingProvider.notifier).now(!playing);
  // Once the toggle settles, follow the handler's real intent so the icon
  // can never stay on "playing" when nothing was started.
  ref.read(playbackCoordinatorProvider).toggle().whenComplete(() {
    final h = ref.read(audioHandlerProvider);
    ref.read(steadyNarratingProvider.notifier).now(h.wantsPlayback);
  });
}
