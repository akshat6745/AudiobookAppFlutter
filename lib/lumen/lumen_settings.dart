import 'dart:convert';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/storage.dart';

/// Quality tiers (docs/DESIGN_2100.md §6).
/// *Full*: every effect. *Lite*: static aura, no blur/noise, orb without
/// turbulence. *Still*: no ambient motion at all (reduce motion).
enum LumenTier { full, lite, still }

enum LumenTierChoice { auto, full, lite, still }

class LumenSettings {
  /// Feature flag: Lamplight stays the default until Lumen meets its budget.
  final bool enabled;
  final LumenTierChoice tier;
  final bool haptics;
  final bool sound; // off by default
  final bool tilt;

  /// Voice Orb drawn as a cloud of light particles instead of glass.
  final bool particleOrb;

  const LumenSettings({
    this.enabled = false,
    this.tier = LumenTierChoice.auto,
    this.haptics = true,
    this.sound = false,
    this.tilt = true,
    this.particleOrb = true,
  });

  LumenSettings copyWith({
    bool? enabled,
    LumenTierChoice? tier,
    bool? haptics,
    bool? sound,
    bool? tilt,
    bool? particleOrb,
  }) =>
      LumenSettings(
        enabled: enabled ?? this.enabled,
        tier: tier ?? this.tier,
        haptics: haptics ?? this.haptics,
        sound: sound ?? this.sound,
        tilt: tilt ?? this.tilt,
        particleOrb: particleOrb ?? this.particleOrb,
      );

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'tier': tier.name,
        'haptics': haptics,
        'sound': sound,
        'tilt': tilt,
        'particleOrb': particleOrb,
      };

  factory LumenSettings.fromJson(Map<String, dynamic> j) => LumenSettings(
        enabled: j['enabled'] as bool? ?? false,
        tier: LumenTierChoice.values.asNameMap()[j['tier']] ??
            LumenTierChoice.auto,
        haptics: j['haptics'] as bool? ?? true,
        sound: j['sound'] as bool? ?? false,
        tilt: j['tilt'] as bool? ?? true,
        particleOrb: j['particleOrb'] as bool? ?? true,
      );
}

class LumenSettingsNotifier extends StateNotifier<LumenSettings> {
  LumenSettingsNotifier({bool load = true}) : super(const LumenSettings()) {
    if (load) _load();
  }

  Future<void> _load() async {
    final raw = await Storage.getString(StorageKeys.lumenSettings);
    if (raw == null || !mounted) return;
    try {
      state = LumenSettings.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {}
  }

  Future<void> update(LumenSettings next) async {
    state = next;
    await Storage.setString(
        StorageKeys.lumenSettings, jsonEncode(next.toJson()));
  }
}

final lumenSettingsProvider =
    StateNotifierProvider<LumenSettingsNotifier, LumenSettings>(
        (_) => LumenSettingsNotifier());

/// True when the Lumen look is on.
final lumenEnabledProvider =
    Provider<bool>((ref) => ref.watch(lumenSettingsProvider).enabled);

/// Pure tier decision, unit-tested.
LumenTier resolveTier({
  required LumenTierChoice choice,
  required bool reduceMotion,
  required bool slowFrames,
}) {
  if (reduceMotion) return LumenTier.still; // the system setting always wins
  switch (choice) {
    case LumenTierChoice.full:
      return LumenTier.full;
    case LumenTierChoice.lite:
      return LumenTier.lite;
    case LumenTierChoice.still:
      return LumenTier.still;
    case LumenTierChoice.auto:
      return slowFrames ? LumenTier.lite : LumenTier.full;
  }
}

/// Watches frame timings; flips to "slow" when most of the recent frames
/// missed a 16 ms budget. Once slow, it stays slow for the session (no
/// flapping between tiers).
class FrameBudgetMonitor extends StateNotifier<bool> {
  FrameBudgetMonitor() : super(false) {
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
  }

  static const _budgetMicros = 16000;
  static const _window = 120;
  final List<bool> _recent = [];

  void _onTimings(List<FrameTiming> timings) {
    if (state) return;
    for (final t in timings) {
      final total = t.buildDuration.inMicroseconds +
          t.rasterDuration.inMicroseconds;
      _recent.add(total > _budgetMicros);
    }
    if (_recent.length > _window) {
      _recent.removeRange(0, _recent.length - _window);
    }
    if (_recent.length == _window &&
        _recent.where((slow) => slow).length > _window * 0.25) {
      state = true;
    }
  }

  @override
  void dispose() {
    SchedulerBinding.instance.removeTimingsCallback(_onTimings);
    super.dispose();
  }
}

final slowFramesProvider =
    StateNotifierProvider<FrameBudgetMonitor, bool>((_) => FrameBudgetMonitor());

/// The tier for this build context (needs MediaQuery for reduce motion).
LumenTier lumenTierOf(BuildContext context, WidgetRef ref) {
  return resolveTier(
    choice: ref.watch(lumenSettingsProvider.select((s) => s.tier)),
    reduceMotion: MediaQuery.of(context).disableAnimations,
    slowFrames: ref.watch(slowFramesProvider),
  );
}
