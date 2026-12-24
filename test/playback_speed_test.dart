import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:audiobook_app/providers/audio_providers.dart';
import 'package:audiobook_app/providers/playback_coordinator.dart';
import 'package:audiobook_app/providers/progress_providers.dart';
import 'package:audiobook_app/services/audio_handler.dart';
import 'package:audiobook_app/services/storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxdart/rxdart.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Keeps its speed through a stop, as the real player does.
class _Handler extends Fake implements AudiobookHandler {
  @override
  final playbackState = BehaviorSubject.seeded(PlaybackState());
  double speed = 1;
  @override
  void setCallbacks(AudiobookCallbacks callbacks) {}
  @override
  Future<void> setSpeed(double s) async => speed = s;
  @override
  Future<void> stopFromCoordinator() async {}
  @override
  bool get wantsPlayback => false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await (await Storage.prefs).clear();
  });

  /// The app from start: a new player and new state, the same phone.
  Future<(ProviderContainer, _Handler)> start() async {
    final handler = _Handler();
    final c = ProviderContainer(overrides: [
      audioHandlerProvider.overrideWithValue(handler),
      progressProvider.overrideWith((_) => ProgressNotifier(null)),
    ]);
    addTearDown(c.dispose);
    c.read(playbackCoordinatorProvider);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    return (c, handler);
  }

  test('after a stop the player shows the speed it plays at', () async {
    final (c, handler) = await start();
    await c.read(playbackCoordinatorProvider).setSpeed(1.5);
    await c.read(playbackCoordinatorProvider).stop();
    expect(handler.speed, 1.5);
    expect(c.read(audioStateProvider).playbackSpeed, 1.5);
  });

  test('the speed is still set after a restart', () async {
    final (c, _) = await start();
    await c.read(playbackCoordinatorProvider).setSpeed(1.75);
    final (next, handler) = await start();
    expect(handler.speed, 1.75);
    expect(next.read(audioStateProvider).playbackSpeed, 1.75);
  });

  test('a speed chosen before the stored one is read wins', () async {
    await Storage.setString(StorageKeys.playbackSpeed, '2.0');
    final handler = _Handler();
    final c = ProviderContainer(overrides: [
      audioHandlerProvider.overrideWithValue(handler),
      progressProvider.overrideWith((_) => ProgressNotifier(null)),
    ]);
    addTearDown(c.dispose);
    unawaited(c.read(playbackCoordinatorProvider).setSpeed(1.25));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(handler.speed, 1.25);
    expect(c.read(audioStateProvider).playbackSpeed, 1.25);
  });
}
