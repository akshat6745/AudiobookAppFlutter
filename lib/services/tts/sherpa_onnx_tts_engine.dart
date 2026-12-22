import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart' show debugPrint, kReleaseMode;
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import 'kokoro_voices.dart';
import 'speech_pieces.dart';
import 'tts_engine.dart';
import 'wav_encoder.dart';

/// Filesystem locations of the Kokoro ONNX model + assets.
class TtsModelPaths {
  const TtsModelPaths(this.modelDir);

  final String modelDir;

  String get kokoroModel => '$modelDir/model.onnx';
  String get kokoroVoices => '$modelDir/voices.bin';
  String get tokens => '$modelDir/tokens.txt';
  String get espeakData => '$modelDir/espeak-ng-data';
  // Present only in the zh bilingual model (kokoro-multi-lang-v1_1). The
  // English-only model (kokoro-en-v0_19) has neither. Pass '' when absent —
  // sherpa-onnx skips validation for empty-string optional paths.
  String get dictDir {
    final path = '$modelDir/dict';
    return Directory(path).existsSync() ? path : '';
  }
  // sherpa-onnx Validate() calls FileExists() on the whole lexicon string
  // (no space-splitting), so only one path can be passed here. Present in zh
  // model only; absent in the English model which uses espeak directly.
  String get lexicon {
    final path = '$modelDir/lexicon-us-en.txt';
    return File(path).existsSync() ? path : '';
  }
}

/// On-device Piper/Kokoro TTS via sherpa_onnx.
///
/// Generation runs in a **dedicated background isolate** — `OfflineTts.generate`
/// is a blocking native call, and running it on the main isolate froze the UI
/// thread (ANR / "app not responding" on tap/play). The worker loads the model
/// once and serves generation requests; the main isolate only awaits results,
/// so the UI stays responsive. Output is 16-bit PCM WAV (played by just_audio).
class SherpaOnnxTtsEngine extends TtsEngine {
  SherpaOnnxTtsEngine({
    required this.paths,
    // Fallback speaker ids when the chosen voice isn't a known Kokoro voice
    // (e.g. a legacy edge name still stored): am_michael / af_heart.
    this.narratorSid = 16,
    this.dialogueSid = 3,
    this.speed = 1.0,
    this.numThreads = 4,
  });

  final TtsModelPaths paths;
  final int narratorSid;
  final int dialogueSid;
  final double speed;

  /// ONNX intra-op threads. 4 threads → RTF ≈ 0.65–0.75 on a flagship
  /// (well ahead of real-time) with thermal headroom on Snapdragon 8 Elite.
  /// Drop to 3 on mid-range devices (RTF ≈ 0.85–0.95 but still under 1.0).
  /// (A quantized/int8 model would cut this further.)
  final int numThreads;

  Isolate? _isolate;
  SendPort? _cmdPort;
  ReceivePort? _fromWorker;
  Completer<void>? _ready;
  int _nextId = 0;
  final Map<int, _Request> _pending = {};

  /// Requests with an id below this are cancelled. Lives in native memory so
  /// the worker sees a change while it is inside the blocking native call.
  /// Never freed: the worker may still read it, and it is one int per engine.
  final Pointer<Int64> _cancelBelow = calloc<Int64>();

  @override
  bool get isOnDevice => true;

  @override
  void warmUp() => unawaited(_ensureWorker().catchError((Object _) {}));

  @override
  void cancelPending() {
    if (_pending.isEmpty) return;
    _cancelBelow.value = _nextId;
    final dropped = _pending.values.toList();
    _pending.clear();
    for (final r in dropped) {
      r.done.completeError(const TtsCancelledException());
    }
  }

  Future<void> _ensureWorker() {
    final existing = _ready;
    if (existing != null) return existing.future;

    final ready = Completer<void>();
    _ready = ready;
    final fromWorker = ReceivePort();
    _fromWorker = fromWorker;
    fromWorker.listen((msg) => _onWorkerMessage(msg, ready));
    Isolate.spawn(_workerMain, fromWorker.sendPort).then((iso) {
      _isolate = iso;
    }).catchError((Object e) {
      if (!ready.isCompleted) ready.completeError(e);
    });
    return ready.future;
  }

