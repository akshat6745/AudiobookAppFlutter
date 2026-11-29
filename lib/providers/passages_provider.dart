import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/saved_passage.dart';
import '../services/passages_api.dart';
import 'auth_providers.dart';

/// Saved passages for one novel, fetched from the server (the only store).
class PassagesNotifier extends StateNotifier<AsyncValue<List<SavedPassage>>> {
  PassagesNotifier(this._slug, {PassagesApi? api})
      : _api = api ?? passagesApi,
        super(const AsyncValue.loading()) {
    refresh();
  }

  final String _slug;
  final PassagesApi _api;

  Future<void> refresh() async {
    try {
      final list = await _api.list(_slug);
      if (mounted) state = AsyncValue.data(list);
    } catch (e, st) {
      if (mounted) state = AsyncValue.error(e, st);
    }
  }

  bool isSaved(int chapter, int readerIndex) =>
      (state.valueOrNull ?? const []).any(
          (p) => p.chapterNumber == chapter && p.readerIndex == readerIndex);

  /// [readerIndex] is the reader's index (title line is 0). Throws on
  /// failure so the caller can tell the user.
  Future<void> save(int chapter, int readerIndex, String text) async {
    final saved = await _api.save(
      novelSlug: _slug,
      chapterNumber: chapter,
      paragraphIndex: readerIndex - 1,
      text: text,
    );
    if (!mounted) return;
    final rest = (state.valueOrNull ?? const <SavedPassage>[])
        .where((p) => p.id != saved.id &&
            !(p.chapterNumber == saved.chapterNumber &&
                p.paragraphIndex == saved.paragraphIndex))
        .toList();
    state = AsyncValue.data([...rest, saved]
      ..sort((a, b) => a.chapterNumber != b.chapterNumber
          ? a.chapterNumber.compareTo(b.chapterNumber)
          : a.paragraphIndex.compareTo(b.paragraphIndex)));
  }

  Future<void> remove(String id) async {
    final before = state.valueOrNull ?? const <SavedPassage>[];
    state = AsyncValue.data(before.where((p) => p.id != id).toList());
    try {
      await _api.delete(id);
    } catch (_) {
      if (mounted) state = AsyncValue.data(before); // put it back
      rethrow;
    }
  }
}

final passagesProvider = StateNotifierProvider.autoDispose.family<
    PassagesNotifier, AsyncValue<List<SavedPassage>>, String>((ref, slug) {
  ref.watch(authProvider).user; // refetch on account switch
  return PassagesNotifier(slug);
});
