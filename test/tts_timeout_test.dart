import 'dart:convert';
import 'dart:io';

import 'package:audiobook_app/models/paragraph_audio.dart';
import 'package:audiobook_app/services/api_client.dart';
import 'package:audiobook_app/services/tts_api.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late HttpServer server;
  late BaseOptions before;

  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    before = apiClient.options.copyWith();
    // Stands for the 30 s every other request gets.
    apiClient.options
      ..baseUrl = 'http://127.0.0.1:${server.port}'
      ..receiveTimeout = const Duration(milliseconds: 150);
  });
  tearDown(() async {
    apiClient.options = before;
    await server.close(force: true);
  });

  Future<List<int>> speak() => TtsApi().convertDualVoice(
      text: 'long', paragraphVoice: 'a', dialogueVoice: 'b');

  test('the voice may take longer than other requests to answer', () async {
    server.listen((r) async {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      r.response.add(utf8.encode('audio'));
      await r.response.close();
    });
    expect(utf8.decode(await speak()), 'audio');
  });

  test('...or pause after it began to answer', () async {
    server.listen((r) async {
      r.response.bufferOutput = false;
      r.response.add(utf8.encode('au'));
      await r.response.flush();
      await Future<void>.delayed(const Duration(milliseconds: 500));
      r.response.add(utf8.encode('dio'));
      await r.response.close();
    });
    expect(utf8.decode(await speak()), 'audio');
  });

  test('the cache gives a silent request two minutes', () {
    expect(const AudioCacheConfig().stallCancel,
        greaterThanOrEqualTo(const Duration(minutes: 2)));
    expect(TtsApi.receiveTimeout,
        greaterThan(const AudioCacheConfig().stallCancel),
        reason: 'the cache decides, not the network client');
  });
}
