import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// How much of the screen's bottom edge the floating player covers (the
/// mini player, or the Lumen dock), measured from the bottom of the screen
/// and including the safe-area inset; 0 while neither is showing. Bottom
/// controls (the chapter list's page bar) sit just above it, so they are
/// never hidden behind the player whatever its size (two-tier dock, large
/// text, sleep-timer row).
final ValueNotifier<double> bottomPlayerHeight = ValueNotifier(0);

final _live = <_RenderReportHeight>{};

void _publish() {
  var h = 0.0;
  for (final r in _live) {
    if (r.hasSize && r.size.height > h) h = r.size.height;
  }
  if (bottomPlayerHeight.value != h) bottomPlayerHeight.value = h;
}

void _publishLater() {
  // Never notify listeners during layout: they rebuild.
  SchedulerBinding.instance.addPostFrameCallback((_) => _publish());
  SchedulerBinding.instance.ensureVisualUpdate();
}

/// Wrap the bottom-aligned player in this to publish its height.
class ReportBottomPlayerHeight extends SingleChildRenderObjectWidget {
  const ReportBottomPlayerHeight({super.key, required Widget super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderReportHeight();
}

class _RenderReportHeight extends RenderProxyBox {
  double _last = -1;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _live.add(this);
  }

  @override
  void detach() {
    _live.remove(this);
    _publishLater();
    super.detach();
  }

  @override
  void performLayout() {
    super.performLayout();
    if (size.height != _last) {
      _last = size.height;
      _publishLater();
    }
  }
}

@visibleForTesting
void resetBottomPlayerHeight() {
  _live.clear();
  bottomPlayerHeight.value = 0;
}
