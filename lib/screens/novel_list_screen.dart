import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../lumen/removal_fade.dart';
import '../lumen/lumen_dock.dart';
import '../lumen/lumen_library.dart';
import '../lumen/lumen_settings.dart';
import '../lumen/lumen_tokens.dart';
import '../models/chapter.dart';
import '../models/novel.dart';
import '../providers/ai_providers.dart';
import '../providers/audio_providers.dart';
import '../providers/library_provider.dart';
import '../providers/playback_coordinator.dart';
import '../providers/progress_providers.dart';
import '../services/load_error.dart';
import '../services/novel_api.dart';
import '../router.dart';
import '../theme/app_theme.dart';
import '../widgets/back_guard.dart';
import '../widgets/book_cover.dart';
import '../widgets/library_order.dart';
import '../widgets/recap_chip.dart';

class NovelListScreen extends ConsumerStatefulWidget {
  const NovelListScreen({super.key});

  @override
  ConsumerState<NovelListScreen> createState() => _NovelListScreenState();
}

class _NovelListScreenState extends ConsumerState<NovelListScreen> {
  String _query = '';
  final _search = TextEditingController();
  LibraryFilter _filter = LibraryFilter.all;

  /// Lumen: the search field is open (it hides behind an icon otherwise).
  bool _searching = false;
  bool _isUploading = false;

  /// Slugs of the novels picked for bulk delete. Non-empty means selection
  /// mode: taps toggle selection instead of opening the novel. Only novels
  /// the user uploaded ([Novel.isOwner]) can be selected.
  final Set<String> _selected = {};
  bool _isDeleting = false;

  /// The books on screen were refreshed by hand: if that fails they stay.
  /// Not otherwise: after a change of account they are someone else's.
  bool _keepOnError = false;

  bool get _selecting => _selected.isNotEmpty;

  Future<void> _openNovel(Novel n) async {
    if (_selecting) {
      if (!_isDeleting) _toggleSelected(n);
      return;
    }
    // Or the keyboard comes back with the library.
    FocusManager.instance.primaryFocus?.unfocus();
    final deleted = await context.push<bool>('/chapters', extra: n);
    if (deleted == true && mounted) {
      ref.invalidate(libraryNovelsProvider);
    }
  }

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

