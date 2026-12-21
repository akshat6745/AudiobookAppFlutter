import 'package:audiobook_app/lumen/aura_field.dart';
import 'package:audiobook_app/lumen/constellation.dart';
import 'package:audiobook_app/lumen/disintegrate.dart';
import 'package:audiobook_app/lumen/flip_card.dart';
import 'package:audiobook_app/lumen/fly_through.dart';
import 'package:audiobook_app/lumen/glass.dart';
import 'package:audiobook_app/lumen/hyperspace.dart';
import 'package:audiobook_app/lumen/liquid_reveal.dart';
import 'package:audiobook_app/lumen/press_tilt.dart';
import 'package:audiobook_app/lumen/liquid_fill.dart';
import 'package:audiobook_app/lumen/login_intro.dart';
import 'package:audiobook_app/lumen/lumen_chapter_tile.dart';
import 'package:audiobook_app/lumen/lumen_settings.dart';
import 'package:audiobook_app/lumen/lumen_tokens.dart';
import 'package:audiobook_app/lumen/playback_pulse.dart';
import 'package:audiobook_app/providers/audio_providers.dart';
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
  _effectTests();

  testWidgets('a stop between paragraphs is not a pause; a real pause is',
      (t) async {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    c.listen(steadyNarratingProvider, (_, _) {});
    final audio = c.read(audioStateProvider.notifier);
    audio.setIsPlaying(true);
    await t.pump();
    expect(c.read(steadyNarratingProvider), isTrue);
    // Next paragraph: stopped for 150 ms, then playing again.
    audio.setIsPlaying(false);
    await t.pump(const Duration(milliseconds: 150));
    expect(c.read(steadyNarratingProvider), isTrue);
    audio.setIsPlaying(true);
    await t.pump(const Duration(seconds: 2));
    expect(c.read(steadyNarratingProvider), isTrue);
    // A real pause settles to off.
    audio.setIsPlaying(false);
    await t.pump(const Duration(seconds: 1));
    expect(c.read(steadyNarratingProvider), isFalse);
    // A tap shows at once.
    c.read(steadyNarratingProvider.notifier).now(true);
    expect(c.read(steadyNarratingProvider), isTrue);
  });

  testWidgets('a spring back to 0 ends dismissed (player layer closes)', (t) async {
    final c = AnimationController(vsync: const TestVSync(), value: 1);
    final seen = <AnimationStatus>[];
    c.addStatusListener(seen.add);
    LumenMotion.run(c, 0, LumenSpring.morph);
    for (var i = 0; i < 60; i++) {
      await t.pump(const Duration(milliseconds: 50));
      c.value; // keep reading
    }
    expect(c.value, closeTo(0, 0.001));
    expect(c.status, AnimationStatus.dismissed);
    c.dispose();
  });
  for (final tier in LumenTierChoice.values) {
    testWidgets('Lumen surfaces build on ${tier.name}', (t) async {
      final semantics = t.ensureSemantics();
      var played = 0;
      var opened = 0;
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
              onOpen: () => opened++,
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
      expect((opened, played), (1, 0));
      await t.tap(find.byTooltip('Play chapter 3'));
      expect((opened, played), (1, 1));
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      semantics.dispose();
    });
  }
}

void _effectTests() {
  for (final tier in LumenTierChoice.values) {
    testWidgets('PressTilt: one tap opens on ${tier.name}', (t) async {
      var taps = 0;
      await t.pumpWidget(_app(
        Center(
          child: PressTilt(
            child: GestureDetector(
              key: const Key('tile'),
              behavior: HitTestBehavior.opaque,
              onTap: () => taps++,
              child: const SizedBox(width: 100, height: 150),
            ),
          ),
        ),
        tier: tier,
      ));
      await t.pump();
      // A real finger stays down for a few frames before lifting.
      final g = await t.startGesture(t.getCenter(find.byKey(const Key('tile'))));
      await t.pump(const Duration(milliseconds: 16));
      await t.pump(const Duration(milliseconds: 16));
      await t.pump(const Duration(milliseconds: 16));
      await g.up();
      await t.pump(const Duration(milliseconds: 50));
      expect(taps, 1);
    });

    testWidgets('Lumen effects run on ${tier.name}', (t) async {
      var flipped = false;
      late StateSetter set;
      await t.pumpWidget(_app(
        StatefulBuilder(builder: (context, setState) {
          set = setState;
          return ListView(children: [
            const LiquidRevealText('Library', style: TextStyle(fontSize: 40)),
            FlipCard(
                flipped: flipped,
                front: const Text('front'),
                back: const Text('back')),
            for (var i = 0; i < 30; i++)
              FlyThrough(
                child: PressTilt(
                  child: Disintegrate(
                    id: 'row$i',
                    child: SizedBox(height: 60, child: Text('row $i')),
                  ),
                ),
              ),
          ]);
        }),
        tier: tier,
      ));
      await t.pump();
      set(() => flipped = true);
      await t.pump();
      await t.pump(const Duration(seconds: 2));
      expect(find.text('back'), findsOneWidget);
      expect(find.text('front'), findsNothing);
      await t.drag(find.byType(ListView), const Offset(0, -300));
      await t.pump(const Duration(milliseconds: 300));
      await t.tap(find.text('row 8'));
      await t.pump(const Duration(milliseconds: 400));
      // Dust: toImage needs real async time, the animation fake time.
      var done = false;
      Disintegrate.dissolve(['row8']).then((_) => done = true);
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      for (var i = 0; i < 20; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(done, isTrue);
      expect(find.text('row 8', skipOffstage: false).hitTestable(), findsNothing);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    });
  }

  testWidgets('hyperspace transition pushes and pops', (t) async {
    await t.pumpWidget(ProviderScope(
      child: MaterialApp(
        theme: ThemeData(
            pageTransitionsTheme: const PageTransitionsTheme(builders: {
          TargetPlatform.android: HyperspacePageTransitionsBuilder(),
        })),
        home: Builder(
          builder: (c) => TextButton(
            onPressed: () => Navigator.of(c).push(MaterialPageRoute<void>(
                builder: (_) => const Scaffold(body: Text('page two')))),
            child: const Text('go'),
          ),
        ),
      ),
    ));
    await t.tap(find.text('go'));
    await t.pumpAndSettle();
    expect(find.text('page two'), findsOneWidget);
    Navigator.of(t.element(find.text('page two'))).pop();
    await t.pumpAndSettle();
    expect(find.text('go'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
