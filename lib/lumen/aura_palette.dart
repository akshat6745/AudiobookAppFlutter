import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/audio_providers.dart';
import '../providers/progress_providers.dart';
import '../services/novel_api.dart';
import '../services/storage.dart';
import 'lumen_tokens.dart';

/// Colours picked from a book's cover; the app shows only [accent].
class AuraColors {
  final Color dominant;
  final Color vibrant;
  final Color muted;

  const AuraColors(this.dominant, this.vibrant, this.muted);

  static const fallback = AuraColors(
      LumenColors.auraAmber, LumenColors.auraEmber, LumenColors.auraViolet);

  /// The one accent: the cover's own hue, softened so it sits quietly on
  /// near-black and stays easy to read as text.
  Color get accent {
    final c = HSLColor.fromColor(dominant);
    return c
        .withSaturation(c.saturation.clamp(0.0, 0.42))
        .withLightness(0.74)
        .toColor();
  }

  List<int> toInts() => [dominant, vibrant, muted].map((c) => c.toARGB32()).toList();

  static AuraColors? fromInts(List<dynamic>? v) {
    if (v == null || v.length != 3) return null;
    return AuraColors(Color(v[0] as int), Color(v[1] as int), Color(v[2] as int));
  }

  @override
  bool operator ==(Object other) =>
      other is AuraColors &&
      other.dominant == dominant &&
      other.vibrant == vibrant &&
      other.muted == muted;

  @override
  int get hashCode => Object.hash(dominant, vibrant, muted);
}

/// Picks dominant / vibrant / muted from raw RGBA pixels and shifts them to
/// be luminous on black. Pure, so it's unit-tested.
AuraColors extractAura(Uint8List rgba) {
  const bins = 12;
  final weight = List<double>.filled(bins, 0);
  final sumR = List<double>.filled(bins, 0);
  final sumG = List<double>.filled(bins, 0);
  final sumB = List<double>.filled(bins, 0);
  double bestVib = -1;
  HSLColor? vib;

  for (var i = 0; i + 3 < rgba.length; i += 4) {
    if (rgba[i + 3] < 128) continue;
    final c = Color.fromARGB(255, rgba[i], rgba[i + 1], rgba[i + 2]);
    final hsv = HSVColor.fromColor(c);
    if (hsv.value < 0.12) continue; // near black says nothing about mood
    if (hsv.saturation < 0.12 && hsv.value > 0.9) continue; // paper white
    final w = 0.15 + hsv.saturation * hsv.value;
    final b = (hsv.hue / 360 * bins).floor() % bins;
    weight[b] += w;
    sumR[b] += rgba[i] * w;
    sumG[b] += rgba[i + 1] * w;
    sumB[b] += rgba[i + 2] * w;
    final score = hsv.saturation * hsv.value;
    if (score > bestVib) {
      bestVib = score;
      vib = HSLColor.fromColor(c);
    }
  }

  var top = 0;
  for (var b = 1; b < bins; b++) {
    if (weight[b] > weight[top]) top = b;
  }
  if (weight[top] == 0) return AuraColors.fallback;

  final dom = HSLColor.fromColor(Color.fromARGB(
    255,
    (sumR[top] / weight[top]).round(),
    (sumG[top] / weight[top]).round(),
    (sumB[top] / weight[top]).round(),
  ));
  var vibrant = vib ?? dom;
  if (_hueDistance(vibrant.hue, dom.hue) < 25) {
    vibrant = vibrant.withHue((dom.hue + 40) % 360);
  }

  HSLColor luminous(HSLColor c, double l) => c
      .withSaturation(c.saturation.clamp(0.45, 0.85))
      .withLightness(l);

  return AuraColors(
    luminous(dom, 0.62).toColor(),
    luminous(vibrant, 0.66).toColor(),
    luminous(dom.withHue((dom.hue + 330) % 360), 0.2).toColor(),
  );
}

double _hueDistance(double a, double b) {
  final d = (a - b).abs() % 360;
  return d > 180 ? 360 - d : d;
}

/// Memory + disk cache of each book's aura, keyed by slug.
class AuraRepository {
  AuraRepository({Dio? dio}) : _dio = dio ?? Dio();
  final Dio _dio;
  final Map<String, AuraColors> _mem = {};
  Map<String, dynamic>? _disk;

  Future<AuraColors> forSlug(String slug) async {
    final hit = _mem[slug];
    if (hit != null) return hit;
    _disk ??= await _loadDisk();
    final saved = AuraColors.fromInts(_disk![slug] as List<dynamic>?);
    if (saved != null) return _mem[slug] = saved;

    try {
      // The 160 px WebP thumbnail is tiny; decode it at 32 px wide.
      final res = await _dio.get<List<int>>(
        '${novelApi.coverUrl(slug)}?w=160',
        options: Options(
          responseType: ResponseType.bytes,
          receiveTimeout: const Duration(seconds: 8),
        ),
      );
      final codec = await ui.instantiateImageCodec(
          Uint8List.fromList(res.data!),
          targetWidth: 32);
      final frame = await codec.getNextFrame();
      final data =
          await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
      frame.image.dispose();
      final aura = extractAura(data!.buffer.asUint8List());
      _mem[slug] = aura;
      _disk![slug] = aura.toInts();
      await Storage.setString(StorageKeys.auraPalettes, jsonEncode(_disk));
      return aura;
    } catch (_) {
      // No cover / offline: fallback, not cached, so it's retried later.
      return AuraColors.fallback;
    }
  }

  Future<Map<String, dynamic>> _loadDisk() async {
    try {
      final raw = await Storage.getString(StorageKeys.auraPalettes);
      if (raw != null) return jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {}
    return {};
  }
}

final auraRepositoryProvider = Provider((_) => AuraRepository());

final auraForSlugProvider =
    FutureProvider.family<AuraColors, String>((ref, slug) {
  return ref.read(auraRepositoryProvider).forSlug(slug);
});

/// The accent of the book that is playing, else of the one read last.
final currentAccentProvider = Provider<Color>((ref) {
  final slug = ref.watch(audioStateProvider.select((s) => s.novel?.slug)) ??
      ref.watch(progressProvider.select(_lastRead));
  return slug == null
      ? AuraColors.fallback.accent
      : ref.watch(accentForSlugProvider(slug));
});

String? _lastRead(Map<String, ReadingPosition> positions) {
  String? slug;
  DateTime? at;
  for (final MapEntry(:key, :value) in positions.entries) {
    final t = value.updatedAt;
    if (t == null) return key; // written on this phone just now
    if (at == null || t.isAfter(at)) (slug, at) = (key, t);
  }
  return slug;
}

final accentForSlugProvider = Provider.family<Color, String>((ref, slug) =>
    (ref.watch(auraForSlugProvider(slug)).valueOrNull ?? AuraColors.fallback)
        .accent);
