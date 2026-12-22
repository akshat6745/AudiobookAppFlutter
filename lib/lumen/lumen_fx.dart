import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';

import '../services/tts/wav_encoder.dart';

/// The one animation clock for every Lumen effect. Effects that run at the
/// same time share its ticks, so the app draws at most 30 frames a second
/// in total (separate timers, or Tickers at the display's 90-120 Hz, would
/// each add their own frames). [fps] below 30 skips ticks (15 = every 2nd).
class FramePacer {
  FramePacer(this.onTick, {this.fps = 30});
  final void Function(Duration elapsed) onTick;
  int fps;

  static const _rate = 30;
  static final _active = <FramePacer>{};
  static Timer? _timer;
  static int _count = 0;
  static final _clock = Stopwatch()..start();

  Duration _start = Duration.zero;

  bool get isActive => _active.contains(this);

  void start() {
    if (!_active.add(this)) return;
    _start = _clock.elapsed;
    _life ??= AppLifecycleListener(onHide: _halt, onShow: _run);
    _run();
  }

  // Nothing is drawn while the app is hidden, but narration keeps the
  // process alive, so the clock has to stop itself.
  static AppLifecycleListener? _life;

  static void _halt() {
    _timer?.cancel();
    _timer = null;
  }

  static void _run() {
    if (_active.isEmpty || _timer != null) return;
    final s = WidgetsBinding.instance.lifecycleState;
    if (s == AppLifecycleState.hidden || s == AppLifecycleState.paused) return;
    _timer = Timer.periodic(
        const Duration(milliseconds: 1000 ~/ _rate), (_) => _beat());
  }

  void stop() {
    _active.remove(this);
    if (_active.isEmpty) _halt();
  }

  void dispose() => stop();

  static void _beat() {
    _count++;
    final now = _clock.elapsed;
    for (final p in List.of(_active)) {
      if (!_active.contains(p)) continue;
      final every = p.fps >= _rate ? 1 : (_rate / p.fps.clamp(1, _rate)).round();
      if (_count % every == 0) p.onTick(now - p._start);
    }
  }
}

/// Haptic vocabulary (§5): tick, detent, land, bloom. Callers check the
/// user's Lumen haptics setting; the OS setting is honoured by the platform.
class LumenHaptics {
  static void tick() => HapticFeedback.selectionClick();
  static void detent() => HapticFeedback.lightImpact();
  static void land() => HapticFeedback.mediumImpact();

  /// Chapter finished: a soft rising pattern.
  static Future<void> bloom() async {
    HapticFeedback.selectionClick();
    await Future<void>.delayed(const Duration(milliseconds: 90));
    HapticFeedback.lightImpact();
    await Future<void>.delayed(const Duration(milliseconds: 110));
    HapticFeedback.mediumImpact();
  }
}

/// Optional UI sounds (§5), off by default. Synthesised once into WAV files
/// (no bundled assets) and played on a separate player that never takes
/// audio focus, and never while narration is playing.
class LumenSounds {
  static AudioPlayer? _player;
  static final Map<String, String> _files = {};

  static Future<void> tink({required bool narrating}) =>
      _play('tink', narrating, () => _tone(const [2093, 3136], 0.18, 0.22));

  static Future<void> swell({required bool narrating}) =>
      _play('swell', narrating, () => _tone(const [523, 659, 784], 0.9, 0.12, attack: 0.45));

  static Future<void> _play(
      String name, bool narrating, Float32List Function() synth) async {
    if (narrating) return;
    try {
      var path = _files[name];
      if (path == null) {
        final dir = await getTemporaryDirectory();
        final f = File('${dir.path}/lumen_$name.wav');
        if (!f.existsSync()) {
          await f.writeAsBytes(encodeWavPcm16(synth(), 24000));
        }
        path = _files[name] = f.path;
      }
      final p = _player ??= AudioPlayer(handleAudioSessionActivation: false);
      await p.setFilePath(path);
      await p.play();
    } catch (_) {}
  }

  static Float32List _tone(List<double> freqs, double seconds, double gain,
      {double attack = 0.004}) {
    const sr = 24000;
    final n = (sr * seconds).round();
    final out = Float32List(n);
    for (var i = 0; i < n; i++) {
      final t = i / sr;
      final env = math.min(1.0, t / attack) * math.exp(-4.5 * t / seconds);
      var v = 0.0;
      for (var k = 0; k < freqs.length; k++) {
        v += math.sin(2 * math.pi * freqs[k] * t) / (k + 1);
      }
      out[i] = v * env * gain;
    }
    return out;
  }
}
