import 'dart:typed_data';

/// Thrown by [RemoteTtsEngine] when there's no network connectivity, instead
/// of letting the request hang until dio's connect timeout fires. Callers
/// that want a fast, clear failure (rather than a generic network exception
/// after ~30s) can catch this specifically.
class TtsOfflineException implements Exception {
  const TtsOfflineException();

  @override
  String toString() =>
      'TtsOfflineException: no network connectivity for remote TTS synthesis';
}

/// The request was dropped by [TtsEngine.cancelPending]; not a failure.
class TtsCancelledException implements Exception {
  const TtsCancelledException();
}

/// Audio produced by a [TtsEngine]: raw bytes plus a format hint so callers
/// know the correct file extension for the cache (`downloads/<id>/<i>.<ext>`).
class TtsAudio {
  const TtsAudio(this.bytes, this.format);

  final Uint8List bytes;

  /// `'mp3'` for the remote (edge-tts / Piper server) engine,
  /// `'wav'` for the on-device sherpa_onnx engine.
  final String format;
}

/// One stretch of a paragraph's audio; parts play one after the other.
class TtsPart {
  const TtsPart(this.audio,
      {this.chars = 0,
      this.audioMs = 0,
      this.genMs = 0,
      this.remaining = const []});

  final TtsAudio audio;
  final int chars;
  final int audioMs;
  final int genMs;

  /// Characters in each part still to come; empty for the last one.
  final List<int> remaining;
}

/// A source of paragraph-level, dual-voice speech audio.
///
/// Implementations are interchangeable: [RemoteTtsEngine] fetches MP3s from the
/// backend (online), [SherpaOnnxTtsEngine] synthesizes WAV on-device (offline).
/// Playback / caching code depends only on this interface, so the two can be
/// swapped transparently (see `lib/providers/tts_engine_provider.dart`).
abstract class TtsEngine {
  /// Whether this engine can run right now — e.g. an on-device model is
  /// installed, or (for the remote engine) the caller has connectivity.
  Future<bool> isAvailable();

  /// Synthesize one paragraph. The paragraph is split internally into narrator
  /// vs. dialogue segments (see [DualVoiceSegmenter]) and each is voiced
  /// accordingly, then concatenated into a single clip — matching the backend
  /// `/tts-dual-voice` contract.
  Future<TtsAudio> synthParagraph({
    required String text,
    required String paragraphVoice,
    required String dialogueVoice,
  });

  /// Synthesize one paragraph part by part, starting at part [from] (parts
  /// before it were delivered by an earlier, cancelled call). Completes after
  /// the last part. By default the whole paragraph is one part.
  Future<void> synthParts({
    required String text,
    required String paragraphVoice,
    required String dialogueVoice,
    required void Function(TtsPart part) onPart,
    int from = 0,
  }) async {
    if (from > 0) return;
    final audio = await synthParagraph(
      text: text,
      paragraphVoice: paragraphVoice,
      dialogueVoice: dialogueVoice,
    );
    onPart(TtsPart(audio, chars: text.length));
  }

  /// True when synthesis runs on this phone's CPU: the cache then buffers
  /// less, one paragraph at a time, and not while paused.
  bool get isOnDevice => false;

  /// Load whatever the first request would have to wait for (the on-device
  /// model takes seconds). Harmless to call again.
  void warmUp() {}

  /// Abandon work queued or running for paragraphs nobody is waiting for any
  /// more. Their futures fail with [TtsCancelledException]. No-op where each
  /// request can be cancelled on its own (the remote engine).
  void cancelPending() {}

  /// Release native resources (no-op for the remote engine).
  Future<void> dispose() async {}
}
