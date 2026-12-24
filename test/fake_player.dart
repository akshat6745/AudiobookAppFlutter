// The player's own test seam comes with just_audio.
// ignore_for_file: depend_on_referenced_packages
import 'dart:async';

import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';

/// Stands in for the phone's player behind the real `AudiobookHandler`:
/// `JustAudioPlatform.instance = FakePlayerPlatform();`
class FakePlayerPlatform extends JustAudioPlatform {
  late FakePlayer player;
  @override
  Future<AudioPlayerPlatform> init(InitRequest request) async =>
      player = FakePlayer(request.id);
  @override
  Future<DisposePlayerResponse> disposePlayer(DisposePlayerRequest r) async =>
      DisposePlayerResponse();
}

/// Loads anything at once and reaches the end only when told to ([finish]).
class FakePlayer extends AudioPlayerPlatform {
  FakePlayer(super.id);
  final _events = StreamController<PlaybackEventMessage>.broadcast();
  @override
  Stream<PlaybackEventMessage> get playbackEventMessageStream => _events.stream;
  void finish() =>
      _report(ProcessingStateMessage.completed, const Duration(minutes: 1));

  void _report(ProcessingStateMessage state, Duration position) =>
    _events.add(PlaybackEventMessage(
      processingState: state,
      updateTime: DateTime.now(),
      updatePosition: position,
      bufferedPosition: Duration.zero,
      duration: const Duration(minutes: 1),
      icyMetadata: null,
      currentIndex: 0,
      androidAudioSessionId: null,
    ));

  @override
  Future<LoadResponse> load(LoadRequest request) async {
    _report(ProcessingStateMessage.ready, Duration.zero);
    return LoadResponse(duration: const Duration(minutes: 1));
  }

  @override
  Future<PlayResponse> play(PlayRequest request) =>
      Completer<PlayResponse>().future; // until paused
  @override
  Future<PauseResponse> pause(PauseRequest r) async => PauseResponse();
  @override
  Future<SetVolumeResponse> setVolume(SetVolumeRequest r) async =>
      SetVolumeResponse();
  @override
  Future<SetSpeedResponse> setSpeed(SetSpeedRequest r) async =>
      SetSpeedResponse();
  @override
  Future<SetPitchResponse> setPitch(SetPitchRequest r) async =>
      SetPitchResponse();
  @override
  Future<SetSkipSilenceResponse> setSkipSilence(
          SetSkipSilenceRequest r) async =>
      SetSkipSilenceResponse();
  @override
  Future<SetLoopModeResponse> setLoopMode(SetLoopModeRequest r) async =>
      SetLoopModeResponse();
  @override
  Future<SetShuffleModeResponse> setShuffleMode(
          SetShuffleModeRequest r) async =>
      SetShuffleModeResponse();
  @override
  Future<SetShuffleOrderResponse> setShuffleOrder(
          SetShuffleOrderRequest r) async =>
      SetShuffleOrderResponse();
}
