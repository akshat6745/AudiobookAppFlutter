import 'dart:math';

import 'package:audiobook_app/widgets/scroll_to_list_item.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('finds any paragraph from anywhere in an uneven chapter',
      (t) async {
    final missed = <String>[];
    for (var seed = 0; seed < 8; seed++) {
      // Runs of one-line dialogue between very long paragraphs.
      final r = Random(seed);
      final heights = <double>[
        for (var run = 0; run < 12; run++)
          ...List.filled(
              r.nextInt(8) + 1, run.isEven ? 60.0 : 500.0 + r.nextInt(900)),
      ];
      final keys = {
        for (var i = 0; i < heights.length; i++) i: GlobalKey(),
      };
      final scroll = ScrollController();
      await t.pumpWidget(MaterialApp(
        home: ListView.builder(
          key: ValueKey(seed),
          controller: scroll,
          itemCount: heights.length,
          itemBuilder: (_, i) => SizedBox(key: keys[i], height: heights[i]),
        ),
      ));
      for (var n = 0; n < 40; n++) {
        final target = r.nextInt(heights.length);
        var done = false;
        scrollToListItem(scroll, keys, target).then((_) => done = true);
        for (var f = 0; f < 80 && !done; f++) {
          t.binding.scheduleFrame();
          await t.pump(const Duration(milliseconds: 16));
        }
        final box =
            keys[target]!.currentContext?.findRenderObject() as RenderBox?;
        final top = box?.localToGlobal(Offset.zero).dy;
        if (top == null || top >= 600 || top + box!.size.height <= 0) {
          missed.add('seed $seed → $target');
        }
      }
      await t.pumpWidget(const SizedBox());
      scroll.dispose();
    }
    expect(missed, isEmpty);
  });
}
