import 'package:cached_network_image/cached_network_image.dart';
import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../models/novel.dart';
import '../providers/audio_providers.dart';
import '../providers/auth_providers.dart';
import '../providers/playback_coordinator.dart';
import '../providers/progress_providers.dart';
import '../services/novel_api.dart';
import '../theme/app_theme.dart';

final _novelsFutureProvider = FutureProvider.autoDispose<List<Novel>>((ref) {
  // Still watches auth so the list refetches on sign-in/out; the backend
  // scopes the library to the access token, not to a username we send.
  ref.watch(authProvider).user;
  return novelApi.getAllNovels();
});

class NovelListScreen extends ConsumerStatefulWidget {
  const NovelListScreen({super.key});

  @override
  ConsumerState<NovelListScreen> createState() => _NovelListScreenState();
}

class _NovelListScreenState extends ConsumerState<NovelListScreen> {
  String _query = '';
  bool _isUploading = false;

  /// Slugs of the novels picked for bulk delete. Non-empty means selection
  /// mode: taps toggle selection instead of opening the novel. Only novels
  /// the user uploaded ([Novel.isOwner]) can be selected.
  final Set<String> _selected = {};
  bool _isDeleting = false;

  bool get _selecting => _selected.isNotEmpty;

  void _toggleSelected(Novel novel) {
    if (!novel.isOwner) {
      _showMessage('Only novels you uploaded can be deleted.');
      return;
    }
    setState(() {
      if (!_selected.remove(novel.slug)) _selected.add(novel.slug);
    });
  }

  void _clearSelection() => setState(_selected.clear);

  Future<void> _confirmAndDeleteSelected(List<Novel> novels) async {
    final targets = novels.where((n) => _selected.contains(n.slug)).toList();
    if (targets.isEmpty || _isDeleting) return;
    final count = targets.length;
    final label = count == 1 ? '"${targets.first.title}"' : '$count novels';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(count == 1 ? 'Delete novel?' : 'Delete $count novels?'),
        content: Text(
          '$label will be removed from your library. This only deletes the '
          "copies you uploaded and can't be undone.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.error),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _isDeleting = true);
    final failed = <Novel>[];
    final playingSlug = ref.read(audioStateProvider).novel?.slug;
    for (final novel in targets) {
      try {
        if (!await novelApi.deleteNovel(novel.slug)) failed.add(novel);
      } catch (_) {
        failed.add(novel);
      }
    }
    if (!mounted) return;

    final deleted = targets.where((n) => !failed.contains(n)).toList();
    // Don't keep narrating a novel that no longer exists.
    if (deleted.any((n) => n.slug == playingSlug)) {
      await ref.read(playbackCoordinatorProvider).stop();
    }
    if (!mounted) return;
    setState(() {
      _isDeleting = false;
      _selected
        ..clear()
        // Keep failed ones selected so the user can retry.
        ..addAll(failed.map((n) => n.slug));
    });
    if (deleted.isNotEmpty) {
      ref.invalidate(_novelsFutureProvider);
      ref.read(progressProvider.notifier).refresh(force: true);
    }
    _showMessage(
      failed.isEmpty
          ? (deleted.length == 1
                ? 'Deleted "${deleted.first.title}".'
                : 'Deleted ${deleted.length} novels.')
          : 'Could not delete ${failed.length} of $count. '
                'They are still selected — try again.',
    );
  }

  @override
  void initState() {
    super.initState();
    // Refresh server-side progress when this tab becomes visible so the
    // "Ch. N" last-read badge reflects cross-device state. The provider
    // throttles, so frequent tab switches won't spam the backend.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(progressProvider.notifier).refresh();
    });
  }

  Future<void> _handleUploadEbook() async {
    if (_isUploading) return;

    FilePickerResult? result;
    try {
      result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['epub'],
      );
    } catch (e) {
      if (!mounted) return;
      _showMessage('Could not open the file picker.');
      return;
    }
    if (result == null || result.files.isEmpty) return;

    final picked = result.files.single;
    final path = picked.path;
    if (path == null || !picked.name.toLowerCase().endsWith('.epub')) {
      _showMessage('Please select an EPUB (.epub) file.');
      return;
    }

    setState(() => _isUploading = true);
    try {
      final response = await novelApi.uploadEpub(
        filePath: path,
        fileName: picked.name,
      );
      if (!mounted) return;
      _showMessage(
        response.message.isNotEmpty
            ? response.message
            : '"${response.title}" was added to your library.',
      );
      ref.invalidate(_novelsFutureProvider);
    } on DioException catch (e) {
      if (!mounted) return;
      final detail = e.response?.data is Map
          ? (e.response?.data as Map)['detail'] as String?
          : null;
      _showMessage(detail ?? 'Could not upload the ebook. Please try again.');
    } catch (e) {
      if (!mounted) return;
      _showMessage('Could not upload the ebook. Please try again.');
    } finally {
      if (mounted) setState(() => _isUploading = false);
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(_novelsFutureProvider);
    final progress = ref.watch(progressProvider);
    final novels = async.valueOrNull ?? const <Novel>[];

    return PopScope(
      // Back exits selection mode first instead of leaving the screen.
      canPop: !_selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _selecting) _clearSelection();
      },
      child: SafeArea(
        child: Column(
          children: [
            if (_selecting)
              _SelectionBar(
                count: _selected.length,
                isDeleting: _isDeleting,
                onCancel: _isDeleting ? null : _clearSelection,
                onDelete: _isDeleting
                    ? null
                    : () => _confirmAndDeleteSelected(novels),
              )
            else
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Hi, ${ref.watch(authProvider).user ?? "reader"}!',
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 14,
                            ),
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'Your Library',
                            style: TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                decoration: const InputDecoration(
                  hintText: 'Search novels...',
                  prefixIcon: Icon(Icons.search),
                ),
                onChanged: (v) =>
                    setState(() => _query = v.toLowerCase().trim()),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: _isUploading ? null : _handleUploadEbook,
                  icon: _isUploading
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.upload_file),
                  label: Text(_isUploading ? 'Uploading...' : 'Upload Ebook'),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: async.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, _) => Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      'Could not load novels:\n$e',
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
                data: (novels) {
                  final filtered = _query.isEmpty
                      ? novels
                      : novels.where((n) {
                          final t = n.title.toLowerCase();
                          final a = (n.author ?? '').toLowerCase();
                          return t.contains(_query) || a.contains(_query);
                        }).toList();

                  if (filtered.isEmpty) {
                    return const Center(child: Text('No novels found'));
                  }

                  return RefreshIndicator(
                    onRefresh: () async {
                      // Pull-to-refresh on the novel list also forces a
                      // progress refresh so badges update immediately.
                      await Future.wait([
                        ref.refresh(_novelsFutureProvider.future),
                        ref
                            .read(progressProvider.notifier)
                            .refresh(force: true),
                      ]);
                    },
                    child: ListView.builder(
                      padding: const EdgeInsets.only(bottom: 100),
                      itemCount: filtered.length,
                      itemBuilder: (_, i) {
                        final n = filtered[i];
                        final lastChapter = progress[n.slug];
                        return _NovelCard(
                          novel: n,
                          lastChapter: lastChapter,
                          selecting: _selecting,
                          selected: _selected.contains(n.slug),
                          onLongPress: n.isOwner && !_isDeleting
                              ? () => _toggleSelected(n)
                              : null,
                          onTap: () async {
                            if (_selecting) {
                              if (!_isDeleting) _toggleSelected(n);
                              return;
                            }
                            final deleted = await context.push<bool>(
                              '/chapters',
                              extra: n,
                            );
                            if (deleted == true && mounted) {
                              ref.invalidate(_novelsFutureProvider);
                            }
                          },
                        );
                      },
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Replaces the library header while novels are selected for deletion.
class _SelectionBar extends StatelessWidget {
  const _SelectionBar({
    required this.count,
    required this.isDeleting,
    required this.onCancel,
    required this.onDelete,
  });
  final int count;
  final bool isDeleting;
  final VoidCallback? onCancel;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 20, 16, 4),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Cancel selection',
            icon: const Icon(Icons.close),
            onPressed: onCancel,
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              '$count selected',
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
            ),
          ),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: AppColors.error),
            onPressed: onDelete,
            icon: isDeleting
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.delete_outline),
            label: Text(isDeleting ? 'Deleting...' : 'Delete'),
          ),
        ],
      ),
    );
  }
}

