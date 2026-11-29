import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/storage.dart';

class BookVoices {
  final String narrator;
  final String dialogue;
  const BookVoices(this.narrator, this.dialogue);

  Map<String, dynamic> toJson() => {'n': narrator, 'd': dialogue};
  factory BookVoices.fromJson(Map<String, dynamic> j) =>
      BookVoices(j['n'] as String, j['d'] as String);
}

/// Narrator + dialogue voice remembered per novel ("voice casting"), so a
/// grimdark fantasy and a romance don't share a narrator. A preference, not
/// progress, so it lives on the device.
class BookVoicesNotifier extends StateNotifier<Map<String, BookVoices>> {
  BookVoicesNotifier() : super(const {}) {
    ready = _load();
  }

  late final Future<void> ready;

  Future<void> _load() async {
    final raw = await Storage.getString(StorageKeys.bookVoices);
    if (raw == null || !mounted) return;
    try {
      state = (jsonDecode(raw) as Map<String, dynamic>).map(
          (k, v) => MapEntry(k, BookVoices.fromJson(v as Map<String, dynamic>)));
    } catch (_) {}
  }

  Future<void> remember(String slug, String narrator, String dialogue) async {
    final current = state[slug];
    if (current?.narrator == narrator && current?.dialogue == dialogue) return;
    state = {...state, slug: BookVoices(narrator, dialogue)};
    await Storage.setString(StorageKeys.bookVoices,
        jsonEncode(state.map((k, v) => MapEntry(k, v.toJson()))));
  }
}

final bookVoicesProvider =
    StateNotifierProvider<BookVoicesNotifier, Map<String, BookVoices>>(
        (_) => BookVoicesNotifier());
