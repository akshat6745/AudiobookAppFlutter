import 'dart:async';
import 'dart:math' as math;

import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/audio_providers.dart';
import '../providers/playback_coordinator.dart';
import '../providers/sleep_timer_provider.dart';
import '../router.dart';
import '../services/tts/kokoro_voices.dart';
import '../widgets/now_playing_modal.dart';
import '../widgets/story_sheet.dart';
import 'aura_palette.dart';
import 'chapter_names.dart';
import 'lumen_backdrop.dart';
import 'lumen_dock.dart';
import 'lumen_fx.dart';
import 'lumen_settings.dart';
import 'lumen_tokens.dart';
import 'playback_pulse.dart';
import 'spoken_text.dart';
import 'voice_line.dart';

/// Full player: the cover, where you are, the voice line, one big play
/// button and four options.
class LumenPlayer extends ConsumerWidget {
  const LumenPlayer({
    super.key,
    required this.onClose,
    required this.onDragUpdate,
    required this.onDragEnd,
  });
  final VoidCallback onClose;
  final GestureDragUpdateCallback onDragUpdate;
  final GestureDragEndCallback onDragEnd;

  static const _speeds = [1.0, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0, 0.75];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final novel = ref.watch(audioStateProvider.select((s) => s.novel));
    final chapter = ref.watch(audioStateProvider.select((s) => s.chapter));
    final speed = ref.watch(audioStateProvider.select((s) => s.playbackSpeed));
    final steady = ref.watch(steadyNarratingProvider);
    final voice = ref.watch(narratorVoiceProvider);
    final coord = ref.read(playbackCoordinatorProvider);
    final accent = ref.watch(currentAccentProvider);
    final name = chapter == null ? null : ChapterName.of(chapter);

    void haptic(VoidCallback h) {
      if (ref.read(lumenSettingsProvider).haptics) h();
    }

    return Material(
      type: MaterialType.transparency,
      child: SafeArea(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onVerticalDragUpdate: onDragUpdate,
          onVerticalDragEnd: onDragEnd,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 4,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    IconButton(
                      tooltip: 'Close player',
                      onPressed: onClose,
                      icon: const Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: 30,
                      ),
                    ),
                    if (novel != null)
                      StoryButton(
                        novel: novel,
                        onPressed: () =>
                            _leaveFor((nav) => showStorySheet(nav, novel)),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: LayoutBuilder(
                  builder: (_, box) => SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(horizontal: 22),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minHeight: box.maxHeight),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          if (novel != null)
                            // Steps back a little while paused.
                            AnimatedScale(
                              scale: steady || lumenReduced(context) ? 1 : 0.93,
                              duration: const Duration(milliseconds: 320),
                              curve: Curves.easeOutCubic,
                              child: LumenCover(
                                slug: novel.slug,
                                title: novel.title,
                                radius: 18,
                                // Shrinks on short screens so the controls
                                // always fit.
                                width: math.min(
                                  200,
                                  math.max(
                                    84,
                                    (box.maxHeight -
                                            445 -
                                            SpokenText.heightOf(context)) /
                                        1.5,
                                  ),
                                ),
                              ),
                            ),
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(
                                  novel?.title ?? '',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: LumenText.book.copyWith(fontSize: 26),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  name == null
                                      ? ''
                                      : name.name == name.short
                                      ? name.short
                                      : '${name.short} · ${name.title}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 15,
                                    color: LumenColors.text,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          SpokenText(onTap: () => _readAlong(ref)),
                          const SizedBox(height: 8),
                          const VoiceLine(),
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                IconButton(
                                  tooltip: 'Previous paragraph',
                                  iconSize: 34,
                                  padding: const EdgeInsets.all(10),
                                  color: LumenColors.ink,
                                  onPressed: coord.playPrevious,
                                  icon: const Icon(Icons.skip_previous_rounded),
                                ),
                                const SizedBox(width: 28),
                                IconButton.filled(
                                  tooltip: steady ? 'Pause' : 'Play',
                                  iconSize: 38,
                                  style: IconButton.styleFrom(
                                    fixedSize: const Size.square(76),
                                    backgroundColor: accent,
                                    foregroundColor: LumenColors.base,
                                    // Round when paused, squarer when playing.
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(
                                        steady ? 26 : 38,
                                      ),
                                    ),
                                  ),
                                  onPressed: () {
                                    haptic(LumenHaptics.land);
                                    lumenToggle(ref);
                                  },
                                  icon: Icon(
                                    steady
                                        ? Icons.pause_rounded
                                        : Icons.play_arrow_rounded,
                                  ),
                                ),
                                const SizedBox(width: 28),
                                IconButton(
                                  tooltip: 'Next paragraph',
                                  iconSize: 34,
                                  padding: const EdgeInsets.all(10),
                                  color: LumenColors.ink,
                                  onPressed: coord.playNext,
                                  icon: const Icon(Icons.skip_next_rounded),
                                ),
                              ],
                            ),
                          ),
                          _Options(
                            children: [
                              _Option(
                                icon: Icons.speed_rounded,
                                value: speedLabel(speed),
                                label: 'Speed',
                                onTap: () {
                                  haptic(LumenHaptics.tick);
                                  final i = _speeds.indexWhere(
                                    (v) => (v - speed).abs() < 0.01,
                                  );
                                  coord.setSpeed(
                                    _speeds[(i + 1) % _speeds.length],
                                  );
                                },
                              ),
                              _SleepOption(
                                onTap: () {
                                  haptic(LumenHaptics.tick);
                                  cycleSleepTimer(ref);
                                },
                              ),
                              _Option(
                                icon: Icons.graphic_eq_rounded,
                                value: voiceLabel(voice),
                                label: 'Voice',
                                onTap: () => _leaveFor(showVoicesSheet),
                              ),
                              _Option(
                                icon: Icons.menu_book_rounded,
                                value: 'Follow',
                                label: 'Text',
                                onTap: () => _readAlong(ref),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Closes the player, then opens a sheet on the app underneath (the player
  /// sits above the Navigator).
  void _leaveFor(void Function(BuildContext nav) open) {
    onClose();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final nav = LumenNav.navContext;
      if (nav != null && nav.mounted) open(nav);
    });
  }

  void _readAlong(WidgetRef ref) {
    final s = ref.read(audioStateProvider);
    final novel = s.novel;
    final chapter = s.chapter;
    if (novel == null || chapter == null) return;
    final args = ReaderArgs(
      novel: novel,
      chapter: chapter,
      startParagraph: s.currentIndex,
    );
    final router = LumenNav.router;
    if (router == null) return;
    final onReader = LumenNav.path == '/reader';
    onClose();
    // Let the player start closing first, then navigate.
    unawaited(
      Future.delayed(const Duration(milliseconds: 120), () {
        onReader
            ? router.pushReplacement('/reader', extra: args)
            : router.push('/reader', extra: args);
      }),
    );
  }
}

/// Follows the countdown by itself, so the rest of the player doesn't rebuild.
class _SleepOption extends ConsumerStatefulWidget {
  const _SleepOption({required this.onTap});
  final VoidCallback onTap;

  @override
  ConsumerState<_SleepOption> createState() => _SleepOptionState();
}

class _SleepOptionState extends ConsumerState<_SleepOption> {
  Timer? _tick;

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(sleepTimerProvider);
    if (st.mode == SleepTimerMode.duration) {
      _tick ??= Timer.periodic(
        const Duration(seconds: 10),
        (_) => setState(() {}),
      );
    } else {
      _tick?.cancel();
      _tick = null;
    }
    return _Option(
      icon: Icons.bedtime_outlined,
      value: sleepLabel(st),
      label: 'Sleep',
      on: st.isActive,
      onTap: widget.onTap,
    );
  }
}

