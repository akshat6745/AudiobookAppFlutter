import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sensors_plus/sensors_plus.dart';

import '../services/tts/wav_encoder.dart';

/// Compiled fragment programs. A shader that fails to compile (some GPUs)
/// stays null and the widget paints its non-shader fallback (§9 risks).
class LumenShaders {
  static ui.FragmentProgram? aura;
  static ui.FragmentProgram? orb;
  static ui.FragmentProgram? genie;
  static Future<void>? _loading;

  static Future<void> ensureLoaded() => _loading ??= _load();

  static Future<void> _load() async {
    Future<ui.FragmentProgram?> one(String path) async {
      try {
        return await ui.FragmentProgram.fromAsset(path);
      } catch (e) {
        debugPrint('Lumen: shader $path unavailable ($e); using fallback');
        return null;
      }
    }

    aura = await one('shaders/aura.frag');
    orb = await one('shaders/orb.frag');
    genie = await one('shaders/genie.frag');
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

/// Device tilt (−1..1 per axis) from gravity, low-pass filtered. Only
/// listens while someone listens to it, so it costs nothing off screen.
class LumenTilt {
  static final ValueNotifier<Offset> value = ValueNotifier(Offset.zero);
  static StreamSubscription<AccelerometerEvent>? _sub;
  static int _users = 0;

  static void acquire() {
    if (_users++ > 0) return;
    try {
      // 20 Hz is plenty for a smoothed parallax and a quarter of the
      // sensor wakeups of the UI rate.
      _sub = accelerometerEventStream(
              samplingPeriod: const Duration(milliseconds: 50))
          .listen((e) {
        // Phone upright in portrait ≈ (0, 9.8, 0); tilt = sideways / pitch.
        final target = Offset(
          (-e.x / 9.8).clamp(-1.0, 1.0),
          ((e.z / 9.8) - 0.35).clamp(-1.0, 1.0),
        );
        final next = Offset.lerp(value.value, target, 0.3)!;
        // Skip imperceptible changes so listeners don't rebuild for noise.
        if ((next - value.value).distance > 0.004) value.value = next;
      }, onError: (_) {});
    } catch (_) {}
  }

  static void release() {
    if (--_users > 0) return;
    _users = 0;
    _sub?.cancel();
    _sub = null;
    value.value = Offset.zero;
  }
}
