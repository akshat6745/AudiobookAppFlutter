import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

/// A paragraph's loudness, one value (0..1) per [stepMs] of audio. About
/// 200 bytes per paragraph; read at the playback position to make the Voice
/// Orb breathe with the narrator (docs/DESIGN_2100.md §6) without a live FFT.
class LoudnessEnvelope {
  static const stepMs = 50;
  final Float32List values;
  const LoudnessEnvelope(this.values);

  double at(Duration position) {
    if (values.isEmpty || position.isNegative) return 0;
    final i = position.inMilliseconds ~/ stepMs;
    if (i < 0 || i >= values.length) return 0;
    return values[i];
  }

  /// MP3 or WAV bytes → envelope. Unknown formats give an empty envelope.
  static LoudnessEnvelope fromBytes(Uint8List bytes) {
    if (bytes.length > 12 &&
        bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[2] == 0x46 &&
        bytes[3] == 0x46) {
      return _fromWav(bytes);
    }
    return _fromMp3(bytes);
  }

  // ---- MP3: read each frame's global_gain from the Layer III side info.
  // It is the quantiser step, which tracks loudness closely enough for a
  // visual, and costs nothing compared with decoding.

  static const _brV1 = [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320];
  static const _brV2 = [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160];
  static const _srV1 = [44100, 48000, 32000];
  static const _srV2 = [22050, 24000, 16000];
  static const _srV25 = [11025, 12000, 8000];

  static LoudnessEnvelope _fromMp3(Uint8List b) {
    var pos = 0;
    // Skip an ID3v2 tag.
    if (b.length > 10 && b[0] == 0x49 && b[1] == 0x44 && b[2] == 0x33) {
      final size = (b[6] & 0x7f) << 21 | (b[7] & 0x7f) << 14 |
          (b[8] & 0x7f) << 7 | (b[9] & 0x7f);
      pos = 10 + size + ((b[5] & 0x10) != 0 ? 10 : 0);
    }
    final gains = <double>[]; // NaN = silent frame
    final frameMs = <double>[];
    while (pos + 4 <= b.length) {
      if (b[pos] != 0xFF || (b[pos + 1] & 0xE0) != 0xE0) {
        pos++;
        continue;
      }
      final h1 = b[pos + 1], h2 = b[pos + 2], h3 = b[pos + 3];
      final version = (h1 >> 3) & 0x3; // 0 = 2.5, 2 = 2, 3 = 1
      final layer = (h1 >> 1) & 0x3; // 1 = Layer III
      final crc = (h1 & 0x1) == 0;
      final brIdx = (h2 >> 4) & 0xF;
      final srIdx = (h2 >> 2) & 0x3;
      final pad = (h2 >> 1) & 0x1;
      final mono = ((h3 >> 6) & 0x3) == 3;
      if (version == 1 || layer != 1 || brIdx == 0 || brIdx == 15 || srIdx == 3) {
        pos++;
        continue;
      }
      final v1 = version == 3;
      final bitrate = (v1 ? _brV1 : _brV2)[brIdx] * 1000;
      final sr = (v1 ? _srV1 : (version == 2 ? _srV2 : _srV25))[srIdx];
      final len = (v1 ? 144 : 72) * bitrate ~/ sr + pad;
      if (len < 8 || pos + len > b.length) break;

      final side = pos + 4 + (crc ? 2 : 0);
      final ggBit = v1 ? (mono ? 39 : 41) : (mono ? 30 : 31);
      final p23 = _bits(b, side, ggBit - 21, 12);
      final gg = _bits(b, side, ggBit, 8);
      gains.add(p23 == 0 ? double.nan : gg.toDouble());
      frameMs.add((v1 ? 1152 : 576) * 1000 / sr);
      pos += len;
    }
    return _bucket(gains, frameMs);
  }

  static int _bits(Uint8List b, int start, int bitOffset, int count) {
    var v = 0;
    for (var i = 0; i < count; i++) {
      final bit = bitOffset + i;
      final byte = start + (bit >> 3);
      if (byte >= b.length) return 0;
      v = (v << 1) | ((b[byte] >> (7 - (bit & 7))) & 1);
    }
    return v;
  }