  void _onWorkerMessage(dynamic msg, Completer<void> ready) {
    if (msg is SendPort) {
      _cmdPort = msg;
      // Hand the worker the model config so it can load the model once.
      msg.send(<String, dynamic>{
        'type': 'init',
        'model': paths.kokoroModel,
        'voices': paths.kokoroVoices,
        'tokens': paths.tokens,
        'dataDir': paths.espeakData,
        'dictDir': paths.dictDir,
        'lexicon': paths.lexicon,
        'numThreads': numThreads,
        'cancelBelow': _cancelBelow.address,
      });
      return;
    }
    if (msg is! Map) return;
    switch (msg['type']) {
      case 'ready':
        if (!ready.isCompleted) ready.complete();
        break;
      case 'initError':
        if (!ready.isCompleted) {
          ready.completeError(StateError(msg['error'] as String? ?? 'TTS init failed'));
        }
        break;
      case 'part':
        final r = _pending[msg['id'] as int];
        if (r == null) return;
        final part = TtsPart(
          TtsAudio(msg['wav'] as Uint8List, 'wav'),
          chars: msg['chars'] as int,
          audioMs: msg['audioMs'] as int,
          genMs: msg['genMs'] as int,
          remaining: (msg['remaining'] as List).cast<int>(),
        );
        if (!kReleaseMode) {
          debugPrint('[tts] #${msg['id']} ${part.chars} chars: ${part.genMs}ms → '
              '${part.audioMs}ms audio, ${part.remaining.length} parts left');
        }
        r.onPart(part);
        break;
      case 'done':
        final r = _pending.remove(msg['id'] as int);
        if (r == null) return;
        final err = msg['error'] as String?;
        err == null ? r.done.complete() : r.done.completeError(StateError(err));
        break;
    }
  }

  @override
  Future<bool> isAvailable() async {
    return Directory(paths.modelDir).existsSync() &&
        File(paths.kokoroModel).existsSync();
  }

  @override
  Future<TtsAudio> synthParagraph({
    required String text,
    required String paragraphVoice,
    required String dialogueVoice,
  }) async {
    final wavs = <Uint8List>[];
    await synthParts(
      text: text,
      paragraphVoice: paragraphVoice,
      dialogueVoice: dialogueVoice,
      onPart: (p) => wavs.add(p.audio.bytes),
    );
    return TtsAudio(joinWavs(wavs), 'wav');
  }

  @override
  Future<void> synthParts({
    required String text,
    // Voice ids from the picker (see KokoroVoices). Unknown ids fall back to
    // narratorSid / dialogueSid.
    required String paragraphVoice,
    required String dialogueVoice,
    required void Function(TtsPart part) onPart,
    int from = 0,
  }) async {
    await _ensureWorker();
    final id = _nextId++;
    if (!kReleaseMode) debugPrint('[tts] #$id asked, ${text.length} chars from part $from');
    final request = _Request(onPart);
    _pending[id] = request;
    _cmdPort!.send(<String, dynamic>{
      'type': 'gen',
      'id': id,
      'text': text,
      'from': from,
      'narratorSid': KokoroVoices.sidFor(paragraphVoice, fallback: narratorSid),
      'dialogueSid': KokoroVoices.sidFor(dialogueVoice, fallback: dialogueSid),
      'speed': speed,
    });
    return request.done.future;
  }

  @override
  Future<void> dispose() async {
    _cmdPort?.send(const <String, dynamic>{'type': 'dispose'});
    _isolate?.kill(priority: Isolate.immediate);
    _fromWorker?.close();
    for (final r in _pending.values) {
      if (!r.done.isCompleted) r.done.completeError(StateError('TTS engine disposed'));
    }
    _pending.clear();
    _isolate = null;
    _cmdPort = null;
    _fromWorker = null;
    _ready = null;
  }
}

class _Request {
  _Request(this.onPart);
  final void Function(TtsPart part) onPart;
  final done = Completer<void>();
}

// ─────────────────────── Worker isolate ───────────────────────

