import 'dart:async';
import 'dart:math' as math;

import 'package:audio_service/audio_service.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/audio_providers.dart';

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

  void _onState(PlaybackState ps) {
    final wasLive = playing || loading;
    playing = ps.playing;
    loading = !ps.playing &&
        (ps.processingState == AudioProcessingState.loading ||
            ps.processingState == AudioProcessingState.buffering);
    if (!wasLive && (playing || loading)) _schedule();
    if (!playing) {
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
    final target = paused ? 0.0 : (env?.at(position) ?? 0.35);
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
