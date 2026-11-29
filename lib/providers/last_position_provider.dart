import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/storage.dart';

class LastPosition {
  final int chapter;
  final int paragraph;
  final String preview;
  final DateTime updatedAt;

  /// Chapter title at the time of listening, so "continue" entry points can
  /// open the exact chapter without refetching the chapter list. Empty for
  /// entries saved before this field existed.
  final String chapterTitle;

  const LastPosition({
    required this.chapter,
    required this.paragraph,
    required this.preview,
    required this.updatedAt,
    this.chapterTitle = '',
  });

  Map<String, dynamic> toJson() => {
        'chapter': chapter,
        'paragraph': paragraph,
        'preview': preview,
        'updatedAt': updatedAt.toIso8601String(),
        'chapterTitle': chapterTitle,
      };

  factory LastPosition.fromJson(Map<String, dynamic> json) => LastPosition(
        chapter: json['chapter'] as int,
        paragraph: json['paragraph'] as int,
        preview: json['preview'] as String? ?? '',
        updatedAt:
            DateTime.tryParse(json['updatedAt'] as String? ?? '') ??
                DateTime.now(),
        chapterTitle: json['chapterTitle'] as String? ?? '',
      );
}

const _storageKey = 'last_positions';

class LastPositionNotifier extends StateNotifier<Map<String, LastPosition>> {
  LastPositionNotifier() : super(const {}) {
    _load();
  }

  Future<void> _load() async {
    final raw = await Storage.getString(_storageKey);
    if (raw == null) return;
    try {
      final map = (jsonDecode(raw) as Map<String, dynamic>).map(
        (k, v) => MapEntry(k, LastPosition.fromJson(v as Map<String, dynamic>)),
      );
      state = map;
    } catch (_) {}
  }

  Future<void> update({
    required String novelSlug,
    required int chapter,
    required int paragraph,
    required String preview,
    String chapterTitle = '',
  }) async {
    final truncated =
        preview.length > 200 ? '${preview.substring(0, 200)}…' : preview;
    final entry = LastPosition(
      chapter: chapter,
      paragraph: paragraph,
      preview: truncated,
      updatedAt: DateTime.now(),
      chapterTitle: chapterTitle,
    );
    state = {...state, novelSlug: entry};
    await Storage.setString(
      _storageKey,
      jsonEncode(state.map((k, v) => MapEntry(k, v.toJson()))),
    );
  }
}

final lastPositionProvider =
    StateNotifierProvider<LastPositionNotifier, Map<String, LastPosition>>(
  (_) => LastPositionNotifier(),
);