/// Entry point of the TTS worker isolate. Owns the loaded [sherpa.OfflineTts]
/// and generates audio off the main thread. Requests are processed one at a
/// time (generation is a blocking native call) — which suits the serial nature
/// of on-device synthesis and keeps CPU bounded.
void _workerMain(SendPort toMain) {
  final cmd = ReceivePort();
  toMain.send(cmd.sendPort);

  sherpa.OfflineTts? tts;
  Pointer<Int64>? cancelBelow;

  cmd.listen((message) {
    if (message is! Map) return;
    switch (message['type']) {
      case 'init':
        try {
          cancelBelow =
              Pointer<Int64>.fromAddress(message['cancelBelow'] as int);
          sherpa.initBindings();
          final modelConfig = sherpa.OfflineTtsModelConfig(
            kokoro: sherpa.OfflineTtsKokoroModelConfig(
              model: message['model'] as String,
              voices: message['voices'] as String,
              tokens: message['tokens'] as String,
              dataDir: message['dataDir'] as String,
              dictDir: message['dictDir'] as String? ?? '',
              lexicon: message['lexicon'] as String? ?? '',
            ),
            numThreads: message['numThreads'] as int,
            provider: 'cpu',
          );
          tts = sherpa.OfflineTts(sherpa.OfflineTtsConfig(model: modelConfig));
          toMain.send(const <String, dynamic>{'type': 'ready'});
        } catch (e) {
          toMain.send(<String, dynamic>{
            'type': 'initError',
            'error': e.toString(),
          });
        }
        break;

      case 'gen':
        final id = message['id'] as int;
        bool cancelled() => id < (cancelBelow?.value ?? 0);
        // Nobody is waiting for this one any more (its future already failed).
        if (cancelled()) return;
        final engine = tts;
        if (engine == null) {
          toMain.send(<String, dynamic>{
            'type': 'done',
            'id': id,
            'error': 'TTS not initialized',
          });
          return;
        }
        try {
          final pieces = planSpeechPieces(message['text'] as String);
          for (var i = message['from'] as int; i < pieces.length; i++) {
            final piece = pieces[i];
            final sw = Stopwatch()..start();
            final audio = engine.generateWithCallback(
              text: _ensureTerminalPunctuation(piece.text),
              sid: piece.isDialogue
                  ? message['dialogueSid'] as int
                  : message['narratorSid'] as int,
              speed: message['speed'] as double,
              // Called after each sentence; 0 stops the generation.
              callback: (_) => cancelled() ? 0 : 1,
            );
            if (cancelled()) return;
            final rate = audio.sampleRate;
            final last = i == pieces.length - 1;
            final faded = applyFade(audio.samples, rate,
                fadeIn: i == 0, fadeOut: last);
            // 250 ms of silence after the paragraph, so short headings
            // ("Chapter 16") decay cleanly before the next one starts.
            final samples = last
                ? _concat([faded, Float32List((rate * 0.25).round())])
                : faded;
            toMain.send(<String, dynamic>{
              'type': 'part',
              'id': id,
              'wav': encodeWavPcm16(samples, rate),
              'chars': piece.text.length,
              'genMs': sw.elapsedMilliseconds,
              'audioMs': rate > 0 ? (samples.length * 1000 / rate).round() : 0,
              'remaining': [
                for (final p in pieces.skip(i + 1)) p.text.length,
              ],
            });
          }
          toMain.send(<String, dynamic>{'type': 'done', 'id': id});
        } catch (e) {
          toMain.send(<String, dynamic>{
            'type': 'done',
            'id': id,
            'error': e.toString(),
          });
        }
        break;

      case 'dispose':
        tts?.free();
        tts = null;
        cmd.close();
        break;
    }
  });
}

// ─────────────────────── helpers (shared by worker) ───────────────────────

final _terminalPunct = RegExp(r'[.!?…:;—][”"\x27)\]]*$');

String _ensureTerminalPunctuation(String raw) {
  final cleaned = raw.replaceAll('[', ' ').replaceAll(']', ' ').trim();
  if (cleaned.isEmpty) return raw;
  return _terminalPunct.hasMatch(cleaned) ? cleaned : '$cleaned.';
}

Float32List _concat(List<Float32List> parts) {
  final total = parts.fold<int>(0, (n, p) => n + p.length);
  final out = Float32List(total);
  var offset = 0;
  for (final p in parts) {
    out.setAll(offset, p);
    offset += p.length;
  }
  return out;
}
