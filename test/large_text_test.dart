import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:audiobook_app/lumen/aura_palette.dart';
import 'package:audiobook_app/lumen/lumen_player.dart';
import 'package:audiobook_app/lumen/lumen_root.dart';
import 'package:audiobook_app/lumen/lumen_settings.dart';
import 'package:audiobook_app/models/chapter.dart';
import 'package:audiobook_app/models/novel.dart';
import 'package:audiobook_app/providers/ai_providers.dart';
import 'package:audiobook_app/providers/audio_providers.dart';
import 'package:audiobook_app/providers/playback_coordinator.dart';
import 'package:audiobook_app/providers/sleep_timer_provider.dart';
import 'package:audiobook_app/screens/login_screen.dart';
import 'package:audiobook_app/screens/register_screen.dart';
import 'package:audiobook_app/services/audio_handler.dart';
import 'package:audiobook_app/theme/app_theme.dart';
import 'package:audiobook_app/widgets/now_playing_modal.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxdart/rxdart.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Handler extends Fake implements AudiobookHandler {
  @override
  final playbackState = BehaviorSubject.seeded(PlaybackState());
  @override
  int? get loadedIndex => null;
  @override
  Duration get position => Duration.zero;
  @override
  Duration? get duration => null;
  @override
  String? get currentAudioUri => null;
  @override
  Duration get filePosition => Duration.zero;
}

class _Coordinator extends Fake implements PlaybackCoordinator {
  @override
  bool get isPlayingRecap => false;
}

/// The letters of a real phone: the test font's are all square, so nearly
/// everything would look cut off.
Future<void> _loadRoboto() async {
  final dir = '${Platform.environment['FLUTTER_ROOT']}'
      '/bin/cache/artifacts/material_fonts';
  final font = FontLoader('Roboto');
  for (final w in ['Regular', 'Medium', 'Bold']) {
    final bytes = File('$dir/Roboto-$w.ttf').readAsBytesSync();
    font.addFont(Future.value(ByteData.sublistView(bytes)));
  }
  await font.load();
}

const _novel = Novel(
  id: '1',
  title: 'Wuthering Heights',
  author: 'Emily Bronte',
  chapterCount: 34,
  source: NovelSource.cloudflareD1,
  slug: 'wh',
  description: null,
  isPublic: true,
);

/// Pumps [child] on a phone [width] wide at [scale] text size.
Future<ProviderContainer> _show(WidgetTester t, Widget child,
    {required double width,
    required double scale,
    required bool lumen,
    bool roboto = true}) async {
  t.view.physicalSize = Size(width, 800);
  t.view.devicePixelRatio = 1;
  t.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(t.view.reset);
  addTearDown(t.platformDispatcher.clearAllTestValues);
  final c = ProviderContainer(overrides: [
    audioHandlerProvider.overrideWithValue(_Handler()),
    playbackCoordinatorProvider.overrideWithValue(_Coordinator()),
    lumenSettingsProvider.overrideWith((_) => LumenSettingsNotifier(load: false)
      ..state = LumenSettings(enabled: lumen)),
    auraForSlugProvider.overrideWith((_, _) async => AuraColors.fallback),
    recapProvider.overrideWith((_, _) async => null),
    aiFeaturesProvider.overrideWith((_) async => const <String>{'ask'}),
  ]);
  addTearDown(c.dispose);
  c.read(audioStateProvider.notifier).loadChapter(
      novel: _novel,
      chapter: const Chapter(chapterNumber: 12, chapterTitle: 'Chapter 12'),
      content: [for (var i = 0; i < 200; i++) 'Paragraph number $i'],
      startIndex: 101);
  final theme = lumen ? buildLumenTheme() : buildTheme();
  await t.pumpWidget(UncontrolledProviderScope(
    container: c,
    child: MaterialApp(
      // Text without a font family falls back to the test font, which is
      // much wider: like the widest font a phone could have.
      theme: roboto
          ? theme.copyWith(
              textTheme: theme.textTheme.apply(fontFamily: 'Roboto'))
          : theme,
      home: Scaffold(body: child),
    ),
  ));
  await t.pump(const Duration(milliseconds: 500));
  return c;
}

Future<void> _close(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 6));
}

/// Texts on screen that end in "…" instead of being shown whole.
List<String> _cut(WidgetTester t, Finder texts) => [
      for (final e in texts.evaluate())
        if (e.renderObject case final RenderParagraph p
            when p.didExceedMaxLines ||
                p.getMaxIntrinsicWidth(double.infinity) > p.size.width + 0.5 &&
                    p.maxLines == 1)
          p.text.toPlainText(),
    ];

void main() {
  setUpAll(_loadRoboto);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final width in [360.0, 412.0]) {
    for (final scale in [1.0, 1.3, 2.0]) {
      testWidgets('Lumen player at $width, ${scale}x text: '
          'the four options are readable', (t) async {
        final c = await _show(
          t,
          LumenPlayer(onClose: () {}, onDragUpdate: (_) {}, onDragEnd: (_) {}),
          width: width,
          scale: scale,
          lumen: true,
        );
        // The longest values: "Ch. end" and a long voice name.
        c.read(sleepTimerProvider.notifier).setEndOfChapter();
        c.read(narratorVoiceProvider.notifier).state =
            'en-US-ChristopherNeural';
        await t.pump();
        expect(t.takeException(), isNull);
        for (final label in ['Speed', 'Sleep', 'Voice', 'Text']) {
          final texts = find.descendant(
              of: find.ancestor(
                  of: find.text(label), matching: find.byType(InkWell)),
              matching: find.byType(RichText));
          expect(texts, findsNWidgets(3)); // icon, value, label
          expect(_cut(t, texts), isEmpty);
        }
        await _close(t);
      });

      for (final (name, page) in [
        ('sign-in', const LoginScreen()),
        ('sign-up', const RegisterScreen()),
      ]) {
        testWidgets('$name at $width, ${scale}x text: '
            'nothing runs off the screen', (t) async {
          await _show(t, page, width: width, scale: scale, lumen: false);
          expect(t.takeException(), isNull);
          await _close(t);
        });
      }

      testWidgets('Lamplight player at $width, ${scale}x text in a wide font: '
          'nothing runs off the screen', (t) async {
        await _show(t, const NowPlayingModal(),
            width: width, scale: scale, lumen: false, roboto: false);
        expect(t.takeException(), isNull);
        await _close(t);
      });

      testWidgets('Lamplight player at $width, ${scale}x text: '
          'nothing runs off the screen', (t) async {
        await _show(t, const NowPlayingModal(),
            width: width, scale: scale, lumen: false);
        expect(t.takeException(), isNull);
        expect(_cut(t, find.text('Read along')), isEmpty);
        expect(t.getRect(find.text('Read along')).right,
            lessThanOrEqualTo(width));
        await _close(t);
      });
    }
  }
}
