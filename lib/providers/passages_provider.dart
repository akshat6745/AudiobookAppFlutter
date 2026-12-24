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

  /// Only the answer to the newest [refresh] counts.
  int _refresh = 0;

  Future<void> refresh() async {
    final id = ++_refresh;
    bool current() => mounted && id == _refresh;
    try {
      final list = await _api.list(_slug);
      if (current()) state = AsyncValue.data(list);
    } catch (e, st) {
      if (current()) state = AsyncValue.error(e, st);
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
    // The others aren't known: this one alone would look like all of them.
    if (!state.hasValue) return refresh();
    _add(saved);
  }

  void _add(SavedPassage p) {
    final rest = (state.valueOrNull ?? const <SavedPassage>[]).where((q) =>
        q.id != p.id &&
        !(q.chapterNumber == p.chapterNumber &&
            q.paragraphIndex == p.paragraphIndex));
    state = AsyncValue.data([...rest, p]
      ..sort((a, b) => a.chapterNumber != b.chapterNumber
          ? a.chapterNumber.compareTo(b.chapterNumber)
          : a.paragraphIndex.compareTo(b.paragraphIndex)));
  }

  /// Deletes on the server even if the list on screen was closed meanwhile.
  Future<void> remove(String id) async {
    SavedPassage? removed;
    if (mounted && state.hasValue) {
      final rest = <SavedPassage>[];
      for (final p in state.requireValue) {
        p.id == id ? removed = p : rest.add(p);
      }
      state = AsyncValue.data(rest);
    }
    try {
      await _api.delete(id);
    } catch (_) {
      if (mounted && removed != null) _add(removed); // put it back
      rethrow;
    }
  }
}

final passagesProvider = StateNotifierProvider.autoDispose.family<
    PassagesNotifier, AsyncValue<List<SavedPassage>>, String>((ref, slug) {
  ref.watch(authProvider).user; // refetch on account switch
  return PassagesNotifier(slug);
});