    // Still usable after leaving this tab, unlike [ref] and [context].
    final app = ProviderScope.containerOf(context);
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _isDeleting = true);
    await RemovalFade.out(targets.map((n) => 'book:${n.slug}'));
    final failed = <Novel>[];
    final playingSlug = app.read(audioStateProvider).novel?.slug;
    for (final novel in targets) {
      try {
        if (!await novelApi.deleteNovel(novel.slug)) failed.add(novel);
      } catch (_) {
        failed.add(novel);
      }
    }
    final deleted = targets.where((n) => !failed.contains(n)).toList();
    RemovalFade.restore(failed.map((n) => 'book:${n.slug}'));
    // Don't keep narrating a novel that no longer exists.
    if (deleted.any((n) => n.slug == playingSlug)) {
      await app.read(playbackCoordinatorProvider).stop();
    }
    if (mounted) {
      setState(() {
        _isDeleting = false;
        _selected
          ..clear()
          // Keep failed ones selected so the user can retry.
          ..addAll(failed.map((n) => n.slug));
      });
    }
    if (deleted.isNotEmpty) {
      app.invalidate(libraryNovelsProvider);
      app.read(progressProvider.notifier).refresh(force: true);
    }
    _showMessage(
      failed.isEmpty
          ? (deleted.length == 1
                ? 'Deleted "${deleted.first.title}".'
                : 'Deleted ${deleted.length} novels.')
          : 'Could not delete ${failed.length} of $count. '
                '${mounted ? 'They are still selected — try' : 'Try'} again.',
      messenger,
    );
  }

  @override
  void dispose() {
    BackGuard.held = false;
    _search.dispose();
    super.dispose();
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
    if (result == null || result.files.isEmpty || !mounted) return;

    final picked = result.files.single;
    final path = picked.path;
    if (path == null || !picked.name.toLowerCase().endsWith('.epub')) {
      _showMessage('Please select an EPUB (.epub) file.');
      return;
    }
    if (picked.size > maxEpubBytes) {
      _showMessage('This EPUB is too large. The limit is 60 MB.');
      return;
    }

    // The upload goes on when this tab is left; [ref] and [context] don't.
    final app = ProviderScope.containerOf(context);
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _isUploading = true);
    try {
      final response = await novelApi.uploadEpub(
        filePath: path,
        fileName: picked.name,
      );
      app.invalidate(libraryNovelsProvider);
      // Not the server's own message: it names its databases.
      final title = response.title.trim();
      _showMessage(
        '${title.isEmpty ? 'The book' : '"$title"'} was added to your library.',
        messenger,
      );
    } on DioException catch (e) {
      _showMessage(
        serverReason(e) ?? 'Could not upload the ebook. Please try again.',
        messenger,
      );
    } catch (e) {
      _showMessage('Could not upload the ebook. Please try again.', messenger);
    } finally {
      if (mounted) setState(() => _isUploading = false);
    }
  }

  void _showMessage(String message, [ScaffoldMessengerState? messenger]) {
    messenger ??= ScaffoldMessenger.of(context);
    if (!messenger.mounted) return;
    messenger.showSnackBar(SnackBar(content: Text(message)));
  }

  String _greeting() {
    final h = DateTime.now().hour;
    if (h < 5) return 'LATE NIGHT READING';
    if (h < 12) return 'GOOD MORNING';
    if (h < 17) return 'GOOD AFTERNOON';
    return 'GOOD EVENING';
  }

  /// Back leaves selection, then search, before it leaves the library. Not
  /// while a book is open on top, or a dialog.
  Future<bool> _onBack() async {
    final top = GoRouter.of(context)
        .routerDelegate
        .currentConfiguration
        .last
        .matchedLocation;
    if (top != '/novels' || lumenPopupObserver.open.value > 0) return false;
    if (_selecting) {
      if (!_isDeleting) _clearSelection();
      return true;
    }
    if (_searching) {
      _toggleSearch();
      return true;
    }
    return false;
  }

  void _toggleSearch() => setState(() {
        _searching = !_searching;
        _clearSearch();
      });

  void _clearSearch() => setState(() {
        _search.clear();
        _query = '';
      });

  void _setFilter(LibraryFilter f) => setState(() => _filter = f);

  Widget _lumenHeader() {
    final h = DateTime.now().hour;
    final greeting = h < 5
        ? 'Still up?'
        : h < 12
            ? 'Good morning'
            : h < 17
                ? 'Good afternoon'
                : 'Good evening';
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 16, 10, 12),
      child: Row(
        children: [
          Expanded(child: Text(greeting, style: LumenText.page)),
          IconButton(
            tooltip: 'Add an EPUB',
            onPressed: _isUploading ? null : _handleUploadEbook,
            icon: _isUploading
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.add_rounded),
          ),
          IconButton(
            tooltip: _searching ? 'Close search' : 'Search your library',
            onPressed: _toggleSearch,
            icon: Icon(
                _searching ? Icons.close_rounded : Icons.search_rounded),
          ),
        ],
      ),
    );
  }

  /// The novel most recently read on *any* device (server timestamps only,
  /// so the device clock never decides), with its exact paragraph.
  /// Unacknowledged local entries (null timestamp) count as newest: they are
  /// what the user is doing right now on this device.
  (Novel, ReadingPosition)? _mostRecent(
      List<Novel> novels, Map<String, ReadingPosition> positions) {
    (Novel, ReadingPosition)? best;
    bool newer(ReadingPosition a, ReadingPosition b) {
      if (a.updatedAt == null) return b.updatedAt != null;
      if (b.updatedAt == null) return false;
      return a.updatedAt!.isAfter(b.updatedAt!);
    }

    for (final n in novels) {
      final p = positions[n.slug];
      if (p == null) continue;
      if (best == null || newer(p, best.$2)) best = (n, p);
    }
    return best;
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(libraryNovelsProvider);
    final progress = ref.watch(progressProvider);
    final lumen = ref.watch(lumenEnabledProvider);
    final novels = async.valueOrNull ?? const <Novel>[];

    final holdsBack = _selecting || _searching;
    BackGuard.held = holdsBack;
    return PopScope(
      // Tells Android that Back is handled here while selecting or searching.
      // The listener does it: go_router never asks the first page of a tab.
      canPop: !holdsBack,
      child: BackButtonListener(
        onBackButtonPressed: _onBack,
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
            else if (lumen)
              _lumenHeader()
            else
              Padding(
                padding: const EdgeInsets.fromLTRB(
                    AppSpace.gutter, AppSpace.xl, AppSpace.md, AppSpace.md),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(_greeting(), style: AppText.overline),
                          const SizedBox(height: AppSpace.xs),
                          Text('Library',
                              style:
                                  Theme.of(context).textTheme.headlineMedium),
                        ],
                      ),
                    ),
                    LibraryOrderButton(filter: _filter, onFilter: _setFilter),
                    IconButton.filledTonal(
                      tooltip: 'Add an EPUB',
                      onPressed: _isUploading ? null : _handleUploadEbook,
                      icon: _isUploading
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child:
                                  CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.add),
                    ),
                  ],
                ),
              ),
            if (novels.isNotEmpty && (!lumen || _searching))
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: AppSpace.gutter),
                child: TextField(
                  controller: _search,
                  autofocus: lumen,
                  decoration: InputDecoration(
                    hintText: 'Search your library',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: _search.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Clear search',
                            onPressed: _clearSearch,
                            icon: const Icon(Icons.cancel_rounded, size: 20),
                          ),
                  ),
                  onChanged: (v) =>
                      setState(() => _query = v.toLowerCase().trim()),
                ),
              ),
            const SizedBox(height: 8),
            Expanded(
              child: async.when(
                skipError: _keepOnError,
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, _) => _MessageState(
                  icon: Icons.cloud_off_outlined,
                  title: "Couldn't reach your library",
                  body: '${loadErrorText(e)} Downloaded chapters still play '
                      'from the Downloads tab.',
                  action: FilledButton(
                    onPressed: () => ref.invalidate(libraryNovelsProvider),
                    child: const Text('Try again'),
                  ),
                ),
                data: (novels) {
                  final shown = arrangeLibrary(novels, progress,
                      sort: ref.watch(librarySortProvider), filter: _filter);
                  final filtered = _query.isEmpty
                      ? shown
                      : shown.where((n) {
                          final t = n.title.toLowerCase();
                          final a = (n.author ?? '').toLowerCase();
                          return t.contains(_query) || a.contains(_query);
                        }).toList();

                  if (novels.isEmpty) {
                    return _MessageState(
                      icon: Icons.auto_stories_outlined,
                      title: 'Your shelf is empty',
                      body: 'Add any EPUB and it becomes an audiobook you '
                          'can read along with — dialogue gets its own voice.',
                      action: FilledButton.icon(
                        onPressed: _isUploading ? null : _handleUploadEbook,
                        icon: const Icon(Icons.upload_file),
                        label: Text(
                            _isUploading ? 'Uploading…' : 'Add an EPUB'),
                      ),
                    );
                  }
                  if (filtered.isEmpty) {
                    return _MessageState(
                      icon: Icons.search_off,
                      title: 'No matches',
                      body: [
                        'Nothing',
                        _filter == LibraryFilter.all
                            ? 'in your library'
                            : 'under "${_filter.label}"',
                        _query.isEmpty ? 'yet.' : 'matches "$_query".',
                      ].join(' '),
                      action: _filter == LibraryFilter.all
                          ? null
                          : FilledButton(
                              onPressed: () => _setFilter(LibraryFilter.all),
                              child: const Text('Show all books'),
                            ),
                    );
                  }
                  final resume = _query.isEmpty &&
                          !_selecting &&
                          _filter == LibraryFilter.all
                      ? _mostRecent(novels, progress)
                      : null;

                  // Progress too, so badges update immediately.
                  Future<void> refresh() async {
                    ref.invalidate(aiStatusProvider);
                    ref.invalidate(aiAnalysisProvider);
                    _keepOnError = true;
                    try {
                      await Future.wait([
                        ref.refresh(libraryNovelsProvider.future),
                        ref
                            .read(progressProvider.notifier)
                            .refresh(force: true),
                      ]);
                    } catch (e) {
                      if (!mounted) return;
                      _showMessage("Couldn't refresh. ${loadErrorText(e)}");
                    }
                  }

                  if (lumen) {
                    return LumenLibraryView(
                      books: filtered,
                      resume: resume,
                      selecting: _selecting,
                      selected: _selected,
                      onOpen: _openNovel,
                      onSelect: (n) => n.isOwner && !_isDeleting
                          ? () => _toggleSelected(n)
                          : null,
                      onRefresh: refresh,
                      filter: _filter,
                      onFilter: _setFilter,
                    );
                  }

                  return RefreshIndicator(
                    onRefresh: refresh,
                    child: ListView.builder(
                      padding: const EdgeInsets.only(bottom: 100),
                      itemCount: filtered.length + (resume != null ? 1 : 0),
                      itemBuilder: (_, rawIndex) {
                        if (resume != null && rawIndex == 0) {
                          return _ContinueHero(
                            novel: resume.$1,
                            position: resume.$2,
                          );
                        }
                        final i = resume != null ? rawIndex - 1 : rawIndex;
                        final n = filtered[i];
                        final lastChapter = progress[n.slug]?.chapter;
                        return _NovelCard(
                          novel: n,
                          lastChapter: lastChapter,
                          selecting: _selecting,
                          selected: _selected.contains(n.slug),
                          onLongPress: n.isOwner && !_isDeleting
                              ? () => _toggleSelected(n)
                              : null,
                          onTap: () => _openNovel(n),
                        );
                      },
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      )),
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
  static const _coverWidth = 64.0;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final total = novel.chapterCount;
    final fraction = (lastChapter != null && total != null && total > 0)
        ? (lastChapter! / total).clamp(0.0, 1.0)
        : null;
    return Card(
      color: selected
          ? AppColors.primary.withValues(alpha: 0.08)
          : Colors.transparent,
      margin: const EdgeInsets.symmetric(horizontal: AppSpace.sm, vertical: 2),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.card),
        side: selected
            ? BorderSide(color: scheme.primary, width: 1.5)
            : BorderSide.none,
      ),
      child: Semantics(
        button: true,
        selected: selecting ? selected : null,
        child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        borderRadius: BorderRadius.circular(AppRadius.card),
        child: Padding(
          padding: const EdgeInsets.all(AppSpace.md),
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
              BookCover(
                  slug: novel.slug, title: novel.title, width: _coverWidth),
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
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: AppColors.textMuted,
                          fontSize: 13,
                        ),
                      ),
                    ],
                    const SizedBox(height: AppSpace.md),
                    Text(
                      lastChapter != null
                          ? 'Chapter $lastChapter${total != null ? ' of $total' : ''}'
                          : '${total ?? "?"} chapters · not started',
                      style: const TextStyle(
                        color: AppColors.textMuted,
                        fontSize: 12,
                      ),
                    ),
                    if (fraction != null) ...[
                      const SizedBox(height: 6),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(2),
                        child: LinearProgressIndicator(
                          value: fraction,
                          minHeight: 3,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      )),
    );
  }
}

