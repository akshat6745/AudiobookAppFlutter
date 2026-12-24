import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/chapter.dart';
import '../models/novel.dart';
import '../services/audio_cache_manager.dart';
import '../services/audio_handler.dart';
import '../services/tts/hindi_voices.dart';

/// Default online (edge-tts) narrator/dialogue voices — also the fallback
/// applied whenever the active engine resolves to online but the persisted
/// choice is a Kokoro id (see `_reconcileVoicesForEngine` in main.dart).
const String kOnlineDefaultNarratorVoice = 'en-US-AvaMultilingualNeural';
const String kOnlineDefaultDialogueVoice = 'en-GB-RyanNeural';

/// Voice preferences (defaults match RN app).
final narratorVoiceProvider =
    StateProvider<String>((_) => kOnlineDefaultNarratorVoice);
final dialogueVoiceProvider =
    StateProvider<String>((_) => kOnlineDefaultDialogueVoice);

/// Voice for Hindi (Devanagari) paragraphs — used for both narration and
/// dialogue, independent of the English voice choices above.
final hindiVoiceProvider = StateProvider<String>((_) => kDefaultHindiVoice);

final audioCacheProvider = Provider<AudioCacheManager>((ref) {
  final narrator = ref.watch(narratorVoiceProvider);
  final dialogue = ref.watch(dialogueVoiceProvider);
  return AudioCacheManager(
    narratorVoice: narrator,
    dialogueVoice: dialogue,
  );
});

/// AudioHandler is injected from main.dart after AudioService.init().
final audioHandlerProvider = Provider<AudiobookHandler>((ref) {
  throw UnimplementedError(
    'audioHandlerProvider must be overridden in ProviderScope.',
  );
});

/// Simple observable state (mirrors what UI needs).
class AudioState {
  final bool isPlaying;
  final bool isLoading;
  final int? currentIndex;
  final Novel? novel;
  final Chapter? chapter;
  final List<String> content;
  final double playbackSpeed;

  const AudioState({
    this.isPlaying = false,
    this.isLoading = false,
    this.currentIndex,
    this.novel,
    this.chapter,
    this.content = const [],
    this.playbackSpeed = 1.0,
  });

  AudioState copyWith({
    bool? isPlaying,
    bool? isLoading,
    int? currentIndex,
    Novel? novel,
    Chapter? chapter,
    List<String>? content,
    double? playbackSpeed,
  }) =>
      AudioState(
        isPlaying: isPlaying ?? this.isPlaying,
        isLoading: isLoading ?? this.isLoading,
        currentIndex: currentIndex ?? this.currentIndex,
        novel: novel ?? this.novel,
        chapter: chapter ?? this.chapter,
        content: content ?? this.content,
        playbackSpeed: playbackSpeed ?? this.playbackSpeed,
      );
}

class AudioStateNotifier extends StateNotifier<AudioState> {
  AudioStateNotifier() : super(const AudioState());

  void setIsPlaying(bool value) => state = state.copyWith(isPlaying: value);

  void setIsLoading(bool value) => state = state.copyWith(isLoading: value);

  void setCurrentIndex(int index) =>
      state = state.copyWith(currentIndex: index);

  void setSpeed(double s) => state = state.copyWith(playbackSpeed: s);

  /// [startIndex] is the paragraph about to play, so the previous chapter's
  /// index never points into the new text.
  void loadChapter({
    required Novel novel,
    required Chapter chapter,
    required List<String> content,
    int? startIndex,
  }) {
    // Not copyWith: that cannot clear the index.
    state = AudioState(
      isLoading: state.isLoading,
      currentIndex: startIndex != null &&
              startIndex >= 0 &&
              startIndex < content.length
          ? startIndex
          : null,
      novel: novel,
      chapter: chapter,
      content: content,
      playbackSpeed: state.playbackSpeed,
    );
  }

  /// Nothing loaded. The speed stays: the player keeps it too.
  void reset() => state = AudioState(playbackSpeed: state.playbackSpeed);
}

final audioStateProvider =
    StateNotifierProvider<AudioStateNotifier, AudioState>(
  (_) => AudioStateNotifier(),
);
