import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../models/online_voice.dart';
import 'api_client.dart';

class TtsApi {
  /// English-locale edge-tts voices the backend can generate with online.
  /// Backend-cached (see `/tts-voices`), so this is cheap to call often.
  Future<List<OnlineVoice>> listVoices() async {
    final res = await apiClient.get('/tts-voices');
    final data = res.data as Map<String, dynamic>;
    final voices = data['voices'] as List<dynamic>? ?? const [];
    return voices
        .map((e) => OnlineVoice.fromJson(e as Map<String, dynamic>))
        .toList(growable: false);
  }

  /// The server may send nothing until a long paragraph is finished, and it
  /// may have to wait its turn there first. `AudioCacheManager` cancels a
  /// frozen request before this.
  static const receiveTimeout = Duration(minutes: 3);

  /// Convert a single paragraph to an MP3 (dual voice).
  Future<Uint8List> convertDualVoice({
    required String text,
    required String paragraphVoice,
    required String dialogueVoice,
    CancelToken? cancelToken,
    void Function()? onProgress,
  }) async {
    final res = await apiClient.post<List<int>>(
      cancelToken: cancelToken,
      // The server streams audio while it generates; each chunk is progress.
      onReceiveProgress: onProgress == null ? null : (_, _) => onProgress(),
      '/tts-dual-voice',
      data: {
        'text': text,
        'paragraphVoice': paragraphVoice,
        'dialogueVoice': dialogueVoice,
      },
      options: Options(
        responseType: ResponseType.bytes,
        receiveTimeout: receiveTimeout,
      ),
    );
    return Uint8List.fromList(res.data ?? const []);
  }
}

final ttsApi = TtsApi();
