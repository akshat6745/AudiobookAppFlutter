import 'dart:io';
import 'dart:typed_data';

import 'package:audiobook_app/services/audio_cache_manager.dart';
import 'package:audiobook_app/services/saved_chapter_audio.dart';
import 'package:audiobook_app/services/tts/tts_engine.dart';
import 'package:audiobook_app/services/tts/wav_encoder.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

class _Voice extends TtsEngine {
  final spoken = <String>[];
  @override
  Future<bool> isAvailable() async => true;
  @override
  Future<TtsAudio> synthParagraph({
    required String text,
    required String paragraphVoice,
    required String dialogueVoice,
  }) async {
    spoken.add(text);
    return TtsAudio(encodeWavPcm16(Float32List(2400), 24000), 'wav');
  }
}

/// Recorded chapter audio is chosen, but one file is not there.
void main() {
  late Directory tmp;
  late _Voice voice;
  late AudioCacheManager cache;

  /// What the server says about paragraph 1; the rest is recorded.
  late int status;
  late List<int> body;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('recorded_');
    status = 200;
    final ogg = [...'OggS'.codeUnits, ...List.filled(2000, 1)];
    body = ogg;
    final client = Dio()
      ..interceptors.add(InterceptorsWrapper(onRequest: (o, h) {
        final one = o.queryParameters['paragraph'] == '0';
        final res = Response<List<int>>(
            requestOptions: o,
            statusCode: one ? status : 200,
            data: one ? body : ogg);
        res.statusCode == 200
            ? h.resolve(res)
            : h.reject(DioException.badResponse(
                statusCode: res.statusCode!, requestOptions: o, response: res));
      }));
    voice = _Voice();
    cache = AudioCacheManager(
      narratorVoice: 'a',
      dialogueVoice: 'b',
      engine: voice,
      savedAudio: SavedChapterAudio(client: client),
      cacheDirOverride: tmp,
    );
    await cache.setUseSavedAudio(true);
    cache.setContext('book', 1);
  });
  tearDown(() async {
    await cache.clearCache();
    tmp.deleteSync(recursive: true);
  });

  Future<String?> uri(int i) async => (await cache.getAudio(
          paragraphIndex: i,
          paragraphText: 'P$i',
          allParagraphs: ['P0', 'P1']))
      ?.audioUri;

  test('all there: the recording plays', () async {
    expect(await uri(1), endsWith('.ogg'));
    expect(voice.spoken, isEmpty);
  });

  test('a missing file: the generated voice reads that paragraph', () async {
    status = 404;
    expect(await uri(1), endsWith('.wav'));
    expect(await uri(0), endsWith('.ogg'));
    expect(voice.spoken, ['P1']);
  });

  test('a file that is not audio: the same', () async {
    body = 'oops'.codeUnits;
    expect(await uri(1), endsWith('.wav'));
  });

  test('the server failing is no reason to change the voice', () async {
    status = 502;
    expect(await uri(1), isNull);
    expect(voice.spoken, isEmpty);
    status = 200;
    expect(await uri(1), endsWith('.ogg'));
  });
}
