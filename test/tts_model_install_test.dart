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
  late TtsModelManager manager;
  late Directory base;

  List<int> pack(Map<String, String> files) {
    final a = Archive();
    for (final MapEntry(:key, :value) in files.entries) {
      a.addFile(ArchiveFile('kokoro-x/$key', value.length, value.codeUnits));
    }
    return GZipEncoder().encode(TarEncoder().encode(a))!;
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
    server.listen((r) async {
      r.response.add(archive);
      await r.response.close();
    });
    manager = TtsModelManager(
      archiveUrl: 'http://127.0.0.1:${server.port}/kokoro-x.tar.gz',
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
}
