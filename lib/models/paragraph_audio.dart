class ParagraphAudioData {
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

  /// Network synthesis with no audio received for this long counts as
  /// stalled: pressing play restarts it. (No limit on total duration.)
  final Duration stallRestart;

  /// No audio received for this long: the request is cancelled as frozen.
  final Duration stallCancel;

  const AudioCacheConfig({
    this.stallRestart = const Duration(seconds: 20),
    this.stallCancel = const Duration(seconds: 45),
    this.preloadCharacterThreshold = 8000,
    this.maxConcurrentPreloads = 3,
  });
}
