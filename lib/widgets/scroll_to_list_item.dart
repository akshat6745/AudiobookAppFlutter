import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Centres item [index] of a lazily built list of uneven items.
///
/// A far-away item isn't built yet, so there's nothing to scroll to.
/// Estimate its offset from the nearest built item (real position + average
/// height for the gap), jump there, let the list build, and repeat until it
/// exists; then centre it exactly.
///
/// In an uneven list the estimates can jump back and forth past the item for
/// ever. So every jump also narrows the range it
/// can be in, and an estimate outside that range is replaced by its middle.
Future<void> scrollToListItem(
  ScrollController scroll,
  Map<int, GlobalKey> keys,
  int index,
) async {
  var low = double.negativeInfinity, high = double.infinity;
  for (var attempt = 0; attempt < 24; attempt++) {
    if (!scroll.hasClients) return;
    final ctx = keys[index]?.currentContext;
    if (ctx != null) {
      // ignore: use_build_context_synchronously
      await Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 300),
        alignment: 0.5,
      );
      return;
    }
    final position = scroll.position;
    var total = 0.0, count = 0;
    double? anchorOffset;
    var anchorIndex = 0;
    var best = 1 << 30;
    keys.forEach((i, k) {
      final box = k.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.hasSize || !box.attached) return;
      total += box.size.height;
      count++;
      final d = (i - index).abs();
      final viewport = RenderAbstractViewport.maybeOf(box);
      if (d >= best || viewport == null) return;
      best = d;
      anchorIndex = i;
      anchorOffset = viewport.getOffsetToReveal(box, 0).offset;
    });
    final average = count == 0 ? 100.0 : total / count;
    var to = (anchorOffset ?? 0) +
        (index - anchorIndex) * average -
        position.viewportDimension / 2 +
        average / 2;
    if (anchorOffset == null) {
      // Overshot the end of the list: nothing is built there, and only now
      // is the real end known.
      high = math.min(high, position.pixels);
      to = position.maxScrollExtent;
    } else if (anchorIndex < index) {
      low = math.max(low, position.pixels);
    } else {
      high = math.min(high, position.pixels);
    }
    if (low.isFinite && high.isFinite && (to <= low || to >= high)) {
      to = (low + high) / 2;
    }
    scroll.jumpTo(to.clamp(0.0, position.maxScrollExtent));
    await WidgetsBinding.instance.endOfFrame;
  }
}
