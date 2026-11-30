import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/ai_api.dart';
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
final recapSessionStampsProvider =
    Provider<Map<String, DateTime>>((_) => <String, DateTime>{});

/// Books whose recap was played (or dismissed) this session.
final recapPlayedProvider = StateProvider<Set<String>>((_) => const {});

/// Pure rule, for tests: offer the recap after a gap of [recapGap].
bool recapDue(DateTime? lastListen, DateTime now) =>
    lastListen != null && now.difference(lastListen) > recapGap;

/// Whether to offer the recap for [slug] (before checking the server has one).
final recapDueProvider = Provider.family<bool, String>((ref, slug) {
  if (ref.watch(recapPlayedProvider).contains(slug)) return false;
  final at = ref.watch(progressProvider.select((m) => m[slug]?.updatedAt));
  final stamps = ref.read(recapSessionStampsProvider);
  if (at != null) stamps.putIfAbsent(slug, () => at);
  return recapDue(stamps[slug], DateTime.now());
});

/// The recap for [slug], fetched only when it is due. Null = show nothing.
final recapProvider =
    FutureProvider.autoDispose.family<Recap?, String>((ref, slug) async {
  if (!ref.watch(recapDueProvider(slug))) return null;
  return ref.read(aiApiProvider).getRecap(slug);
});
