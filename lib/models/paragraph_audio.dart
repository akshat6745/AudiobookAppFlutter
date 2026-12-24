import 'package:flutter/foundation.dart' show ChangeNotifier;

/// A piece of a paragraph's audio on disk (on-device voice only).
class AudioPart {
  const AudioPart(this.uri, this.chars, this.ms);
  final String uri;
  final int chars;
  final int ms;
}

/// Notifies when a part arrives and when loading ends.
class ParagraphAudioData extends ChangeNotifier {
  final int paragraphIndex;
  final String paragraphText;
  bool audioReceived;
  String? audioUri;
  Duration? duration;
  bool isLoading;
  final DateTime createdAt;
  final int characterCount;

  ParagraphAudioData({
    required this.paragraphIndex,
    required this.paragraphText,
    this.audioReceived = false,
    this.audioUri,
    this.duration,
    this.isLoading = false,
    DateTime? createdAt,
  })  : createdAt = createdAt ?? DateTime.now(),
        characterCount = paragraphText.length;

  /// The on-device voice delivers a paragraph in parts, in order, and it can
  /// play before the last one exists. Empty for a paragraph in one file.
  final List<AudioPart> parts = [];

  /// Characters in each part still to be generated.
  List<int> partsLeft = const [];

  /// Loading was called off (pause, new voice) rather than failing.
  bool interrupted = false;

  int get partsMs => parts.fold(0, (n, p) => n + p.ms);

  /// Length of the whole paragraph: exact once every part exists, estimated
  /// from the speaking rate so far until then. Null without parts.
  Duration? get partsDuration {
    if (parts.isEmpty) return null;
    final ms = partsMs;
    final chars = parts.fold(0, (n, p) => n + p.chars);
    final left = partsLeft.fold(0, (n, c) => n + c);
    return Duration(
        milliseconds: chars == 0 ? ms : (ms * (chars + left) / chars).round());
  }

  void changed() => notifyListeners();

  /// Every audio file of this paragraph.
  Iterable<String> get files =>
      parts.isNotEmpty ? parts.map((p) => p.uri) : [if (audioUri != null) audioUri!];

  /// All of its audio exists.
  bool get isValid =>
      audioReceived && audioUri != null && audioUri!.isNotEmpty;
}

class AudioCacheConfig {
  final int preloadCharacterThreshold;

  /// How many upcoming paragraphs the preload pump may generate at once.
  /// Applies to both engines: the remote backend can genuinely run these in
  /// parallel (independent HTTP requests), and even the on-device engine
  /// benefits — its worker isolate processes one request at a time, but
  /// queuing the next one before the current finishes removes the dispatch
  /// gap between them instead of round-tripping through the main isolate
  /// after every single paragraph.
  final int maxConcurrentPreloads;

  /// The same buffer for the on-device engine (about 3 minutes of speech).
  /// Every buffered character costs CPU on all cores, and the network can't
  /// fail there, so a long buffer only burns battery on audio that may never
  /// be heard. One at a time, so a tap never queues behind several.
  final int onDevicePreloadCharacters;

  /// How long the on-device engine may keep working after a pause.
  final Duration onDevicePauseGrace;

  /// Wait before preloading again after a failed load; doubles per failure
  /// in a row, up to a minute.
  final Duration preloadRetryBase;

  /// Network synthesis with no audio received for this long counts as
  /// stalled: pressing play restarts it. (No limit on total duration.)
  final Duration stallRestart;

  /// No audio received for this long: the request is cancelled as frozen.
  /// Long, because the server may send nothing until the whole paragraph is
  /// ready.
  final Duration stallCancel;

  /// Online voice: at most this many paragraphs ahead. The server limits
  /// requests a minute, and in dialogue 8000 characters can be 100 of them.
  final int maxParagraphsAhead;

  const AudioCacheConfig({
    this.maxParagraphsAhead = 20,
    this.stallRestart = const Duration(seconds: 20),
    this.stallCancel = const Duration(minutes: 2),
    this.preloadCharacterThreshold = 8000,
    this.onDevicePreloadCharacters = 2500,
    this.onDevicePauseGrace = const Duration(seconds: 5),
    this.preloadRetryBase = const Duration(seconds: 2),
    this.maxConcurrentPreloads = 3,
  });
}
