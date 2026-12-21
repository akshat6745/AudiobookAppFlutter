import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../lumen/disintegrate.dart';
import '../lumen/liquid_fill.dart';
import '../lumen/lumen_settings.dart';
import '../models/chapter.dart';
import '../models/downloaded_chapter.dart';
import '../models/novel.dart';
import '../providers/download_providers.dart';
import '../providers/library_provider.dart';
import '../providers/tts_engine_provider.dart';
import '../router.dart';
import '../services/offline_content_service.dart';
import '../theme/app_theme.dart';
import '../widgets/book_cover.dart';

/// Offline chapters grouped by book (most recently downloaded book first),
/// with real titles and covers from the library.
class DownloadsScreen extends ConsumerWidget {
  const DownloadsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpace.gutter,
              AppSpace.xl,
              AppSpace.gutter,
              AppSpace.md,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('AVAILABLE OFFLINE', style: AppText.overline),
                const SizedBox(height: AppSpace.xs),
                Text(
                  'Downloads',
                  style: Theme.of(context).textTheme.headlineMedium,
                ),
                // Downloads hold the text; the voice needs its own model.
                if (ref.watch(ttsModelPathsProvider).hasValue &&
                    ref.watch(ttsModelPathsProvider).value == null)
                  const Padding(
                    padding: EdgeInsets.only(top: AppSpace.sm),
                    child: Text(
                      'Ready to read offline. To listen offline too, get the '
                      'offline voice in the You tab.',
                      style: TextStyle(
                        fontSize: 13,
                        color: AppColors.textMuted,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(child: _buildList(context, ref)),
        ],
      ),
    );
  }

  Widget _buildList(BuildContext context, WidgetRef ref) {
    final state = ref.watch(downloadsProvider);
    final novels = ref.watch(libraryNovelsProvider).valueOrNull ?? const [];

    if (state.isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (state.items.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: AppSpace.xxl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.download_for_offline_outlined,
                size: 40,
                color: AppColors.primary,
              ),
              SizedBox(height: AppSpace.lg),
              Text(
                'Nothing downloaded yet',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
              ),
              SizedBox(height: AppSpace.sm),
              Text(
                'Open a book and tap "Download next 5", or the download '
                'icon on any chapter, to keep it for flights and dead zones.',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppColors.textMuted, height: 1.45),
              ),
            ],
          ),
        ),
      );
    }

    final groups = groupBy(state.items, (DownloadedChapter d) => d.novelName)
        .entries
        .map(
          (e) => _BookGroup(
            novel: _novelFor(e.key, novels),
            chapters: e.value.sorted(
              (a, b) => a.chapterNumber.compareTo(b.chapterNumber),
            ),
          ),
        )
        .sorted((a, b) => b.latest.compareTo(a.latest));

    return RefreshIndicator(
      onRefresh: () => ref.read(downloadsProvider.notifier).refresh(),
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(AppSpace.md, 0, AppSpace.md, 170),
        itemCount: groups.length,
        itemBuilder: (_, i) => _BookSection(group: groups[i]),
      ),
    );
  }

  /// The library's [Novel] for a slug; a minimal stand-in when the library
  /// hasn't loaded (offline) so offline playback still works.
  static Novel _novelFor(String slug, List<Novel> novels) =>
      novels.firstWhereOrNull((n) => n.slug == slug) ??
      Novel(
        id: slug,
        slug: slug,
        title: _pretty(slug),
        author: null,
        chapterCount: null,
        source: NovelSource.cloudflareD1,
        description: null,
        isPublic: false,
      );

  static String _pretty(String slug) => slug
      .split('-')
      .map((s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1))
      .join(' ');
}

class _BookGroup {
  _BookGroup({required this.novel, required this.chapters});
  final Novel novel;
  final List<DownloadedChapter> chapters;

  DateTime get latest => chapters
      .map((c) => c.downloadDate)
      .reduce((a, b) => a.isAfter(b) ? a : b);
}

class _BookSection extends ConsumerWidget {
  const _BookSection({required this.group});
  final _BookGroup group;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final novel = group.novel;
    final count = group.chapters.length;
    final lumen = ref.watch(lumenEnabledProvider);
    final done = group.chapters
        .where((c) => c.status == DownloadStatusValue.completed)
        .length;
    final total = novel.chapterCount;
    final flowing =
        lumen &&
        ref.watch(
          downloadsProvider.select(
            (s) => group.chapters.any(
              (c) =>
                  s.active.containsKey(c.downloadId) ||
                  c.status == DownloadStatusValue.pending ||
                  c.status == DownloadStatusValue.processing,
            ),
          ),
        );
    final header = Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpace.md,
        AppSpace.md,
        AppSpace.xs,
        AppSpace.sm,
      ),
      child: Row(
        children: [
          BookCover(slug: novel.slug, title: novel.title, width: 40),
          const SizedBox(width: AppSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  novel.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  count == 1 ? '1 chapter' : '$count chapters',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textMuted,
                  ),
                ),
              ],
            ),
          ),
          PopupMenuButton<String>(
            tooltip: 'More',
            onSelected: (v) {
              if (v == 'remove') _confirmRemoveAll(context, ref);
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'remove',
                child: Text('Remove all for this book'),
              ),
            ],
          ),
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpace.lg),
      child: Material(
        color: lumen
            ? Colors.white.withValues(alpha: 0.04)
            : AppColors.surfaceDark,
        borderRadius: BorderRadius.circular(AppRadius.card),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (lumen)
              LiquidFill(
                fill: total != null && total > 0 ? done / total : 1,
                flowing: flowing,
                child: header,
              )
            else
              header,
            const Divider(),
            for (final item in group.chapters)
              _ChapterRow(novel: novel, item: item),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmRemoveAll(BuildContext context, WidgetRef ref) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove downloads?'),
        content: Text(
          'Removes ${group.chapters.length} downloaded chapter(s) of '
          '"${group.novel.title}" from this phone. Your progress and the book '
          'itself are not affected.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.error),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final notifier = ref.read(downloadsProvider.notifier);
    await Disintegrate.dissolve(
        group.chapters.map((c) => 'dl:${c.downloadId}'));
    for (final c in group.chapters) {
      await notifier.deleteDownload(c.downloadId);
    }
  }
}

