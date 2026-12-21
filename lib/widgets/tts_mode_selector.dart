import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/audio_providers.dart';
import '../providers/playback_coordinator.dart';
import '../providers/tts_engine_provider.dart';
import '../theme/app_theme.dart';

/// Profile screen control letting the user force online or offline voice
/// generation, or leave it on [TtsMode.auto] (prefer on-device once the
/// Kokoro model is installed, otherwise use the backend).
class TtsModeSelector extends ConsumerWidget {
  const TtsModeSelector({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(ttsModeProvider);
    final modelInstalled =
        ref.watch(ttsModelPathsProvider).valueOrNull != null;
    final savedReady =
        ref.watch(savedChapterReadyProvider).valueOrNull ?? false;
    final shown = mode == TtsMode.saved && !savedReady ? TtsMode.auto : mode;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SegmentedButton<TtsMode>(
          expandedInsets: EdgeInsets.zero,
          showSelectedIcon: !savedReady,
          segments: [
            const ButtonSegment(
              value: TtsMode.auto,
              label: Text('Auto'),
              icon: Icon(Icons.auto_awesome),
            ),
            const ButtonSegment(
              value: TtsMode.offline,
              label: Text('Offline'),
              icon: Icon(Icons.download_done),
            ),
            const ButtonSegment(
              value: TtsMode.online,
              label: Text('Online'),
              icon: Icon(Icons.cloud_outlined),
            ),
            if (savedReady)
              const ButtonSegment(
                value: TtsMode.saved,
                label: Text('Recorded'),
                icon: Icon(Icons.library_music_outlined),
              ),
          ],
          selected: {shown},
          onSelectionChanged: (selection) async {
            await ref.read(ttsModeProvider.notifier).select(selection.first);
            final index = ref.read(audioStateProvider).currentIndex;
            if (index == null) return;
            await ref.read(playbackCoordinatorProvider).playParagraph(index);
          },
        ),
        const SizedBox(height: 6),
        Text(
          _description(shown, modelInstalled, savedReady && mode == TtsMode.saved),
          style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
        ),
      ],
    );
  }

  String _description(TtsMode mode, bool modelInstalled, bool playingSaved) {
    switch (mode) {
      case TtsMode.online:
        return 'Always streams the online voices. Needs internet.';
      case TtsMode.offline:
        return modelInstalled
            ? 'Always uses the offline voice. No internet needed.'
            : 'The offline voice is not downloaded yet, so online voices '
                'are used until it is.';
      case TtsMode.auto:
        return 'Uses the offline voice when it is installed, otherwise '
            'online voices.';
      case TtsMode.saved:
        return playingSaved
            ? 'Plays the recorded narration for this chapter.'
            : 'Recorded audio is not ready for this chapter.';
    }
  }
}
