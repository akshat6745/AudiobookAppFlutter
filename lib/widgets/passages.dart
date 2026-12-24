import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../lumen/removal_fade.dart';
import '../lumen/lumen_fx.dart';
import '../lumen/lumen_settings.dart';
import '../models/chapter.dart';
import '../providers/audio_providers.dart';
import '../models/novel.dart';
import '../models/saved_passage.dart';
import '../providers/passages_provider.dart';
import '../theme/app_theme.dart';
import 'book_cover.dart';

/// Long-press menu for a reader paragraph.
Future<void> showParagraphActions(
  BuildContext context, {
  required Novel novel,
  required Chapter chapter,
  required int readerIndex,
  required String text,
  required VoidCallback onListen,
}) {
  return showModalBottomSheet<void>(
    context: context,
    builder: (sheetCtx) => Consumer(builder: (ctx, ref, _) {
      final notifier = ref.read(passagesProvider(novel.slug).notifier);
      final passages = ref.watch(passagesProvider(novel.slug));
      final saved = passages.valueOrNull?.firstWhereOrNullSafe((pp) =>
          pp.chapterNumber == chapter.chapterNumber &&
          pp.readerIndex == readerIndex);
      final messenger = ScaffoldMessenger.of(context);

      return SafeArea(
        // Scrolls on a sideways phone and with large text.
        child: SingleChildScrollView(child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
              child: Text(
                text,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: AppText.serifFamily,
                  fontFamilyFallback: AppText.serifFallback,
                  fontStyle: FontStyle.italic,
                  color: AppColors.textDark.withValues(alpha: 0.8),
                  height: 1.45,
                ),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.headphones_rounded),
              title: const Text('Listen from here'),
              onTap: () {
                Navigator.of(sheetCtx).pop();
                onListen();
              },
            ),
            ListTile(
              leading: Icon(
                saved != null
                    ? Icons.bookmark_remove_outlined
                    : Icons.bookmark_add_outlined,
                color: Theme.of(context).colorScheme.primary,
              ),
              title: Text(saved != null ? 'Remove saved passage' : 'Save passage'),
              onTap: () async {
                // Read before the sheet (and this Consumer) goes away.
                final lumen = ref.read(lumenSettingsProvider);
                final narrating = ref.read(audioStateProvider).isPlaying;
                Navigator.of(sheetCtx).pop();
                try {
                  if (saved != null) {
                    await notifier.remove(saved.id);
                    messenger.showSnackBar(
                        const SnackBar(content: Text('Passage removed')));
                  } else {
                    await notifier.save(chapter.chapterNumber, readerIndex, text);
                    if (lumen.enabled) {
                      if (lumen.haptics) LumenHaptics.land();
                      if (lumen.sound) LumenSounds.tink(narrating: narrating);
                    }
                    messenger.showSnackBar(const SnackBar(
                        content: Text('Saved to this book\'s passages')));
                  }
                } catch (_) {
                  messenger.showSnackBar(const SnackBar(
                      content: Text("Couldn't reach the server. Try again.")));
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.ios_share_rounded),
              title: const Text('Share as image'),
              onTap: () {
                Navigator.of(sheetCtx).pop();
                showQuoteShare(context,
                    novel: novel, chapter: chapter, text: text);
              },
            ),
            ListTile(
              leading: const Icon(Icons.copy_rounded),
              title: const Text('Copy text'),
              onTap: () async {
                Navigator.of(sheetCtx).pop();
                await Clipboard.setData(ClipboardData(
                    text: '“$text”\n— ${novel.title}'
                        '${novel.author != null ? ', ${novel.author}' : ''}'));
                messenger.showSnackBar(
                    const SnackBar(content: Text('Copied')));
              },
            ),
            const SizedBox(height: AppSpace.sm),
          ],
        )),
      );
    }),
  );
}

extension _FirstWhere<T> on List<T> {
  T? firstWhereOrNullSafe(bool Function(T) test) {
    for (final e in this) {
      if (test(e)) return e;
    }
    return null;
  }
}

