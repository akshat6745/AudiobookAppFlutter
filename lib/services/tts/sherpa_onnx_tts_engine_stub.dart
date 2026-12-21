// Web stand-in for sherpa_onnx_tts_engine.dart: on-device TTS needs dart:ffi,
// which browsers don't have. Same names, never available, so the app falls
// back to the online TTS engine. Chosen by sherpa_engine.dart.

import 'tts_engine.dart';

class TtsModelPaths {
  const TtsModelPaths(this.modelDir);

  final String modelDir;

  String get kokoroModel => '$modelDir/model.onnx';
  String get kokoroVoices => '$modelDir/voices.bin';
  String get tokens => '$modelDir/tokens.txt';
  String get espeakData => '$modelDir/espeak-ng-data';
  String get dictDir => '';
  String get lexicon => '';
}

class SherpaOnnxTtsEngine implements TtsEngine {
  SherpaOnnxTtsEngine({
    required this.paths,
    this.narratorSid = 16,
    this.dialogueSid = 3,
    this.speed = 1.0,
    this.numThreads = 4,
  });

  final TtsModelPaths paths;
  final int narratorSid;
  final int dialogueSid;
  final double speed;
  final int numThreads;

  @override
  Future<bool> isAvailable() async => false;

  @override
  Future<TtsAudio> synthParagraph({
    required String text,
    required String paragraphVoice,
    required String dialogueVoice,
  }) =>
      throw UnsupportedError('On-device TTS is not available on the web');

  @override
  bool get isOnDevice => true;

  @override
  void cancelPending() {}

  @override
  Future<void> dispose() async {}
}
