import 'package:flutter/material.dart';

/// Fades an item out before it is removed. Callers fade by id first, e.g.
/// `await RemovalFade.out(['book:$slug']);`, then delete it.
class RemovalFade extends StatefulWidget {
  const RemovalFade({super.key, required this.id, required this.child});
  final String id;
  final Widget child;

  static const _duration = Duration(milliseconds: 180);
  static final _live = <String, _RemovalFadeState>{};

  /// Fades every mounted item with one of [ids]. Unknown ids are ignored.
  static Future<void> out(Iterable<String> ids) async {
    var any = false;
    for (final id in ids) {
      final s = _live[id];
      if (s == null) continue;
      any = true;
      s._set(true);
    }
    if (any) await Future<void>.delayed(_duration);
  }

  /// Brings back items whose removal failed.
  static void restore(Iterable<String> ids) {
    for (final id in ids) {
      _live[id]?._set(false);
    }
  }

  @override
  State<RemovalFade> createState() => _RemovalFadeState();
}

class _RemovalFadeState extends State<RemovalFade> {
  bool _gone = false;

  void _set(bool gone) {
    if (mounted) setState(() => _gone = gone);
  }

  @override
  void initState() {
    super.initState();
    RemovalFade._live[widget.id] = this;
  }

  @override
  void didUpdateWidget(RemovalFade old) {
    super.didUpdateWidget(old);
    if (old.id == widget.id) return;
    // This slot now shows another item.
    _gone = false;
    if (RemovalFade._live[old.id] == this) RemovalFade._live.remove(old.id);
    RemovalFade._live[widget.id] = this;
  }

  @override
  void dispose() {
    if (RemovalFade._live[widget.id] == this) {
      RemovalFade._live.remove(widget.id);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedOpacity(
        opacity: _gone ? 0 : 1,
        duration: RemovalFade._duration,
        child: widget.child,
      );
}
