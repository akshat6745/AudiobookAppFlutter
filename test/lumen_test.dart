import 'dart:math' as math;
import 'dart:typed_data';

import 'package:audiobook_app/lumen/aura_palette.dart';
import 'package:audiobook_app/lumen/loudness_envelope.dart';
import 'package:audiobook_app/lumen/lumen_settings.dart';
import 'package:audiobook_app/lumen/word_light.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

/// Writes [count] bits of [value] at [bitOffset] (MSB first).
void _putBits(Uint8List b, int start, int bitOffset, int count, int value) {
  for (var i = 0; i < count; i++) {
    final bit = bitOffset + i;
    final byte = start + (bit >> 3);
    final on = (value >> (count - 1 - i)) & 1;
    if (on == 1) b[byte] |= 1 << (7 - (bit & 7));
  }
}

/// MPEG-2 Layer III, 24 kHz, 48 kbps, mono, no CRC: what edge-tts emits.
/// Frame = 72 * 48000 / 24000 = 144 bytes, 24 ms each.
Uint8List _mp3(List<int?> gains) {
  const len = 144;
  final out = Uint8List(len * gains.length);
  for (var f = 0; f < gains.length; f++) {
    final o = f * len;
    out[o] = 0xFF;
    out[o + 1] = 0xF3; // MPEG-2, Layer III, no CRC
    out[o + 2] = 0x64; // bitrate idx 6 (48k), sr idx 1 (24k), no pad
    out[o + 3] = 0xC4; // mono
    final g = gains[f];
    // part2_3_length (12 bits at 9) = 0 marks a silent frame.
    _putBits(out, o + 4, 9, 12, g == null ? 0 : 400);
    _putBits(out, o + 4, 30, 8, g ?? 0);
  }
  return out;
}

Uint8List _wav(List<double> samples, {int rate = 1000}) {
  final data = ByteData(44 + samples.length * 2);
  void s(int o, String t) {
    for (var i = 0; i < 4; i++) {
      data.setUint8(o + i, t.codeUnitAt(i));
    }
  }

  s(0, 'RIFF');
  data.setUint32(4, 36 + samples.length * 2, Endian.little);
  s(8, 'WAVE');
  s(12, 'fmt ');
  data.setUint32(16, 16, Endian.little);
  data.setUint16(20, 1, Endian.little);
  data.setUint16(22, 1, Endian.little);
  data.setUint32(24, rate, Endian.little);
  data.setUint32(28, rate * 2, Endian.little);
  data.setUint16(32, 2, Endian.little);
  data.setUint16(34, 16, Endian.little);
  s(36, 'data');
  data.setUint32(40, samples.length * 2, Endian.little);
  for (var i = 0; i < samples.length; i++) {
    data.setInt16(44 + i * 2, (samples[i] * 32767).round(), Endian.little);
  }
  return data.buffer.asUint8List();
}

