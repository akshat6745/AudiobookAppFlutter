import 'package:audiobook_app/lumen/aura_palette.dart';
import 'package:audiobook_app/lumen/lumen_settings.dart';
import 'package:audiobook_app/providers/ai_providers.dart';
import 'package:audiobook_app/providers/auth_providers.dart';
import 'package:audiobook_app/providers/library_provider.dart';
import 'package:audiobook_app/providers/progress_providers.dart';
import 'package:audiobook_app/router.dart';
import 'package:audiobook_app/screens/novel_list_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  // A link, or Android restoring the app, brings the path but not the book.
  for (final path in ['/reader', '/chapters']) {
    testWidgets('$path without a book opens the library', (t) async {
      late GoRouter router;
      var made = false;
      await t.pumpWidget(ProviderScope(
        overrides: [
          authProvider.overrideWith((_) => AuthNotifier(initialUser: 'ann')),
          progressProvider.overrideWith((_) => ProgressNotifier(null)),
          libraryNovelsProvider.overrideWith((_) async => const []),
          lumenSettingsProvider
              .overrideWith((_) => LumenSettingsNotifier(load: false)),
          auraForSlugProvider.overrideWith((_, _) async => AuraColors.fallback),
          recapProvider.overrideWith((_, _) async => null),
          aiFeaturesProvider.overrideWith((_) async => const <String>{}),
        ],
        child: Consumer(builder: (_, ref, _) {
          if (!made) router = appRouter(ref);
          made = true;
          return MaterialApp.router(routerConfig: router);
        }),
      ));
      await t.pumpAndSettle();
      router.go(path);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.byType(ErrorWidget), findsNothing);
      expect(find.byType(NovelListScreen), findsOneWidget);
      expect(router.state.matchedLocation, '/novels');
      router.dispose();
    });
  }
}
