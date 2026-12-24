import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../lumen/lumen_settings.dart';
import '../providers/audio_providers.dart';
import '../providers/playback_coordinator.dart';
import '../providers/sleep_timer_provider.dart';
import '../theme/app_theme.dart';
import 'book_cover.dart';
import 'bottom_player_height.dart';
import 'now_playing_modal.dart';

/// Compact player: cover, book · chapter, play/pause, next paragraph, and a
/// hairline chapter-progress bar. Tap opens the full player (which has
/// "Read along", previous, stop). Swipe sideways to stop and dismiss — this
/// replaces the old ✕ button that sat next to play and was easy to hit.
class GlobalMiniPlayer extends ConsumerWidget {
  const GlobalMiniPlayer({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Reader/chapters/main-shell each host their own GlobalMiniPlayer (it
    // needs to sit above that screen's own bottom inset), so pushing a new
    // route on top leaves the ones underneath mounted-but-invisible in the
    // Navigator stack. Short-circuit before subscribing to anything when
    // this instance isn't the visible route.
    // Lumen draws one global dock above all routes (LumenRoot).
    if (ref.watch(lumenEnabledProvider)) return const SizedBox.shrink();
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return const SizedBox.shrink();

    final audioState = ref.watch(audioStateProvider);
    if (audioState.currentIndex == null) return const SizedBox.shrink();

    final handler = ref.watch(audioHandlerProvider);
    final coord = ref.read(playbackCoordinatorProvider);
    final sleepActive =
        ref.watch(sleepTimerProvider.select((s) => s.isActive));
    final novel = audioState.novel;
    final index = audioState.currentIndex!;
    final total = audioState.content.length;
    final progress = total > 1 ? index / (total - 1) : 0.0;

    // Publishes its height so bottom controls stay above it.
    return ReportBottomPlayerHeight(child: SafeArea(
      top: false,
      left: false,
      right: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(AppSpace.sm, 0, AppSpace.sm, AppSpace.sm),
        child: Dismissible(
          key: ValueKey('mini-${novel?.slug}-${audioState.chapter?.chapterNumber}'),
          direction: DismissDirection.horizontal,
          // Await the stop so the audio state is reset (and this widget
          // collapses to SizedBox) before Dismissible finishes.
          confirmDismiss: (_) async {
            await coord.stop();
            return true;
          },
          child: Material(
            color: AppColors.cardDark,
            elevation: 16,
            shadowColor: Colors.black54,
            borderRadius: BorderRadius.circular(AppRadius.card),
            clipBehavior: Clip.antiAlias,
            child: Semantics(
              button: true,
              hint: 'Opens the player',
              child: InkWell(
              onTap: () => showNowPlayingModal(context),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  LinearProgressIndicator(
                    value: progress,
                    minHeight: 2,
                    backgroundColor: Colors.transparent,
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
                    child: Row(
                      children: [
                        if (novel != null)
                          BookCover(
                              slug: novel.slug, title: novel.title, width: 30),
                        const SizedBox(width: AppSpace.md),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                novel?.title ?? '',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Row(
                                children: [
                                  if (sleepActive) ...[
                                    const Icon(Icons.bedtime,
                                        size: 12, color: AppColors.primary),
                                    const SizedBox(width: 4),
                                  ],
                                  Expanded(
                                    child: Text(
                                      '${nowPlayingLabel(audioState.chapter)}'
                                      '${(audioState.chapter?.chapterTitle ?? '').isEmpty || coord.isPlayingRecap ? '' : ' · ${audioState.chapter!.chapterTitle}'}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: AppColors.textMuted,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        StreamBuilder<PlaybackState>(
                          stream: handler.playbackState,
                          builder: (context, snapshot) {
                            final ps = snapshot.data;
                            final playing = ps?.playing ?? false;
                            final loading = ps != null &&
                                !playing &&
                                (ps.processingState ==
                                        AudioProcessingState.loading ||
                                    ps.processingState ==
                                        AudioProcessingState.buffering);
                            if (loading) {
                              return const Padding(
                                padding: EdgeInsets.all(12),
                                child: SizedBox(
                                  width: 24,
                                  height: 24,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2.5),
                                ),
                              );
                            }
                            return IconButton(
                              tooltip: playing ? 'Pause' : 'Play',
                              icon: Icon(
                                playing
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded,
                                size: 32,
                                color: AppColors.textDark,
                              ),
                              onPressed: coord.toggle,
                            );
                          },
                        ),
                        IconButton(
                          tooltip: 'Next paragraph',
                          icon: const Icon(Icons.skip_next_rounded),
                          onPressed: coord.playNext,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            )),
          ),
        ),
      ),
    ));
  }
}
