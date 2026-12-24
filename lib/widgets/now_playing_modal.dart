import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../providers/audio_providers.dart';
import '../providers/playback_coordinator.dart';
import '../providers/sleep_timer_provider.dart';
import '../providers/tts_engine_provider.dart';
import '../providers/voice_preferences_provider.dart';
import '../services/tts/hindi_voices.dart';
import '../services/tts/kokoro_voices.dart';
import '../services/tts/remote_tts_engine.dart';
import '../services/tts/sherpa_engine.dart';
import '../router.dart';
import '../theme/app_theme.dart';
import 'book_cover.dart';
import 'online_voice_picker.dart';
import 'tts_mode_selector.dart';
import 'voice_picker.dart';
import 'recap_chip.dart';
import 'story_sheet.dart';

const _speeds = [0.75, 1.0, 1.25, 1.5, 1.75, 2.0];

/// Whether the *actually resolved* engine (not just the model-installed
/// check) is on-device Kokoro — this is what voice UI should branch on, so
/// it always matches what will really generate the audio.
bool _kokoroResolved(WidgetRef ref) =>
    ref.watch(activeTtsEngineProvider).valueOrNull is SherpaOnnxTtsEngine;

Future<void> showNowPlayingModal(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: false,
    backgroundColor: AppColors.surfaceDark,
    builder: (_) => const NowPlayingModal(),
  );
}

/// Just the voice settings (narrator, dialogue, Hindi, engine, presets),
/// for players that already show transport and speed (the Lumen player).
/// Uses the theme's sheet colour, so it matches whichever look is on.
Future<void> showVoicesSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => DraggableScrollableSheet(
      initialChildSize: 0.72,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      expand: false,
      builder: (_, controller) => SingleChildScrollView(
        controller: controller,
        padding: const EdgeInsets.fromLTRB(
            AppSpace.gutter, AppSpace.md, AppSpace.gutter, AppSpace.xxl),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Voices & narration',
                style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 4),
            const _VoicesSubtitle(),
            const SizedBox(height: AppSpace.lg),
            const _PresetsRow(),
            const _SectionLabel(label: 'Voice generation'),
            const SizedBox(height: AppSpace.sm),
            const TtsModeSelector(),
            const SizedBox(height: 6),
            const _EngineStatusBanner(),
            const SizedBox(height: 20),
            const _SectionLabel(label: 'Narrator voice'),
            const SizedBox(height: AppSpace.sm),
            const _VoiceChips(role: _VoiceRole.narrator),
            const SizedBox(height: 20),
            const _SectionLabel(label: 'Dialogue voice'),
            const SizedBox(height: AppSpace.sm),
            const _VoiceChips(role: _VoiceRole.dialogue),
            const SizedBox(height: 20),
            const _SectionLabel(label: 'Hindi voice'),
            const SizedBox(height: AppSpace.sm),
            const _HindiVoiceChips(),
          ],
        ),
      ),
    ),
  );
}

