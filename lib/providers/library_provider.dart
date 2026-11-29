import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/novel.dart';
import '../services/novel_api.dart';
import 'auth_providers.dart';

/// The signed-in user's library. Shared by the Library tab and Downloads
/// (which needs real titles/covers instead of slugs). Refetches on sign-in
/// or out; the backend scopes the list to the access token.
final libraryNovelsProvider = FutureProvider<List<Novel>>((ref) {
  ref.watch(authProvider).user;
  return novelApi.getAllNovels();
});