class _NovelCard extends StatelessWidget {
  const _NovelCard({
    required this.novel,
    required this.lastChapter,
    required this.onTap,
    this.onLongPress,
    this.selecting = false,
    this.selected = false,
  });
  final Novel novel;
  final int? lastChapter;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool selecting;
  final bool selected;

  // Displayed at 70x100 logical pixels — cap the decoded bitmap to that size
  // (times device pixel ratio) instead of whatever resolution the backend
  // serves. Covers are frequently much larger than a 70x100 thumbnail, and
  // without this every decoded image sits in the image cache at full
  // resolution, multiplied by however many novels are in the (unbounded)
  // ListView.builder scroll history.
  static const _coverWidth = 70.0;
  static const _coverHeight = 100.0;

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      shape: selected
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: scheme.primary, width: 2),
            )
          : null,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (selecting) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 38),
                  child: Icon(
                    selected
                        ? Icons.check_circle
                        : Icons.radio_button_unchecked,
                    color: selected
                        ? scheme.primary
                        : novel.isOwner
                        ? AppColors.textMuted
                        : AppColors.textMuted.withValues(alpha: 0.3),
                  ),
                ),
                const SizedBox(width: 12),
              ],
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: CachedNetworkImage(
                  imageUrl: novelApi.coverUrl(novel.slug),
                  width: _coverWidth,
                  height: _coverHeight,
                  fit: BoxFit.cover,
                  memCacheWidth: (_coverWidth * dpr).round(),
                  memCacheHeight: (_coverHeight * dpr).round(),
                  errorWidget: (_, __, ___) => Container(
                    width: _coverWidth,
                    height: _coverHeight,
                    color: AppColors.surfaceDark,
                    child: const Icon(Icons.book, color: Colors.white54),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      novel.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (novel.author != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        novel.author!,
                        style: const TextStyle(
                          color: AppColors.textMuted,
                          fontStyle: FontStyle.italic,
                          fontSize: 12,
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Icon(
                          Icons.menu_book,
                          size: 14,
                          color: AppColors.textMuted,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '${novel.chapterCount ?? "?"} chapters',
                          style: const TextStyle(
                            color: AppColors.textMuted,
                            fontSize: 12,
                          ),
                        ),
                        if (lastChapter != null) ...[
                          const SizedBox(width: 12),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.success.withOpacity(0.2),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              'Ch. $lastChapter',
                              style: const TextStyle(
                                color: AppColors.success,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
