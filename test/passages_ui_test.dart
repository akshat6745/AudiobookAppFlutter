import 'dart:io';

import 'package:audiobook_app/lumen/lumen_root.dart';
import 'package:audiobook_app/models/chapter.dart';
import 'package:audiobook_app/models/novel.dart';
import 'package:audiobook_app/theme/app_theme.dart';
import 'package:audiobook_app/widgets/passages.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

Novel _novel(String title) => Novel(
      id: 'b',
      title: title,
      author: 'A',
      chapterCount: 9,
      source: NovelSource.cloudflareD1,
      slug: 'b',
      description: null,
      isPublic: true,
    );
const _chapter = Chapter(chapterNumber: 3, chapterTitle: 'Three');
final _long = List.generate(60, (i) => 'word$i and more').join(' ');

/// The normal test font is far wider than the phone's.
Future<void> _loadFonts() async {
  final bytes = File('${Platform.environment['FLUTTER_ROOT']}'
          '/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf')
      .readAsBytesSync();
  for (final family in ['Roboto', AppText.serifFamily]) {
    await (FontLoader(family)..addFont(Future.value(ByteData.sublistView(bytes))))
        .load();
  }
}

/// The long-press menu, the quote picture and covers without a picture.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_loadFonts);

  Future<void> open(WidgetTester t, Size size,
      Future<void> Function(BuildContext) show, {double text = 1}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    t.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    // path_provider, for the cover's picture cache.
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (_) async => '/nowhere');
    await t.pumpWidget(ProviderScope(
      child: MaterialApp(
        theme: buildLumenTheme(),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => show(context),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await t.tap(find.text('open'));
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  const sizes = {
    'upright': Size(360, 740),
    'sideways': Size(740, 360),
  };
  for (final MapEntry(key: name, value: size) in sizes.entries) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('long-press menu, $name, text ${scale}x: all of it reachable',
          (t) async {
        await open(
            t,
            size,
            text: scale,
            (c) => showParagraphActions(c,
                novel: _novel('Book'),
                chapter: _chapter,
                readerIndex: 1,
                text: _long,
                onListen: () {}));
        expect(t.takeException(), isNull);
        await t.ensureVisible(find.text('Copy text'));
        await t.pump();
        expect(t.getRect(find.text('Copy text')).bottom,
            lessThanOrEqualTo(size.height));
      });

      testWidgets('quote picture, $name, text ${scale}x: whole, with its button',
          (t) async {
        await open(
            t,
            size,
            text: scale,
            (c) => showQuoteShare(c,
                novel: _novel('Book'), chapter: _chapter, text: _long));
        expect(t.takeException(), isNull);
        expect(t.getRect(find.text('Share')).bottom,
            lessThanOrEqualTo(size.height));
        // The text ends with "…" instead of being cut through a line.
        final quote = t.renderObject<RenderParagraph>(find.descendant(
            of: find.text(_long), matching: find.byType(RichText)));
        expect(quote.didExceedMaxLines, isTrue);
        final laidOut = TextPainter(
          text: quote.text,
          textDirection: TextDirection.ltr,
          textScaler: quote.textScaler,
          maxLines: quote.maxLines,
          ellipsis: '…',
        )..layout(maxWidth: quote.constraints.maxWidth);
        expect(laidOut.height, lessThanOrEqualTo(quote.size.height + 0.5));
      });
    }
  }
}