/// Preview of the quote card with a Share button. The card is rendered from
/// the preview itself (RepaintBoundary), so what you see is what is shared.
Future<void> showQuoteShare(
  BuildContext context, {
  required Novel novel,
  required Chapter chapter,
  required String text,
}) {
  final boundaryKey = GlobalKey();
  return showDialog<void>(
    context: context,
    builder: (ctx) {
      var sharing = false;
      return StatefulBuilder(
        builder: (ctx, setState) => Dialog(
          insetPadding: const EdgeInsets.all(AppSpace.lg),
          child: Padding(
            padding: const EdgeInsets.all(AppSpace.lg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // The same picture on every phone, shown smaller where it
                // doesn't fit.
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: RepaintBoundary(
                      key: boundaryKey,
                      child: SizedBox(
                        width: 320,
                        child: MediaQuery.withNoTextScaling(
                          child: QuoteCard(
                              novel: novel, chapter: chapter, text: text),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: AppSpace.lg),
                Row(
                  children: [
                    Expanded(
                      child: TextButton(
                        onPressed: () => Navigator.of(ctx).pop(),
                        child: const Text('Close'),
                      ),
                    ),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: sharing
                            ? null
                            : () async {
                                setState(() => sharing = true);
                                final messenger = ScaffoldMessenger.of(context);
                                try {
                                  await _shareBoundary(boundaryKey, novel);
                                } catch (_) {
                                  messenger.showSnackBar(const SnackBar(
                                      content: Text("Couldn't create the image.")));
                                } finally {
                                  if (ctx.mounted) {
                                    setState(() => sharing = false);
                                  }
                                }
                              },
                        icon: const Icon(Icons.ios_share_rounded, size: 18),
                        label: const Text('Share'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

Future<void> _shareBoundary(GlobalKey key, Novel novel) async {
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await boundary.toImage(pixelRatio: 3);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  final dir = await getTemporaryDirectory();
  final file = File(p.join(dir.path, 'quote-${novel.slug}.png'));
  await file.writeAsBytes(bytes!.buffer.asUint8List(), flush: true);
  await SharePlus.instance.share(ShareParams(
    files: [XFile(file.path, mimeType: 'image/png')],
    text: '${novel.title}${novel.author != null ? ' — ${novel.author}' : ''}',
  ));
}

/// The shareable image: a typographic quote card in the app's palette.
class QuoteCard extends StatelessWidget {
  const QuoteCard({
    super.key,
    required this.novel,
    required this.chapter,
    required this.text,
  });

  final Novel novel;
  final Chapter chapter;
  final String text;

  @override
  Widget build(BuildContext context) {
    final clean = text.trim();
    final size = clean.length <= 160
        ? 22.0
        : clean.length <= 360
            ? 18.0
            : 15.0;
    return AspectRatio(
      aspectRatio: 4 / 5,
      child: Container(
        padding: const EdgeInsets.all(AppSpace.xl),
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF231C17), AppColors.bgDark],
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('“',
                style: TextStyle(
                  fontFamily: AppText.serifFamily,
                  fontFamilyFallback: AppText.serifFallback,
                  fontSize: 56,
                  height: 0.9,
                  color: AppColors.primary,
                )),
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: LayoutBuilder(
                  builder: (_, box) => Text(
                    clean,
                    // As many whole lines as fit, then "…".
                    maxLines: math.max(1, box.maxHeight ~/ (size * 1.5)),
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: AppText.serifFamily,
                      fontFamilyFallback: AppText.serifFallback,
                      fontSize: size,
                      height: 1.5,
                      color: AppColors.textDark,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: AppSpace.lg),
            Row(
              children: [
                BookCover(slug: novel.slug, title: novel.title, width: 36),
                const SizedBox(width: AppSpace.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(novel.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textDark)),
                      Text(
                        [
                          if (novel.author != null) novel.author!,
                          'Chapter ${chapter.chapterNumber}',
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 12, color: AppColors.textMuted),
                      ),
                    ],
                  ),
                ),
                const Text('Speaking Books',
                    style: TextStyle(
                        fontSize: 11,
                        letterSpacing: 0.6,
                        color: AppColors.primary)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// All saved passages for a book; tap one to jump to it in the reader.
Future<void> showSavedPassagesSheet(
  BuildContext context, {
  required Novel novel,
  required void Function(SavedPassage) onOpen,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (sheetCtx) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.7,
      maxChildSize: 0.95,
      builder: (_, controller) => Consumer(builder: (ctx, ref, _) {
        final async = ref.watch(passagesProvider(novel.slug));
        return async.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (_, __) => Center(
            child: TextButton(
              onPressed: () =>
                  ref.read(passagesProvider(novel.slug).notifier).refresh(),
              child: const Text("Couldn't load passages. Tap to retry."),
            ),
          ),
          data: (list) => list.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(AppSpace.xxl),
                    child: Text(
                      'No saved passages yet.\nLong-press any paragraph in '
                      'the reader to save it.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppColors.textMuted, height: 1.5),
                    ),
                  ),
                )
              : ListView.separated(
                  controller: controller,
                  padding: const EdgeInsets.fromLTRB(
                      AppSpace.gutter, 0, AppSpace.gutter, AppSpace.xxl),
                  itemCount: list.length + 1,
                  separatorBuilder: (_, __) => const Divider(),
                  itemBuilder: (_, i) {
                    if (i == 0) {
                      return Padding(
                        padding: const EdgeInsets.only(bottom: AppSpace.md),
                        child: Text('Saved passages · ${list.length}',
                            style: const TextStyle(
                                fontSize: 18, fontWeight: FontWeight.w600)),
                      );
                    }
                    final passage = list[i - 1];
                    return RemovalFade(
                      id: 'passage:${passage.id}',
                      child: ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        passage.text,
                        maxLines: 4,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontFamily: AppText.serifFamily,
                          fontFamilyFallback: AppText.serifFallback,
                          fontSize: 14,
                          height: 1.5,
                        ),
                      ),
                      subtitle: Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text('Chapter ${passage.chapterNumber}',
                            style: TextStyle(
                                fontSize: 12,
                                color: Theme.of(context).colorScheme.primary)),
                      ),
                      trailing: IconButton(
                        tooltip: 'Remove',
                        icon: const Icon(Icons.bookmark_remove_outlined),
                        onPressed: () async {
                          final notifier =
                              ref.read(passagesProvider(novel.slug).notifier);
                          final id = 'passage:${passage.id}';
                          await RemovalFade.out([id]);
                          await notifier.remove(passage.id).catchError((Object _) {
                            RemovalFade.restore([id]);
                          });
                        },
                      ),
                      onTap: () {
                        Navigator.of(sheetCtx).pop();
                        onOpen(passage);
                      },
                    ));
                  },
                ),
        );
      }),
    ),
  );
}