void main() {
  group('tier', () {
    test('system reduce motion always wins', () {
      expect(
          resolveTier(
              choice: LumenTierChoice.full, reduceMotion: true, slowFrames: false),
          LumenTier.still);
    });
    test('auto drops to lite on slow frames', () {
      expect(
          resolveTier(
              choice: LumenTierChoice.auto, reduceMotion: false, slowFrames: false),
          LumenTier.full);
      expect(
          resolveTier(
              choice: LumenTierChoice.auto, reduceMotion: false, slowFrames: true),
          LumenTier.lite);
    });
    test('a manual choice sticks even with slow frames', () {
      expect(
          resolveTier(
              choice: LumenTierChoice.full, reduceMotion: false, slowFrames: true),
          LumenTier.full);
    });
  });

  test('settings round-trip and default to off', () {
    const d = LumenSettings();
    expect(d.enabled, isFalse);
    expect(d.sound, isFalse);
    final back = LumenSettings.fromJson(
        d.copyWith(enabled: true, tier: LumenTierChoice.lite).toJson());
    expect(back.enabled, isTrue);
    expect(back.tier, LumenTierChoice.lite);
    expect(LumenSettings.fromJson({'tier': 'nonsense'}).tier, LumenTierChoice.auto);
  });

  group('loudness envelope', () {
    test('MP3 frame gains map to 0..1 and silence to 0', () {
      // 24 ms frames: quiet, loud, silent, loud...
      final gains = <int?>[for (var i = 0; i < 40; i++) i % 4 == 2 ? null : (i.isEven ? 150 : 190)];
      final env = LoudnessEnvelope.fromBytes(_mp3(gains));
      expect(env.values, isNotEmpty);
      // 40 frames × 24 ms = 960 ms → ~20 steps of 50 ms.
      expect(env.values.length, inInclusiveRange(19, 21));
      expect(env.values.reduce(math.max), closeTo(1.0, 1e-6));
      expect(env.values.every((v) => v >= 0 && v <= 1), isTrue);
    });

    test('all-silent MP3 stays dark', () {
      final env = LoudnessEnvelope.fromBytes(_mp3(List.filled(10, null)));
      expect(env.values.every((v) => v == 0), isTrue);
    });

    test('skips an ID3 tag', () {
      final id3 = Uint8List(20)
        ..setAll(0, [0x49, 0x44, 0x33, 4, 0, 0, 0, 0, 0, 10]);
      final env = LoudnessEnvelope.fromBytes(
          Uint8List.fromList([...id3, ..._mp3(List.filled(10, 180))]));
      expect(env.values, isNotEmpty);
    });

    test('garbage gives an empty envelope, not a crash', () {
      final env = LoudnessEnvelope.fromBytes(Uint8List.fromList(List.generate(500, (i) => i * 7 % 251)));
      expect(env.at(const Duration(seconds: 1)), 0);
    });

    test('WAV RMS: loud half is brighter than quiet half', () {
      // 1 kHz sample rate: 50 samples per step.
      final samples = [
        for (var i = 0; i < 100; i++) 0.05 * math.sin(i),
        for (var i = 0; i < 100; i++) 0.9 * math.sin(i),
      ];
      final env = LoudnessEnvelope.fromBytes(_wav(samples));
      expect(env.values.length, 4);
      expect(env.at(const Duration(milliseconds: 10)),
          lessThan(env.at(const Duration(milliseconds: 160))));
      expect(env.values.reduce(math.max), closeTo(1.0, 1e-6));
    });

    test('lookups outside the audio are 0', () {
      final env = LoudnessEnvelope(Float32List.fromList([0.5, 0.7]));
      expect(env.at(const Duration(milliseconds: -5)), 0);
      expect(env.at(const Duration(milliseconds: 60)), closeTo(0.7, 1e-6));
      expect(env.at(const Duration(seconds: 9)), 0);
    });
  });

  group('aura', () {
    Uint8List fill(List<Color> colors, int each) {
      final out = <int>[];
      for (final c in colors) {
        for (var i = 0; i < each; i++) {
          out.addAll([(c.r * 255).round(), (c.g * 255).round(), (c.b * 255).round(), 255]);
        }
      }
      return Uint8List.fromList(out);
    }

    test('picks the dominant hue and makes it luminous', () {
      final mostlyBlue = extractAura(Uint8List.fromList(
          fill([const Color(0xFF1A3D8F)], 90) +
              fill([const Color(0xFFD04020)], 10)));
      expect(mostlyBlue, isNot(AuraColors.fallback));
      final h = HSLColor.fromColor(mostlyBlue.dominant);
      expect(h.hue, inInclusiveRange(200, 250));
      expect(h.lightness, closeTo(0.62, 0.02));
      // Vibrant is a different hue from dominant.
      expect((HSLColor.fromColor(mostlyBlue.vibrant).hue - h.hue).abs(),
          greaterThan(20));
    });

    test('a black or white cover falls back to Lamplight', () {
      expect(extractAura(fill([const Color(0xFF000000)], 50)), AuraColors.fallback);
      expect(extractAura(fill([const Color(0xFFFFFFFF)], 50)), AuraColors.fallback);
    });

    test('bright auras are dimmed so text keeps 4.5:1', () {
      const bright = AuraColors(Color(0xFFFFFFA0), Color(0xFFFFFF80), Color(0xFF202020));
      expect(bright.safeIntensity, lessThan(1));
      final peak = bright.dominant.computeLuminance() * 0.42 * bright.safeIntensity;
      const ink = Color(0xFFF4F1EA);
      expect((ink.computeLuminance() + 0.05) / (peak + 0.05), greaterThanOrEqualTo(4.5));
      const dark = AuraColors(Color(0xFF6A3A8A), Color(0xFF3A5A9A), Color(0xFF101018));
      expect(dark.safeIntensity, 1);
    });

    test('round-trips through ints', () {
      expect(AuraColors.fromInts(AuraColors.fallback.toInts()), AuraColors.fallback);
      expect(AuraColors.fromInts([1, 2]), isNull);
    });
  });

  group('word light', () {
    test('lights whole words only', () {
      const t = 'one two three';
      expect(litCharCount(t, 0), 0);
      expect(litCharCount(t, 0.1), 3); // inside "one" → end of "one"
      expect(litCharCount(t, 0.35), 7); // inside "two"
      expect(litCharCount(t, 1), t.length);
      expect(litCharCount('', 0.5), 0);
    });
  });
}
