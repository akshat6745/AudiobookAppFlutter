// The on-device TTS engine where dart:ffi exists (Android, iOS, desktop), a
// never-available stand-in on the web. Import this, not the files directly.
export 'sherpa_onnx_tts_engine_stub.dart'
    if (dart.library.ffi) 'sherpa_onnx_tts_engine.dart';
