import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/storage.dart';

class ReaderSettings {
  final double fontSize;
  final bool serif;

  /// Who is speaking, in small letters under the paragraph.
  final bool speakerNames;

  const ReaderSettings({
    this.fontSize = 18,
    this.serif = true,
    this.speakerNames = true,
  });

  static const minFont = 14.0;
  static const maxFont = 26.0;

  ReaderSettings copyWith({double? fontSize, bool? serif, bool? speakerNames}) =>
      ReaderSettings(
        fontSize: (fontSize ?? this.fontSize).clamp(minFont, maxFont),
        serif: serif ?? this.serif,
        speakerNames: speakerNames ?? this.speakerNames,
      );

  Map<String, dynamic> toJson() => {
        'fontSize': fontSize,
        'serif': serif,
        'speakerNames': speakerNames,
      };

  factory ReaderSettings.fromJson(Map<String, dynamic> json) =>
      const ReaderSettings().copyWith(
        fontSize: (json['fontSize'] as num?)?.toDouble(),
        serif: json['serif'] as bool?,
        speakerNames: json['speakerNames'] as bool?,
      );
}

/// Reader typography, persisted so it survives chapter changes and restarts.
class ReaderSettingsNotifier extends StateNotifier<ReaderSettings> {
  ReaderSettingsNotifier() : super(const ReaderSettings()) {
    _load();
  }

  Future<void> _load() async {
    final raw = await Storage.getString(StorageKeys.readerSettings);
    if (raw == null || !mounted) return;
    try {
      state = ReaderSettings.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {}
  }

  Future<void> update(ReaderSettings next) async {
    state = next;
    await Storage.setString(
        StorageKeys.readerSettings, jsonEncode(next.toJson()));
  }
}

final readerSettingsProvider =
    StateNotifierProvider<ReaderSettingsNotifier, ReaderSettings>(
  (_) => ReaderSettingsNotifier(),
);
