import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:audiobook_app/services/storage.dart';
import 'package:audiobook_app/services/tts/tts_model_manager.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _files = {
  'voices.bin': 'voices',
  'tokens.txt': 'tokens',
  'espeak-ng-data/en_dict': 'words',
  'model.onnx': 'model',
};

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late Directory docs;
  late HttpServer server;
  late List<int> archive;

  /// The connection is lost before the last byte.
  late bool cutOff;

  /// Looks at the phone's files when the download is asked for.
  void Function()? onRequest;
  late TtsModelManager manager;
  late Directory base;

  List<int> pack(Map<String, String> files) {
    final a = Archive();
    for (final MapEntry(:key, :value) in files.entries) {
      a.addFile(ArchiveFile('kokoro-x/$key', value.length, value.codeUnits));
    }
    return BZip2Encoder().encode(TarEncoder().encode(a));
  }

  setUp(() async {
    HttpOverrides.global = null; // the test binding blocks even localhost
    SharedPreferences.setMockInitialValues({});
    await (await Storage.prefs).clear();
    docs = Directory.systemTemp.createTempSync('model');
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (_) async => docs.path);
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    cutOff = false;
    onRequest = null;
    server.listen((r) async {
      onRequest?.call();
      if (cutOff) {
        r.response.contentLength = archive.length + 100;
        final socket = await r.response.detachSocket();
        socket.add(archive);
        await socket.flush();
        socket.destroy();
        return;
      }
      r.response.add(archive);
      await r.response.close();
    });
    manager = TtsModelManager(
      archiveUrl: 'http://127.0.0.1:${server.port}/kokoro-x.tar.bz2',
      subdir: 'kokoro',
      modelDirName: 'kokoro-x',
      prefsKey: 'key',
    );
    base = Directory('${docs.path}/models/kokoro');
  });
  tearDown(() async {
    await server.close(force: true);
    docs.deleteSync(recursive: true);
  });

  /// What an older version left when it was closed while unpacking: every
  /// file is there, the last one cut short, the archive not yet removed.
  void halfUnpacked() {
    for (final name in _files.keys) {
      File('${base.path}/kokoro-x/$name')
        ..createSync(recursive: true)
        ..writeAsStringSync('ha');
    }
    File('${base.path}/download.tmp').writeAsStringSync('archive');
  }

  test('a half-unpacked voice is not installed', () async {
    halfUnpacked();
    expect(await manager.installedPaths(), isNull);
    // An older version may already have taken it for complete.
    await Storage.setString('key', '${base.path}/kokoro-x');
    expect(await manager.installedPaths(), isNull);
  });

  test('nor after a download that breaks off', () async {
    halfUnpacked();
    archive = pack(_files);
    cutOff = true;
    await expectLater(manager.downloadAndInstall(), throwsA(anything));
    expect(await manager.installedPaths(), isNull);
  });

  test('what a broken-off unpacking left gives its space back', () async {
    final left = File('${base.path}/unpacking/voice.tar')
      ..createSync(recursive: true);
    archive = pack(_files);
    archive = archive.sublist(0, archive.length ~/ 2);
    var there = true;
    onRequest = () => there = left.existsSync();
    await expectLater(manager.downloadAndInstall(), throwsA(anything));
    expect(there, isFalse); // before the next download needs the room
    expect(Directory('${base.path}/unpacking').existsSync(), isFalse);
  });

  test('installing replaces it and leaves only the voice', () async {
    halfUnpacked();
    archive = pack(_files);
    var unpacking = false;
    final paths = await manager.downloadAndInstall(
        onExtracting: () => unpacking = true);
    expect(unpacking, isTrue);
    expect(paths.modelDir, '${base.path}/kokoro-x');
    expect(File(paths.kokoroModel).readAsStringSync(), 'model');
    expect((await manager.installedPaths())?.modelDir, paths.modelDir);
    expect([for (final e in base.listSync()) e.path], [paths.modelDir]);
  });

  test('a voice already on the phone is still found without its record',
      () async {
    archive = pack(_files);
    await manager.downloadAndInstall();
    await Storage.remove('key');
    expect(await manager.installedPaths(), isNotNull);
  });

  test('unpacking that breaks off installs nothing', () async {
    archive = pack({
      for (final e in _files.entries)
        if (e.key != 'tokens.txt') e.key: e.value,
    });
    await expectLater(manager.downloadAndInstall(), throwsStateError);
    expect(await manager.installedPaths(), isNull);
    expect(Directory('${base.path}/kokoro-x').existsSync(), isFalse);

    archive = pack(_files);
    archive = archive.sublist(0, archive.length ~/ 2);
    await expectLater(manager.downloadAndInstall(), throwsA(anything));
    expect(await manager.installedPaths(), isNull);
    expect(Directory('${base.path}/kokoro-x').existsSync(), isFalse);
  });

  test('whole, damaged and cut short', () async {
    final whole = pack(_files);
    archive = whole;
    final paths = await manager.downloadAndInstall();
    for (final MapEntry(:key, :value) in _files.entries) {
      expect(File('${paths.modelDir}/$key').readAsStringSync(), value);
    }
    expect([for (final e in base.listSync()) e.path], [paths.modelDir]);
    await manager.delete();

    for (final bad in [
      whole.sublist(0, whole.length ~/ 2),
      whole.sublist(0, 20),
      [...whole.sublist(0, 60), 255, 255, ...whole.sublist(62)],
      utf8.encode('<html>Sign in to this Wi-Fi</html>'),
    ]) {
      archive = bad;
      await expectLater(manager.downloadAndInstall(), throwsA(anything));
      expect(await manager.installedPaths(), isNull);
    }
  });

  test('unpacking needs little memory, however big the voice is', () async {
    const size = 200 << 20;
    // `tar | bzip2` of a voice whose model.onnx is 200 MB of zeros.
    archive = base64.decode(
        'QlpoOTFBWSZTWZrUTssFfj7dgMmQQAP/gADCfq/fQAQIMAD4Aw0MmQMjEGJk0NMGGhkyBk'
        'YgxMmhpgRSSeinlH6gT0h6jam1PU2p6anS3t31pzh9E2VFEVUSjCXAqCiqiXl9l8mUb0LU'
        'i+I5RUnkKgoqokK0x8b0/krTIzNE10j4PZLQog8kgBMjtGVBJwJNOiR2lUkjFhZ9Mq0wT5'
        'mJOQVJXOKRKBmkWSsLQlCn3gYEJ3PzTMw28FfXXzNCzXElpdDJOFlKG7dbmnjvz4JzhMzg'
        'lyXXQbJ+8qyxON2yTqt4pT3BAUVUT/MUFZJlNZDgni3wFfjkAAwAAACCAAMIBNRkKgJakK'
        'gJcxQVkmU1kOCeLfAV+OQADAAAAIIAAwgE1GQqAlqQqAlzFBWSZTWQ4J4t8BX45AAMAAAA'
        'ggADCATUZCoCWpCoCXMUFZJlNZrZuA4wDISkAgwAAAIAAIIAAwzAUppiRBFsSRBF4u5Ipw'
        'oSCpSGjAA=');
    final before = ProcessInfo.maxRss;
    final paths = await manager.downloadAndInstall();
    expect(File(paths.kokoroModel).lengthSync(), size);
    expect((ProcessInfo.maxRss - before) >> 20, lessThan(size >> 21));
  });
}