/// Full player. Hierarchy: what you're listening to → where you are in the
/// chapter → transport → speed / sleep / read-along. Voice & engine settings
/// are still here but collapsed — they're set once, not every session.
class NowPlayingModal extends ConsumerWidget {
  const NowPlayingModal({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return DraggableScrollableSheet(
      initialChildSize: 0.9,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      expand: false,
      builder: (_, controller) => SingleChildScrollView(
        controller: controller,
        padding: const EdgeInsets.fromLTRB(
            AppSpace.gutter, AppSpace.md, AppSpace.gutter, AppSpace.xxl),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(bottom: AppSpace.xl),
                decoration: BoxDecoration(
                  color: AppColors.outline,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const _Header(),
            const SizedBox(height: AppSpace.xl),
            const _ParagraphCard(),
            const SizedBox(height: AppSpace.lg),
            const _ChapterProgress(),
            const SizedBox(height: AppSpace.md),
            const _TransportRow(),
            const SizedBox(height: AppSpace.lg),
            const _QuickActions(),
            const SizedBox(height: AppSpace.xl),
            const _SectionLabel(label: 'Playback speed'),
            const SizedBox(height: AppSpace.sm),
            const _SpeedChips(),
            const SizedBox(height: AppSpace.lg),
            Theme(
              // ExpansionTile draws dividers by default; we want it flush.
              data: Theme.of(context)
                  .copyWith(dividerColor: Colors.transparent),
              child: const ExpansionTile(
                tilePadding: EdgeInsets.zero,
                childrenPadding: EdgeInsets.only(bottom: AppSpace.lg),
                expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
                leading: Icon(Icons.record_voice_over_outlined),
                title: Text('Voices & narration'),
                subtitle: _VoicesSubtitle(),
                children: [
                  _PresetsRow(),
                  _SectionLabel(label: 'Voice generation'),
                  SizedBox(height: AppSpace.sm),
                  TtsModeSelector(),
                  SizedBox(height: 6),
                  _EngineStatusBanner(),
                  SizedBox(height: 20),
                  _SectionLabel(label: 'Narrator voice'),
                  SizedBox(height: AppSpace.sm),
                  _VoiceChips(role: _VoiceRole.narrator),
                  SizedBox(height: 20),
                  _SectionLabel(label: 'Dialogue voice'),
                  SizedBox(height: AppSpace.sm),
                  _VoiceChips(role: _VoiceRole.dialogue),
                  SizedBox(height: 20),
                  _SectionLabel(label: 'Hindi voice'),
                  SizedBox(height: AppSpace.sm),
                  _HindiVoiceChips(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Tells the user voice picks stick to the book being played.
class _VoicesSubtitle extends ConsumerWidget {
  const _VoicesSubtitle();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final title = ref.watch(audioStateProvider.select((s) => s.novel?.title));
    return Text(
      title == null
          ? 'Narrator, dialogue, Hindi, online/offline'
          : 'Your picks are remembered for $title',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
    );
  }
}

class _Header extends ConsumerWidget {
  const _Header();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final novel = ref.watch(audioStateProvider.select((s) => s.novel));
    final chapter = ref.watch(audioStateProvider.select((s) => s.chapter));
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (novel != null)
          BookCover(slug: novel.slug, title: novel.title, width: 84),
        const SizedBox(width: AppSpace.lg),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                novel?.title ?? 'Now Playing',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 20, fontWeight: FontWeight.w600, height: 1.2),
              ),
              if (novel?.author != null) ...[
                const SizedBox(height: 2),
                Text(novel!.author!,
                    style: const TextStyle(
                        fontSize: 13, color: AppColors.textMuted)),
              ],
              const SizedBox(height: AppSpace.sm),
              Text(
                chapter == null
                    ? ''
                    : '${nowPlayingLabel(chapter)}'
                        '${chapter.chapterTitle.isEmpty || chapter.chapterNumber == PlaybackCoordinator.recapChapterNumber ? '' : ' · ${chapter.chapterTitle}'}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 13, color: AppColors.primary, height: 1.3),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The sentence being narrated, set like a quote from the book.
class _ParagraphCard extends ConsumerWidget {
  const _ParagraphCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(audioStateProvider);
    final idx = state.currentIndex;
    final text = (idx != null && idx < state.content.length)
        ? state.content[idx]
        : 'Nothing playing';
    return Container(
      constraints: const BoxConstraints(maxHeight: 220),
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: BoxDecoration(
        color: AppColors.cardDark,
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      child: SingleChildScrollView(
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 250),
          child: Text(
            text,
            key: ValueKey(idx),
            style: const TextStyle(
              fontFamily: AppText.serifFamily,
              fontFamilyFallback: AppText.serifFallback,
              fontSize: 16,
              height: 1.6,
            ),
          ),
        ),
      ),
    );
  }
}

/// Approximate narration rate at 1x, used only for the "~N min left" hint.
/// Labelled approximate in the UI so it never over-promises.
const _charsPerMinuteAt1x = 900.0;

/// Paragraph position within the chapter plus an estimated time remaining.
class _ChapterProgress extends ConsumerWidget {
  const _ChapterProgress();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(audioStateProvider);
    final idx = state.currentIndex;
    final total = state.content.length;
    if (idx == null || total == 0) return const SizedBox.shrink();
    final remainingChars = state.content
        .skip(idx)
        .fold<int>(0, (sum, p) => sum + p.length);
    final speed = state.playbackSpeed <= 0 ? 1.0 : state.playbackSpeed;
    final minutes = (remainingChars / (_charsPerMinuteAt1x * speed)).ceil();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(2),
          child: LinearProgressIndicator(
            value: total > 1 ? idx / (total - 1) : 0,
            minHeight: 4,
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Text(
              // Index 0 is the chapter title line, so paragraphs are 1-based.
              idx == 0 ? 'Chapter title' : 'Paragraph $idx of ${total - 1}',
              style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
            ),
            const SizedBox(width: AppSpace.md),
            Expanded(
              child: Text(
                '~$minutes min left in chapter',
                textAlign: TextAlign.end,
                style:
                    const TextStyle(fontSize: 12, color: AppColors.textMuted),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _TransportRow extends ConsumerWidget {
  const _TransportRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final handler = ref.watch(audioHandlerProvider);
    final coord = ref.read(playbackCoordinatorProvider);
    return StreamBuilder<PlaybackState>(
      stream: handler.playbackState,
      builder: (_, snap) {
        final playing = snap.data?.playing ?? false;
        return Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            IconButton(
              iconSize: 28,
              tooltip: 'Stop and close',
              icon: const Icon(Icons.stop_rounded,
                  color: AppColors.textMuted),
              onPressed: () async {
                await coord.stop();
                // Dismiss once playback is fully torn down.
                if (context.mounted) Navigator.of(context).maybePop();
              },
            ),
            IconButton(
              iconSize: 36,
              tooltip: 'Previous paragraph',
              icon: const Icon(Icons.skip_previous_rounded),
              onPressed: coord.playPrevious,
            ),
            SizedBox(
              width: 72,
              height: 72,
              child: IconButton.filled(
                tooltip: playing ? 'Pause' : 'Play',
                iconSize: 40,
                icon: Icon(playing
                    ? Icons.pause_rounded
                    : Icons.play_arrow_rounded),
                onPressed: coord.toggle,
              ),
            ),
            IconButton(
              iconSize: 36,
              tooltip: 'Next paragraph',
              icon: const Icon(Icons.skip_next_rounded),
              onPressed: coord.playNext,
            ),
            const _SleepTimerButton(),
          ],
        );
      },
    );
  }
}

/// Sleep timer entry point. Shows a live countdown while a timed sleep is
/// set, or a moon badge for "end of chapter".
class _SleepTimerButton extends ConsumerWidget {
  const _SleepTimerButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final timer = ref.watch(sleepTimerProvider);
    final icon = Icon(
      timer.isActive ? Icons.bedtime : Icons.bedtime_outlined,
      color: timer.isActive ? AppColors.primary : AppColors.textMuted,
    );
    return IconButton(
      iconSize: 28,
      tooltip: 'Sleep timer',
      icon: timer.mode == SleepTimerMode.duration
          ? StreamBuilder<int>(
              // Rebuild once a second only while a countdown is running.
              stream: Stream.periodic(const Duration(seconds: 1), (i) => i),
              builder: (_, __) => Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  icon,
                  Text(formatCountdown(timer.remaining()!),
                      style: const TextStyle(
                          fontSize: 10, color: AppColors.primary)),
                ],
              ),
            )
          : icon,
      onPressed: () => _showSleepTimerSheet(context, ref),
    );
  }
}

Future<void> _showSleepTimerSheet(BuildContext context, WidgetRef ref) {
  return showModalBottomSheet<void>(
    context: context,
    builder: (ctx) {
      final timer = ref.read(sleepTimerProvider);
      final notifier = ref.read(sleepTimerProvider.notifier);
      void pick(VoidCallback action) {
        action();
        Navigator.of(ctx).pop();
      }

      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text('Sleep timer',
                  style:
                      TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            ),
            for (final d in SleepTimerNotifier.presets)
              ListTile(
                leading: const Icon(Icons.timer_outlined),
                title: Text('${d.inMinutes} minutes'),
                onTap: () => pick(() => notifier.setDuration(d)),
              ),
            ListTile(
              leading: const Icon(Icons.bookmark_outline),
              title: const Text('End of chapter'),
              trailing: timer.mode == SleepTimerMode.endOfChapter
                  ? Icon(Icons.check, color: Theme.of(context).colorScheme.primary)
                  : null,
              onTap: () => pick(notifier.setEndOfChapter),
            ),
            if (timer.isActive)
              ListTile(
                leading: const Icon(Icons.close, color: AppColors.error),
                title: const Text('Turn off timer',
                    style: TextStyle(color: AppColors.error)),
                onTap: () => pick(notifier.cancel),
              ),
            const SizedBox(height: AppSpace.sm),
          ],
        ),
      );
    },
  );
}

/// Secondary actions under the transport.
class _QuickActions extends ConsumerWidget {
  const _QuickActions();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(audioStateProvider);
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: AppSpace.sm,
      runSpacing: AppSpace.sm,
      children: [
        if (s.novel != null &&
            s.chapter != null &&
            s.chapter!.chapterNumber != PlaybackCoordinator.recapChapterNumber)
          RecapChip(
            novel: s.novel!,
            resumeChapter: s.chapter!.chapterNumber,
            resumeParagraph: s.currentIndex ?? 0,
          ),
        if (s.novel != null) StoryButton(novel: s.novel!, chip: true),
        _readAlong(context, ref),
      ],
    );
  }

