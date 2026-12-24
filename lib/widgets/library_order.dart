import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/novel.dart';
import '../providers/progress_providers.dart';
import '../services/storage.dart';

enum LibrarySort {
  library('Library order'),
  recent('Recently read'),
  title('Title'),
  author('Author');

  const LibrarySort(this.label);
  final String label;
}

enum LibraryFilter {
  all('All books'),
  started('Started'),
  notStarted('Not started'),
  mine('My uploads');

  const LibraryFilter(this.label);
  final String label;
}

/// The order of the shelf, kept on the phone.
class LibrarySortNotifier extends StateNotifier<LibrarySort> {
  LibrarySortNotifier() : super(LibrarySort.library) {
    _load();
  }

  bool _chosen = false;

  Future<void> _load() async {
    final name = await Storage.getString(StorageKeys.librarySort);
    if (!mounted || _chosen) return;
    state = LibrarySort.values.asNameMap()[name] ?? state;
  }

  Future<void> choose(LibrarySort next) {
    _chosen = true;
    state = next;
    return Storage.setString(StorageKeys.librarySort, next.name);
  }
}

final librarySortProvider =
    StateNotifierProvider<LibrarySortNotifier, LibrarySort>(
        (_) => LibrarySortNotifier());

/// Newest first. No server time means written on this phone just now.
int compareRecentFirst(ReadingPosition a, ReadingPosition b) {
  if (a.updatedAt == null) return b.updatedAt == null ? 0 : -1;
  if (b.updatedAt == null) return 1;
  return b.updatedAt!.compareTo(a.updatedAt!);
}

/// The books [filter] lets through, in the order of [sort]. Books that
/// compare equal keep the server's order.
List<Novel> arrangeLibrary(
  List<Novel> novels,
  Map<String, ReadingPosition> positions, {
  required LibrarySort sort,
  required LibraryFilter filter,
}) {
  final books = [
    for (final n in novels)
      if (switch (filter) {
        LibraryFilter.all => true,
        LibraryFilter.started => positions.containsKey(n.slug),
        LibraryFilter.notStarted => !positions.containsKey(n.slug),
        LibraryFilter.mine => n.isOwner,
      })
        n,
  ];
  if (sort == LibrarySort.library) return books;

  int byTitle(Novel a, Novel b) =>
      a.title.toLowerCase().compareTo(b.title.toLowerCase());
  // Books without the thing sorted by go last.
  int lastIfNull<T>(T? a, T? b, int Function(T, T) compare) => a == null
      ? (b == null ? 0 : 1)
      : b == null
          ? -1
          : compare(a, b);
  String? author(Novel n) {
    final a = n.author?.trim().toLowerCase();
    return a == null || a.isEmpty ? null : a;
  }

  int compare(Novel a, Novel b) => switch (sort) {
        LibrarySort.library => 0,
        LibrarySort.recent => lastIfNull(
            positions[a.slug], positions[b.slug], compareRecentFirst),
        LibrarySort.title => byTitle(a, b),
        LibrarySort.author =>
          switch (lastIfNull(author(a), author(b), (x, y) => x.compareTo(y))) {
            0 => byTitle(a, b),
            final c => c,
          },
      };
  // List.sort may swap equal books.
  final indexed = books.indexed.toList()
    ..sort((a, b) {
      final c = compare(a.$2, b.$2);
      return c != 0 ? c : a.$1.compareTo(b.$1);
    });
  return [for (final (_, n) in indexed) n];
}

/// One button for both: how the shelf is ordered and what is on it. The icon
/// takes the accent colour while a filter hides books.
class LibraryOrderButton extends ConsumerWidget {
  const LibraryOrderButton({
    super.key,
    required this.filter,
    required this.onFilter,
    this.enabled = true,
  });

  final LibraryFilter filter;
  final ValueChanged<LibraryFilter> onFilter;

  /// Off while books are being picked, or a picked one could drop out of
  /// sight and still be deleted.
  final bool enabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sort = ref.watch(librarySortProvider);
    PopupMenuItem<Enum> heading(String text) => PopupMenuItem(
          enabled: false,
          height: 32,
          child: Text(text, style: const TextStyle(fontSize: 13)),
        );
    PopupMenuItem<Enum> option(Enum value, String label, bool chosen) =>
        CheckedPopupMenuItem(
            value: value, checked: chosen, child: Text(label));
    return PopupMenuButton<Enum>(
      tooltip: 'Sort and filter',
      enabled: enabled,
      icon: Icon(
        Icons.tune_rounded,
        color: filter == LibraryFilter.all
            ? null
            : Theme.of(context).colorScheme.primary,
      ),
      onSelected: (v) {
        if (v is LibrarySort) ref.read(librarySortProvider.notifier).choose(v);
        if (v is LibraryFilter) onFilter(v);
      },
      itemBuilder: (_) => [
        heading('Sort by'),
        for (final s in LibrarySort.values) option(s, s.label, s == sort),
        const PopupMenuDivider(),
        heading('Show'),
        for (final f in LibraryFilter.values) option(f, f.label, f == filter),
      ],
    );
  }
}
