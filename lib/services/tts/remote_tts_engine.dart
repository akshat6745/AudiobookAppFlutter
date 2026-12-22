import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart' show CancelToken, DioException;

import '../tts_api.dart';
import 'tts_engine.dart';

/// Online engine — fetches dual-voice MP3s from the backend `/tts-dual-voice`
/// endpoint. This is today's behavior, wrapped behind [TtsEngine] so it can be
/// used as the online fallback / for voice parity with the deployed website.
class RemoteTtsEngine extends TtsEngine {
  RemoteTtsEngine([TtsApi? api, Connectivity? connectivity])
      : _api = api ?? ttsApi,
        _connectivity = connectivity ?? Connectivity();

  final TtsApi _api;
  final Connectivity _connectivity;

  Future<bool> _hasConnectivity() async {
    final results = await _connectivity.checkConnectivity();
    return results.any((r) => r != ConnectivityResult.none);
  }

  /// Reflects actual reachability now, so callers deciding whether to fall
  /// back to this engine (see `activeTtsEngineProvider`) can tell "no
  /// on-device model and offline" apart from "usable when online".
  @override
  Future<bool> isAvailable() => _hasConnectivity();

  @override
  Future<TtsAudio> synthParagraph({
    required String text,
    required String paragraphVoice,
    required String dialogueVoice,
  }) =>
      synthStreaming(
        text: text,
        paragraphVoice: paragraphVoice,
        dialogueVoice: dialogueVoice,
      );

  /// Same as [synthParagraph], plus a cancel handle and a callback fired for
  /// every chunk of audio received — the cache uses it to tell a long
  /// paragraph that is still streaming apart from a request that froze.
  Future<TtsAudio> synthStreaming({
    required String text,
    required String paragraphVoice,
    required String dialogueVoice,
    CancelToken? cancelToken,
    void Function()? onProgress,
  }) async {
    // Fail fast instead of letting the caller wait out dio's connect
    // timeout — the paragraph never had a chance to reach the network.
    if (!await _hasConnectivity()) {
      throw const TtsOfflineException();
    }
    for (var attempt = 1; ; attempt++) {
      try {
        final bytes = await _api.convertDualVoice(
          text: text,
          paragraphVoice: paragraphVoice,
          dialogueVoice: dialogueVoice,
          cancelToken: cancelToken,
          onProgress: onProgress,
        );
        return TtsAudio(bytes, 'mp3');
      } on DioException catch (e) {
        if (e.response?.statusCode != 429 || attempt == 3) rethrow;
        // The server's limit per minute, which says when it frees up.
        final wait =
            int.tryParse(e.response?.headers.value('retry-after') ?? '') ?? 5;
        await _waitForTurn(wait.clamp(1, 60), cancelToken, onProgress);
      }
    }
  }

  /// Waits [seconds], reporting progress so the wait isn't taken for a frozen
  /// request. Throws when the request is cancelled meanwhile.
  Future<void> _waitForTurn(
    int seconds,
    CancelToken? cancelToken,
    void Function()? onProgress,
  ) async {
    for (var i = 0; i < seconds; i++) {
      await Future.any([
        Future<void>.delayed(const Duration(seconds: 1)),
        if (cancelToken != null) cancelToken.whenCancel,
      ]);
      final cancelled = cancelToken?.cancelError;
      if (cancelled != null) throw cancelled;
      onProgress?.call();
    }
  }
}