  Widget _readAlong(BuildContext context, WidgetRef ref) {
    return Center(
      child: OutlinedButton.icon(
        icon: const Icon(Icons.menu_book_outlined, size: 18),
        label: const Text('Read along'),
        onPressed: () {
          final s = ref.read(audioStateProvider);
          final novel = s.novel;
          final chapter = s.chapter;
          if (novel == null || chapter == null) return;
          final args = ReaderArgs(
            novel: novel,
            chapter: chapter,
            startParagraph: s.currentIndex,
          );
          // Capture the router before popping the sheet; its context goes
          // away with the sheet.
          final router = GoRouter.of(context);
          // Read the location from the router: a modal sheet has no
          // GoRouterState of its own.
          final onReader =
              router.routerDelegate.currentConfiguration.uri.path ==
                  '/reader';
          Navigator.of(context).pop();
          // Swap an already-open reader (possibly a different chapter) for
          // the playing one instead of stacking readers.
          if (onReader) {
            router.pushReplacement('/reader', extra: args);
          } else {
            router.push('/reader', extra: args);
          }
        },
      ),
    );
  }
}

/// Explains what "Auto" actually resolved to right now, and confirms Online/
/// Offline are doing what the user picked. Auto is the one mode whose
/// behavior isn't self-evident from the toggle alone (it silently falls back
/// to online when the on-device model isn't installed), so this makes that
/// resolution visible instead of leaving the user to guess why voice
/// selection looks different than expected.
class _EngineStatusBanner extends ConsumerWidget {
  const _EngineStatusBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(ttsModeProvider);
    final savedReady =
        ref.watch(savedChapterReadyProvider).valueOrNull ?? false;
    final engineAsync = ref.watch(activeTtsEngineProvider);