  /// Frames → fixed 50 ms steps (max per step), normalised per paragraph
  /// between the 10th and 95th percentile of voiced frames.
  static LoudnessEnvelope _bucket(List<double> raw, List<double> durMs) {
    if (raw.isEmpty) return LoudnessEnvelope(Float32List(0));
    final voiced = raw.where((g) => !g.isNaN).toList()..sort();
    if (voiced.isEmpty) return LoudnessEnvelope(Float32List(1));
    final lo = voiced[(voiced.length * 0.10).floor()];
    final hi = voiced[math.min(voiced.length - 1, (voiced.length * 0.95).floor())];
    final span = math.max(hi - lo, 1.0);

    final totalMs = durMs.fold<double>(0, (a, b) => a + b);
    final out = Float32List((totalMs / stepMs).ceil() + 1);
    var t = 0.0;
    for (var i = 0; i < raw.length; i++) {
      final g = raw[i];
      final v = g.isNaN ? 0.0 : ((g - lo) / span).clamp(0.05, 1.0);
      final idx = (t / stepMs).floor();
      if (v > out[idx]) out[idx] = v;
      t += durMs[i];
    }
    return LoudnessEnvelope(out);
  }

  // ---- WAV (on-device Kokoro): RMS per 50 ms of 16-bit PCM.
  static LoudnessEnvelope _fromWav(Uint8List b) {
    final bd = ByteData.sublistView(b);
    var pos = 12;
    var channels = 1, rate = 24000, bits = 16;
    int? dataStart, dataLen;
    while (pos + 8 <= b.length) {
      final id = String.fromCharCodes(b.sublist(pos, pos + 4));
      final size = bd.getUint32(pos + 4, Endian.little);
      if (id == 'fmt ' && pos + 24 <= b.length) {
        channels = bd.getUint16(pos + 10, Endian.little);
        rate = bd.getUint32(pos + 12, Endian.little);
        bits = bd.getUint16(pos + 22, Endian.little);
      } else if (id == 'data') {
        dataStart = pos + 8;
        dataLen = math.min(size, b.length - dataStart);
        break;
      }
      pos += 8 + size + (size & 1);
    }
    if (dataStart == null || bits != 16 || channels < 1) {
      return LoudnessEnvelope(Float32List(0));
    }
    final frameBytes = 2 * channels;
    final perStep = rate * stepMs ~/ 1000;
    final frames = dataLen! ~/ frameBytes;
    final steps = (frames / perStep).ceil();
    final out = Float32List(steps);
    var peak = 1e-6;
    for (var s = 0; s < steps; s++) {
      var sum = 0.0;
      var n = 0;
      for (var f = s * perStep; f < math.min(frames, (s + 1) * perStep); f++) {
        final v = bd.getInt16(dataStart + f * frameBytes, Endian.little) / 32768;
        sum += v * v;
        n++;
      }
      out[s] = n == 0 ? 0 : math.sqrt(sum / n);
      peak = math.max(peak, out[s]);
    }
    for (var s = 0; s < steps; s++) {
      out[s] = (out[s] / peak).clamp(0.0, 1.0);
    }
    return LoudnessEnvelope(out);
  }
}

/// Envelopes for the last few paragraphs, computed off the UI isolate.
class LoudnessCache {
  final _done = <String, LoudnessEnvelope>{};
  final _pending = <String>{};

  /// Envelope for [audioUri] if ready; otherwise starts computing it and
  /// returns null (the orb idles for the first few frames).
  LoudnessEnvelope? lookup(String? audioUri) {
    if (audioUri == null) return null;
    final hit = _done[audioUri];
    if (hit != null) return hit;
    if (_pending.add(audioUri)) _compute(audioUri);
    return null;
  }

  Future<void> _compute(String uri) async {
    try {
      if (uri.startsWith('http') || uri.startsWith('data:')) {
        _done[uri] = LoudnessEnvelope(Float32List(0));
        return;
      }
      final path = uri.startsWith('file://') ? Uri.parse(uri).toFilePath() : uri;
      final env = await Isolate.run(
          () => LoudnessEnvelope.fromBytes(File(path).readAsBytesSync()));
      _done[uri] = env;
      while (_done.length > 12) {
        _done.remove(_done.keys.first);
      }
    } catch (_) {
      _done[uri] = LoudnessEnvelope(Float32List(0));
    } finally {
      _pending.remove(uri);
    }
  }
}

final loudnessCache = LoudnessCache();
