import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/storage.dart';

class LumenSettings {
  /// Feature flag: Lamplight stays the default look.
  final bool enabled;
  final bool haptics;
  final bool sound; // off by default

  const LumenSettings({
    this.enabled = false,
    this.haptics = true,
    this.sound = false,
  });

  LumenSettings copyWith({
    bool? enabled,
    bool? haptics,
    bool? sound,
  }) =>
      LumenSettings(
        enabled: enabled ?? this.enabled,
        haptics: haptics ?? this.haptics,
        sound: sound ?? this.sound,
      );

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'haptics': haptics,
        'sound': sound,
      };

  factory LumenSettings.fromJson(Map<String, dynamic> j) => LumenSettings(
        enabled: j['enabled'] as bool? ?? false,
        haptics: j['haptics'] as bool? ?? true,
        sound: j['sound'] as bool? ?? false,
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

/// "Remove animations" is on in the system settings.
bool lumenReduced(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context);