    return engineAsync.when(
      loading: () => const SizedBox.shrink(),
      error: (_, _) => const SizedBox.shrink(),
      data: (engine) {
        final isOnline = engine is RemoteTtsEngine;
        final IconData icon;
        final String text;
        switch (mode) {
          case TtsMode.online:
            icon = Icons.cloud_outlined;
            text = 'Online — generated by the backend.';
          case TtsMode.offline when !isOnline:
            icon = Icons.download_done;
            text = 'Offline — generated on-device, no network used.';
          case TtsMode.offline:
            icon = Icons.cloud_outlined;
            text = "Offline selected, but the on-device model isn't "
                'downloaded yet — using the backend for now.';
          case TtsMode.auto when isOnline:
            icon = Icons.auto_awesome;
            text = 'Auto — using online voices (on-device model not '
                'installed).';
          case TtsMode.auto:
            icon = Icons.auto_awesome;
            text = "Auto — using the on-device model since it's installed.";
          case TtsMode.saved when savedReady:
            icon = Icons.library_music_outlined;
            text = 'R2 — playing the recorded chapter audio.';
          case TtsMode.saved:
            icon = Icons.auto_awesome;
            text = "This chapter isn't fully recorded — using Auto.";
        }
        return Row(
          children: [
            Icon(icon, size: 14, color: AppColors.textMuted),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                text,
                style: const TextStyle(fontSize: 11, color: AppColors.textMuted),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _SpeedChips extends ConsumerWidget {
  const _SpeedChips();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final handler = ref.watch(audioHandlerProvider);
    return StreamBuilder<PlaybackState>(
      stream: handler.playbackState,
      builder: (_, snap) {
        final current = snap.data?.speed ?? 1.0;
        return Wrap(
          spacing: 8,
          children: [
            for (final s in _speeds)
              ChoiceChip(
                label: Text('${s}x'),
                selected: (current - s).abs() < 0.01,
                onSelected: (_) =>
                    ref.read(playbackCoordinatorProvider).setSpeed(s),
              ),
          ],
        );
      },
    );
  }
}

/// Quick-select narrator+dialogue voice pairings (only meaningful when the
/// on-device Kokoro catalog is active — the remote voice list has no
/// curated pairings).
class _PresetsRow extends ConsumerWidget {
  const _PresetsRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!_kokoroResolved(ref)) return const SizedBox.shrink();

    final narrator = ref.watch(narratorVoiceProvider);
    final dialogue = ref.watch(dialogueVoiceProvider);

    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _SectionLabel(label: 'Quick presets'),
          const SizedBox(height: 8),
          SizedBox(
            height: 68,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: KokoroVoices.presets.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (_, i) {
                final preset = KokoroVoices.presets[i];
                final isActive =
                    preset.narratorId == narrator && preset.dialogueId == dialogue;
                return _PresetChip(
                  preset: preset,
                  isActive: isActive,
                  onTap: () => _applyPreset(ref, preset),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _applyPreset(WidgetRef ref, VoicePreset preset) async {
    final cache = ref.read(audioCacheProvider);
    ref.read(narratorVoiceProvider.notifier).state = preset.narratorId;
    ref.read(dialogueVoiceProvider.notifier).state = preset.dialogueId;
    await cache.updateVoices(preset.narratorId, preset.dialogueId);
    final recents = ref.read(recentVoiceIdsProvider.notifier);
    await recents.markUsed(preset.narratorId);
    await recents.markUsed(preset.dialogueId);
  }
}

class _PresetChip extends StatelessWidget {
  const _PresetChip({
    required this.preset,
    required this.isActive,
    required this.onTap,
  });

  final VoicePreset preset;
  final bool isActive;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: isActive,
      child: InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Container(
        width: 150,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isActive
                ? Theme.of(context).colorScheme.primary
                : Colors.transparent,
            width: 1.5,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              preset.name,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 2),
            Text(
              preset.description,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 10, color: AppColors.textMuted),
            ),
          ],
        ),
      ),
    ));
  }
}