/// Four across, or two by two when large text would cut them off.
class _Options extends StatelessWidget {
  const _Options({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      // "Ch. end", the longest value besides voice names, at 15 px; 16 is
      // the space around it.
      final needed = MediaQuery.textScalerOf(context).scale(54) + 16;
      final across = box.maxWidth / children.length >= needed ? 4 : 2;
      return Column(
        children: [
          for (final (i, row) in children.slices(across).indexed)
            Padding(
              padding: EdgeInsets.only(top: i == 0 ? 0 : 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: row,
              ),
            ),
        ],
      );
    },
  );
}

class _Option extends StatelessWidget {
  const _Option({
    required this.icon,
    required this.value,
    required this.label,
    required this.onTap,
    this.on = false,
  });
  final IconData icon;

  /// Lit while it is doing something (sleep timer running).
  final bool on;
  final String value;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Expanded(
    child: Semantics(
      button: true,
      label: '$label, $value',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Material(
          color: LumenColors.ink.withValues(alpha: on ? 0.18 : 0.07),
          borderRadius: BorderRadius.circular(LumenRadius.md),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
              child: Column(
                children: [
                  Icon(icon, size: 20, color: LumenColors.text),
                  const SizedBox(height: 6),
                  // A long voice name gets smaller, not cut off.
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      value,
                      maxLines: 1,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: LumenColors.ink,
                      ),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    label,
                    style: const TextStyle(
                      fontSize: 12,
                      color: LumenColors.muted,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// "1×", "1.25×".
String speedLabel(double v) {
  final s = v.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
  return '$s×';
}

/// "Michael", or the name inside an online id ("en-US-AriaNeural" → "Aria").
String voiceLabel(String id) =>
    KokoroVoices.byId(id)?.name ??
    id
        .split('-')
        .last
        .replaceFirst(RegExp(r'(Multilingual)?(Expressive)?Neural$'), '');

const _sleepCycle = <Duration?>[
  Duration(minutes: 15),
  Duration(minutes: 30),
  Duration(minutes: 45),
  Duration(minutes: 60),
  null, // end of chapter
];

/// Off → 15 → 30 → 45 → 60 min → end of chapter → off.
void cycleSleepTimer(WidgetRef ref) {
  final timer = ref.read(sleepTimerProvider.notifier);
  final st = ref.read(sleepTimerProvider);
  var at = -1;
  if (st.mode == SleepTimerMode.endOfChapter) {
    at = _sleepCycle.length - 1;
  } else if (st.mode == SleepTimerMode.duration) {
    final left = st.remaining()?.inMinutes ?? 0;
    at = _sleepCycle.indexWhere((d) => d != null && d.inMinutes >= left);
  }
  final next = at + 1;
  if (next >= _sleepCycle.length) return timer.cancel();
  final d = _sleepCycle[next];
  d == null ? timer.setEndOfChapter() : timer.setDuration(d);
}

String sleepLabel(SleepTimerState st) => switch (st.mode) {
  SleepTimerMode.off => 'Off',
  SleepTimerMode.endOfChapter => 'Ch. end',
  SleepTimerMode.duration =>
    '${((st.remaining()?.inSeconds ?? 0) / 60).ceil()} min',
};
