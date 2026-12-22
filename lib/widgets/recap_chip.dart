import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/chapter.dart';
import '../models/novel.dart';
import '../providers/ai_providers.dart';
import '../providers/playback_coordinator.dart';

/// "Previously…" — narrates the stored summaries of the last chapters heard,
/// then resumes at [resumeChapter] / [resumeParagraph] (app index).
///
/// Renders nothing unless the last listen was over a day ago and the server
/// has a recap (AI on, chapters analysed). Used by both looks: [lumen] picks
/// a quiet text button, otherwise a Material chip.
class RecapChip extends ConsumerWidget {
  const RecapChip({
    super.key,
    required this.novel,
    required this.resumeChapter,
    required this.resumeParagraph,
    this.lumen = false,
    this.trailingGap = 0,
  });

  final Novel novel;
  final int resumeChapter;
  final int resumeParagraph;
  final bool lumen;

  /// Space after the chip when it's shown (so a hidden chip leaves no gap in
  /// a chip row).
  final double trailingGap;

  void _play(WidgetRef ref, List<String> lines) {
    ref
        .read(recapPlayedProvider.notifier)
        .update((s) => {...s, novel.slug});
    ref.read(playbackCoordinatorProvider).playRecap(
          novel: novel,
          lines: lines,
          resumeChapter: Chapter(
            chapterNumber: resumeChapter,
            chapterTitle: 'Chapter $resumeChapter',
          ),
          resumeParagraph: resumeParagraph,
        );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recap = ref.watch(recapProvider(novel.slug)).valueOrNull;
    if (recap == null) return const SizedBox.shrink();
    final lines = recap.narrationLines(novel.title);
    const label = 'Previously…';
    final tooltip = recap.chapters.length == 1
        ? 'Recap of chapter ${recap.chapters.first.chapterNumber}'
        : 'Recap of chapters ${recap.chapters.first.chapterNumber}'
            '–${recap.chapters.last.chapterNumber}';

    final Widget chip;
    if (lumen) {
      chip = TextButton(
        style: TextButton.styleFrom(padding: EdgeInsets.zero),
        onPressed: () => _play(ref, lines),
        child: const Text(label),
      );
    } else {
      chip = ActionChip(
        avatar: const Icon(Icons.history_rounded, size: 18),
        label: const Text(label),
        onPressed: () => _play(ref, lines),
      );
    }
    return Padding(
      padding: EdgeInsets.only(right: trailingGap),
      child: Semantics(
        button: true,
        label: '$label $tooltip',
        excludeSemantics: lumen,
        child: Tooltip(message: tooltip, child: chip),
      ),
    );
  }
}
