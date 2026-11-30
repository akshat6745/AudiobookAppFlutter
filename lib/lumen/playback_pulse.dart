import 'dart:async';
import 'dart:math' as math;

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/audio_providers.dart';

import '../services/audio_handler.dart';
import 'loudness_envelope.dart';

/// One per-frame source of playback visuals: position, duration, smoothed
/// loudness. Ticks (~30 fps) only while narration plays AND something is
/// listening, so an idle app does no work (principle 4). Read-only: it never
/// touches playback.
class PlaybackPulse extends ChangeNotifier {
  PlaybackPulse(this._handler) {
    _sub = _handler.playbackState.listen(_onState);
  }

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

  bool _scheduled = false;
  Duration _lastTick = Duration.zero;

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

  void _schedule() {
    if (_scheduled || !hasListeners) return;
    _scheduled = true;
    SchedulerBinding.instance.scheduleFrameCallback(_onFrame);
  }

  void _onFrame(Duration ts) {
    _scheduled = false;
    if (!hasListeners) return;
    // 30 fps is plenty for ambient light.
    if (ts - _lastTick >= const Duration(milliseconds: 32)) {
      _lastTick = ts;
      _sample(paused: !playing);
      notifyListeners();
    }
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
  void dispose() {
    _sub.cancel();
    super.dispose();
  }
}

final playbackPulseProvider = Provider<PlaybackPulse>((ref) {
  final pulse = PlaybackPulse(ref.watch(audioHandlerProvider));
  ref.onDispose(pulse.dispose);
  return pulse;
});
