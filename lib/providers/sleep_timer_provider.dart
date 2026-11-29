import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'playback_coordinator.dart';

enum SleepTimerMode { off, duration, endOfChapter }

class SleepTimerState {
  final SleepTimerMode mode;

  /// Wall-clock deadline for [SleepTimerMode.duration]; null otherwise.
  final DateTime? endsAt;

  const SleepTimerState({this.mode = SleepTimerMode.off, this.endsAt});

  bool get isActive => mode != SleepTimerMode.off;

  Duration? remaining([DateTime? now]) {
    final end = endsAt;
    if (end == null) return null;
    final left = end.difference(now ?? DateTime.now());
    return left.isNegative ? Duration.zero : left;
  }
}

/// Sleep timer. Duration mode pauses when the deadline passes; end-of-chapter
/// mode is enforced by [PlaybackCoordinator] at the chapter boundary (it calls
/// [consumeEndOfChapter] instead of loading the next chapter).
class SleepTimerNotifier extends StateNotifier<SleepTimerState> {
  SleepTimerNotifier(this._onExpire) : super(const SleepTimerState());

  final Future<void> Function() _onExpire;
  Timer? _timer;

  static const presets = [
    Duration(minutes: 15),
    Duration(minutes: 30),
    Duration(minutes: 45),
    Duration(minutes: 60),
  ];

  void setDuration(Duration d) {
    _timer?.cancel();
    _timer = Timer(d, _expire);
    state = SleepTimerState(
      mode: SleepTimerMode.duration,
      endsAt: DateTime.now().add(d),
    );
  }

  void setEndOfChapter() {
    _timer?.cancel();
    _timer = null;
    state = const SleepTimerState(mode: SleepTimerMode.endOfChapter);
  }

  void cancel() {
    _timer?.cancel();
    _timer = null;
    state = const SleepTimerState();
  }

  /// Called by the coordinator when a chapter finishes. Returns true if the
  /// timer was waiting for that boundary (and is now cleared), meaning
  /// playback should stop instead of advancing.
  bool consumeEndOfChapter() {
    if (state.mode != SleepTimerMode.endOfChapter) return false;
    cancel();
    return true;
  }

  Future<void> _expire() async {
    _timer = null;
    state = const SleepTimerState();
    await _onExpire();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}

final sleepTimerProvider =
    StateNotifierProvider<SleepTimerNotifier, SleepTimerState>((ref) {
  return SleepTimerNotifier(
    () => ref.read(playbackCoordinatorProvider).pause(),
  );
});

/// "12:04" / "1:02:00" style countdown.
String formatCountdown(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60).toString().padLeft(h > 0 ? 2 : 1, '0');
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return h > 0 ? '$h:$m:$s' : '$m:$s';
}
