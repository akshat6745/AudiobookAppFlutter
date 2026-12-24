import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/novel.dart';
import '../services/ai_api.dart';
import 'auth_providers.dart';
import 'progress_providers.dart';

/// How long since the last listen before "Previously…" is offered.
const recapGap = Duration(hours: 24);

/// Swappable in tests.
final aiApiProvider = Provider<AiApi>((_) => aiApi);

/// The server's last-listen time for each book as first seen in this
/// foreground session. Playing refreshes progress, so without this memo the
/// gap would vanish the moment the listener presses play and the full
/// player could never offer the recap. Cleared when the app returns to the
/// foreground (main.dart) so a long-lived process doesn't keep an old gap.
final recapSessionStampsProvider = Provider<Map<String, DateTime>>((ref) {
  ref.watch(authProvider.select((s) => s.user)); // each account its own
  return <String, DateTime>{};
});

/// Books whose recap was played (or dismissed) this session.
final recapPlayedProvider = StateProvider<Set<String>>((ref) {
  ref.watch(authProvider.select((s) => s.user)); // each account its own
  return const {};
});

/// Pure rule, for tests: offer the recap after a gap of [recapGap].
bool recapDue(DateTime? lastListen, DateTime now) =>
    lastListen != null && now.difference(lastListen) > recapGap;

/// Whether to offer the recap for [slug] (before checking the server has one).
final recapDueProvider = Provider.family<bool, String>((ref, slug) {
  if (ref.watch(recapPlayedProvider).contains(slug)) return false;
  final at = ref.watch(progressProvider.select((m) => m[slug]?.updatedAt));
  final stamps = ref.watch(recapSessionStampsProvider);
  if (at != null) stamps.putIfAbsent(slug, () => at);
  return recapDue(stamps[slug], DateTime.now());
});

/// The recap for [slug], fetched only when it is due. Null = show nothing.
final recapProvider = FutureProvider.autoDispose.family<Recap?, String>((
  ref,
  slug,
) async {
  if (!ref.watch(recapDueProvider(slug))) return null;
  return ref.read(aiApiProvider).getRecap(slug);
});

/// What the server offers the signed-in account, with today's free questions.
/// Asked again when the app returns to the foreground, on pull-to-refresh and
/// after each question; a failed refresh keeps the last answer.
final aiStatusProvider = FutureProvider<AiStatus>((ref) {
  ref.watch(authProvider.select((s) => s.user));
  return ref.read(aiApiProvider).getStatus();
});

/// AI features the server offers; nothing while unknown or offline.
final aiFeaturesProvider = FutureProvider<Set<String>>((ref) async {
  // As text, so a new question count alone doesn't refetch the characters.
  final names = await ref.watch(
    aiStatusProvider.selectAsync((s) => (s.features.toList()..sort()).join(',')),
  );
  return names.isEmpty ? const {} : names.split(',').toSet();
});

/// Analysis progress per book id.
final aiAnalysisProvider = FutureProvider<Map<String, BookAnalysis>>((
  ref,
) async {
  final features = await ref.watch(aiFeaturesProvider.future);
  return features.contains('recap')
      ? ref.read(aiApiProvider).getAnalysis()
      : const {};
});

/// "Recaps and characters ready" for a book, or null.
String? bookAnalysisLabel(WidgetRef ref, Novel novel) {
  final all = ref.watch(aiAnalysisProvider).valueOrNull;
  return (all?[novel.id] ?? all?[novel.slug])?.label(novel.chapterCount);
}

/// Characters met before the listener's chapter. Refetched when the saved
/// chapter changes (the server limits it by that chapter).
final castProvider = FutureProvider.autoDispose
    .family<List<CastMember>?, String>((ref, slug) async {
      final features = await ref.watch(aiFeaturesProvider.future);
      if (!features.contains('recap')) return null;
      ref.watch(progressProvider.select((m) => m[slug]?.chapter));
      return ref.read(aiApiProvider).getCast(slug);
    });

/// "Ask the book" conversation per book, kept while the app runs so closing
/// the sheet doesn't lose it.
class AskNotifier extends StateNotifier<List<AskTurn>> {
  AskNotifier(this._ref, this._slug) : super(const []);
  final Ref _ref;
  final String _slug;

  bool get busy => state.isNotEmpty && state.last.pending;

  Future<void> send(String question) async {
    final q = question.trim();
    if (q.isEmpty || busy) return;
    final spoilers = _ref.read(askSpoilersProvider(_slug));
    final history = state
        .where((t) => t.answer != null && (spoilers || !t.spoilers))
        .toList();
    final recent = history.length > 3
        ? history.sublist(history.length - 3)
        : history;
    state = [...state, AskTurn(q, spoilers: spoilers)];
    AskTurn done;
    try {
      done = await _ref
          .read(aiApiProvider)
          .ask(_slug, q, recent, spoilers: spoilers);
    } on AskError catch (e) {
      done = AskTurn(q, error: e.message, spoilers: spoilers);
    } catch (_) {
      // Whatever went wrong, the question must not wait for ever.
      done = AskTurn(q, error: "Couldn't get an answer.", spoilers: spoilers);
    }
    if (!mounted) return;
    state = [...state.sublist(0, state.length - 1), done];
    _ref.invalidate(aiStatusProvider); // the server counts the questions
  }

  /// Asks the last question again after it failed.
  Future<void> retry() async {
    if (state.isEmpty || state.last.error == null) return;
    final q = state.last.question;
    state = state.sublist(0, state.length - 1);
    await send(q);
  }
}

/// "Allow spoilers" for a book's Ask: off until the listener turns it on.
final askSpoilersProvider = StateProvider.family<bool, String>(
  (ref, slug) {
    ref.watch(authProvider.select((s) => s.user)); // each account its own
    return false;
  },
);

final askProvider =
    StateNotifierProvider.family<AskNotifier, List<AskTurn>, String>(
      (ref, slug) {
        ref.watch(authProvider.select((s) => s.user)); // each account its own
        return AskNotifier(ref, slug);
      },
    );