class _ChapterRow extends ConsumerWidget {
  const _ChapterRow({required this.novel, required this.item});
  final Novel novel;
  final DownloadedChapter item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final active = ref.watch(
      downloadsProvider.select((s) => s.active[item.downloadId]),
    );
    final ready =
        active == null && item.status == DownloadStatusValue.completed;
    // A "complete" record can still have gaps if some paragraphs failed
    // every retry. Surface a repair button for those.
    final hasGaps =
        ready && item.totalFiles > 0 && item.completedFiles < item.totalFiles;
    final title = (item.chapterTitle ?? '').trim();

    return Disintegrate(
      id: 'dl:${item.downloadId}',
      child: ListTile(
      dense: true,
      contentPadding: const EdgeInsets.only(left: AppSpace.lg, right: 0),
      title: Text(
        title.isEmpty
            ? 'Chapter ${item.chapterNumber}'
            : 'Chapter ${item.chapterNumber} · $title',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 14),
      ),
      subtitle:
          active != null && active.status == DownloadStatusValue.processing
          ? Padding(
              padding: const EdgeInsets.only(top: 4),
              child: LinearProgressIndicator(
                value: active.progress / 100,
                minHeight: 3,
              ),
            )
          : Text(
              _statusText(item, active, hasGaps: hasGaps),
              style: TextStyle(
                fontSize: 12,
                color: hasGaps || item.status == DownloadStatusValue.error
                    ? AppColors.accent
                    : AppColors.textMuted,
              ),
            ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (item.status == DownloadStatusValue.error)
            IconButton(
              tooltip: 'Try again',
              icon: const Icon(Icons.refresh, color: AppColors.accent),
              onPressed: () => ref
                  .read(downloadsProvider.notifier)
                  .downloadAll([DownloadsNotifier.requestFor(item)]),
            ),
          if (hasGaps)
            IconButton(
              tooltip: 'Retry missing paragraphs',
              icon: const Icon(Icons.refresh, color: AppColors.accent),
              onPressed: () => _repairChapter(context, ref),
            ),
          IconButton(
            tooltip: 'Remove download',
            icon: const Icon(Icons.delete_outline, size: 20),
            onPressed: () async {
              final notifier = ref.read(downloadsProvider.notifier);
              await Disintegrate.dissolve(['dl:${item.downloadId}']);
              await notifier.deleteDownload(item.downloadId);
            },
          ),
        ],
      ),
      onTap: ready ? () => _openReader(context) : null,
    ));
  }

  Future<void> _openReader(BuildContext context) async {
    var chapterTitle = (item.chapterTitle ?? '').trim();
    if (chapterTitle.isEmpty) {
      try {
        final offline = await offlineContentService.getOfflineChapterContent(
          item.novelName,
          item.chapterNumber,
        );
        chapterTitle = offline?.chapterTitle?.trim() ?? '';
      } catch (_) {}
    }
    if (!context.mounted) return;
    context.push(
      '/reader',
      extra: ReaderArgs(
        novel: novel,
        chapter: Chapter(
          chapterNumber: item.chapterNumber,
          chapterTitle: chapterTitle.isEmpty
              ? 'Chapter ${item.chapterNumber}'
              : chapterTitle,
        ),
      ),
    );
  }

  String _statusText(
    DownloadedChapter item,
    DownloadStatus? active, {
    bool hasGaps = false,
  }) {
    if (active != null) {
      return 'Downloading… ${active.progress.toStringAsFixed(0)}%';
    }
    switch (item.status) {
      case DownloadStatusValue.completed:
        if (hasGaps) {
          return '${item.completedFiles}/${item.totalFiles} paragraphs · '
              'tap retry to fetch missing';
        }
        return 'Ready offline';
      case DownloadStatusValue.processing:
      case DownloadStatusValue.pending:
        return 'Downloading…';
      case DownloadStatusValue.error:
        return "Couldn't download";
    }
  }

  Future<void> _repairChapter(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(
      const SnackBar(content: Text('Retrying missing paragraphs…')),
    );
    final stillMissing = await ref
        .read(downloadsProvider.notifier)
        .repairChapter(item.downloadId);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          stillMissing == 0
              ? 'All paragraphs downloaded'
              : '$stillMissing paragraph(s) still unavailable',
        ),
      ),
    );
  }
}