enum _VoiceRole { narrator, dialogue }

class _VoiceChips extends ConsumerWidget {
  const _VoiceChips({required this.role});
  final _VoiceRole role;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = role == _VoiceRole.narrator
        ? ref.watch(narratorVoiceProvider)
        : ref.watch(dialogueVoiceProvider);
    final title =
        role == _VoiceRole.narrator ? 'Narrator voice' : 'Dialogue voice';

    // Both catalogs (50+ Kokoro voices, 47 online voices) are too big for a
    // wall of chips — open a searchable, grouped picker either way, backed
    // by whichever catalog actually matches the resolved engine.
    if (_kokoroResolved(ref)) {
      final label = KokoroVoices.isKokoro(current)
          ? KokoroVoices.labelFor(current)
          : '${KokoroVoices.labelFor(role == _VoiceRole.narrator ? KokoroVoices.defaultNarratorId : KokoroVoices.defaultDialogueId)} (default)';
      return Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton.icon(
          onPressed: () => showVoicePicker(
            context: context,
            title: title,
            currentVoiceId: current,
            onSelected: (id) => _apply(ref, id),
          ),
          icon: const Icon(Icons.record_voice_over, size: 18),
          label: Text(label),
        ),
      );
    }

    return Align(
      alignment: Alignment.centerLeft,
      child: OutlinedButton.icon(
        onPressed: () => showOnlineVoicePicker(
          context: context,
          title: title,
          currentVoiceId: current,
          onSelected: (id) => _apply(ref, id),
        ),
        icon: const Icon(Icons.record_voice_over, size: 18),
        label: Text(_onlineVoiceLabel(current)),
      ),
    );
  }

  /// Short display name for an online voice id, e.g.
  /// `en-US-AvaMultilingualNeural` → `Ava`. Falls back to the raw id for a
  /// stale/unrecognized value (e.g. right after switching from offline,
  /// before the reconciliation in main.dart has applied — see
  /// `_reconcileVoicesForEngine`).
  String _onlineVoiceLabel(String voiceId) {
    final match = RegExp(r'^en-[A-Z]{2}-(\w+?)(Multilingual)?Neural$')
        .firstMatch(voiceId);
    return match?.group(1) ?? voiceId;
  }

  Future<void> _apply(WidgetRef ref, String voice) async {
    final cache = ref.read(audioCacheProvider);
    final narratorNotifier = ref.read(narratorVoiceProvider.notifier);
    final dialogueNotifier = ref.read(dialogueVoiceProvider.notifier);

    final newNarrator =
        role == _VoiceRole.narrator ? voice : narratorNotifier.state;
    final newDialogue =
        role == _VoiceRole.dialogue ? voice : dialogueNotifier.state;

    if (role == _VoiceRole.narrator) narratorNotifier.state = voice;
    if (role == _VoiceRole.dialogue) dialogueNotifier.state = voice;

    await cache.updateVoices(newNarrator, newDialogue);
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    return Text(
      label,
      style: const TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: AppColors.textMuted,
      ),
    );
  }
}

/// Voice for Hindi (Devanagari) books — used for narration and dialogue.
/// Always an online voice: the on-device model only speaks English.
class _HindiVoiceChips extends ConsumerWidget {
  const _HindiVoiceChips();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(hindiVoiceProvider);
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final v in kHindiVoices)
          ChoiceChip(
            label: Text('${v.name} · ${v.gender}'),
            selected: current == v.id,
            onSelected: (_) =>
                ref.read(hindiVoiceProvider.notifier).state = v.id,
          ),
      ],
    );
  }
}
