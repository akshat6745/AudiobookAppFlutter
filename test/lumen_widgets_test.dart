import 'package:audiobook_app/lumen/aura_field.dart';
import 'package:audiobook_app/lumen/constellation.dart';
import 'package:audiobook_app/lumen/glass.dart';
import 'package:audiobook_app/lumen/liquid_fill.dart';
import 'package:audiobook_app/lumen/login_intro.dart';
import 'package:audiobook_app/lumen/lumen_chapter_tile.dart';
import 'package:audiobook_app/lumen/lumen_settings.dart';
import 'package:audiobook_app/models/chapter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// Smoke tests: every Lumen surface that doesn't need the audio handler
/// builds, animates and goes idle without exceptions, on each tier.
Widget _app(Widget child, {LumenTierChoice tier = LumenTierChoice.full}) {
  return ProviderScope(
    overrides: [
      lumenSettingsProvider.overrideWith((_) => LumenSettingsNotifier(load: false)
        ..state = LumenSettings(enabled: true, tier: tier, tilt: false)),
      finishedBooksProvider.overrideWithValue(3),
    ],
    child: MaterialApp(home: Scaffold(body: child)),
  );
}

void main() {
  for (final tier in LumenTierChoice.values) {
    testWidgets('Lumen surfaces build on ${tier.name}', (t) async {
      final semantics = t.ensureSemantics();
      var played = 0;
      await t.pumpWidget(_app(
        Stack(children: [
          const LumenAuraField(),
          ListView(children: [
            const ConstellationAvatar(initial: 'A'),
            const LumenGlass(child: Text('glass')),
            LiquidFill(fill: 0.4, flowing: true, child: const SizedBox(height: 60)),
            LumenChapterTile(
              chapter: Chapter(chapterNumber: 3, chapterTitle: 'The Storm'),
              isLastRead: true,
              isRead: false,
              downloaded: true,
              downloading: false,
              onPlay: () => played++,
              onDownload: () {},
            ),
            const SizedBox(height: 300, child: LumenLoginIntro(child: Text('card'))),
          ]),
        ]),
        tier: tier,
      ));
      // Let intros, pulses and the aura's idle timeout run out.
      for (var i = 0; i < 40; i++) {
        await t.pump(const Duration(milliseconds: 500));
      }
      expect(find.text('card'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('3 books finished')), findsOneWidget);
      await t.tap(find.text('The Storm'));
      expect(played, 1);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      semantics.dispose();
    });
  }
}