/// Centered icon + title + body (+ optional action) for empty / error states.
class _MessageState extends StatelessWidget {
  const _MessageState({
    required this.icon,
    required this.title,
    required this.body,
    this.action,
  });
  final IconData icon;
  final String title;
  final String body;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.xxl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 40, color: AppColors.primary),
            const SizedBox(height: AppSpace.lg),
            Text(title,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: AppSpace.sm),
            Text(body,
                textAlign: TextAlign.center,
                style: const TextStyle(
                    color: AppColors.textMuted, height: 1.45)),
            if (action != null) ...[
              const SizedBox(height: AppSpace.xl),
              action!,
            ],
          ],
        ),
      ),
    );
  }
}

/// One-tap resume: cover, chapter, the last sentence heard, and a play
/// button that resumes audio at that exact paragraph. Tapping the card opens
/// the reader scrolled to the same spot.
class _ContinueHero extends ConsumerWidget {
  const _ContinueHero({required this.novel, required this.position});
  final Novel novel;
  final ReadingPosition position;

  // Placeholder title: the reader / coordinator replace it with the real one
  // from the chapter content response.
  Chapter get _chapter => Chapter(
        chapterNumber: position.chapter,
        chapterTitle: 'Chapter ${position.chapter}',
      );

  /// Index to resume at. Null (start of chapter) → the first paragraph.
  int get _paragraph => position.paragraph ?? 0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isLoaded = ref.watch(audioStateProvider.select((s) =>
        s.novel?.slug == novel.slug &&
        s.chapter?.chapterNumber == position.chapter &&
        s.currentIndex != null));
    final isPlaying = ref.watch(audioStateProvider.select((s) => s.isPlaying));

    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppSpace.lg, AppSpace.md, AppSpace.lg, AppSpace.lg),
      child: Material(
        color: AppColors.cardDark,
        borderRadius: BorderRadius.circular(AppRadius.card),
        clipBehavior: Clip.antiAlias,
        child: Semantics(
          button: true,
          hint: 'Opens the text',
          child: InkWell(
          onTap: () => context.push(
            '/reader',
            extra: ReaderArgs(
              novel: novel,
              chapter: _chapter,
              startParagraph: _paragraph,
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(AppSpace.lg),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                BookCover(slug: novel.slug, title: novel.title, width: 72),
                const SizedBox(width: AppSpace.lg),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('CONTINUE LISTENING',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.0,
                            color: AppColors.primary,
                          )),
                      const SizedBox(height: 6),
                      Text(novel.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 17, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 2),
                      Text(
                        (position.paragraph ?? 0) > 0
                            ? 'Chapter ${position.chapter} · paragraph ${position.paragraph}'
                            : 'Chapter ${position.chapter}',
                        style: const TextStyle(
                            fontSize: 12, color: AppColors.textMuted),
                      ),
                      if (!isLoaded)
                        Padding(
                          padding: const EdgeInsets.only(top: AppSpace.sm),
                          child: RecapChip(
                            novel: novel,
                            resumeChapter: position.chapter,
                            resumeParagraph: _paragraph,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpace.sm),
                IconButton.filled(
                  tooltip: isLoaded && isPlaying ? 'Pause' : 'Resume',
                  iconSize: 28,
                  icon: Icon(isLoaded && isPlaying
                      ? Icons.pause_rounded
                      : Icons.play_arrow_rounded),
                  onPressed: () {
                    final coord = ref.read(playbackCoordinatorProvider);
                    if (isLoaded) {
                      coord.toggle();
                    } else {
                      final messenger = ScaffoldMessenger.of(context);
                      coord
                          .playChapterParagraph(
                            novel: novel,
                            chapter: _chapter,
                            paragraphIndex: _paragraph,
                          )
                          .catchError((Object _) {
                        messenger.showSnackBar(const SnackBar(
                          content: Text("Couldn't load that chapter. "
                              'Check your connection and try again.'),
                        ));
                      });
                    }
                  },
                ),
              ],
            ),
          ),
        )),
      ),
    );
  }
}
