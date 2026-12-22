import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:audiobook_app/models/paragraph_audio.dart';
import 'package:audiobook_app/models/user_progress.dart';
import 'package:audiobook_app/providers/ai_providers.dart';
import 'package:audiobook_app/providers/auth_providers.dart';
import 'package:audiobook_app/providers/progress_providers.dart';
import 'package:audiobook_app/services/ai_api.dart';
import 'package:audiobook_app/services/audio_cache_manager.dart';
import 'package:audiobook_app/services/google_auth_service.dart';
import 'package:audiobook_app/services/session_store.dart';
import 'package:audiobook_app/services/tts/remote_tts_engine.dart';
import 'package:audiobook_app/services/tts/tts_engine.dart';
import 'package:audiobook_app/services/tts_api.dart';
import 'package:audiobook_app/services/user_api.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Ai extends AiApi {
  final sent = <List<String>>[];
  @override
  Future<AiStatus> getStatus() async =>
      const AiStatus(features: {'ask'}, freeAsksLeft: 5, askDailyLimit: 5);
  @override
  Future<AskTurn> ask(
    String s,
    String q,
    List<AskTurn> h, {
    bool spoilers = false,
  }) async {
    sent.add([for (final t in h) t.question]);
    return AskTurn(q, answer: 'A', spoilers: spoilers);
  }
}

class _Google extends GoogleAuthService {
  @override
  Future<void> signOut() async {}
}

class _Sessions extends SessionStore {
  Session? s = const Session(username: 'alice', token: 'tA');
  @override
  Session? get current => s;
  @override
  Future<void> save(Session x) async => s = x;
  @override
  Future<void> clear() async => s = null;
}

class _User extends UserApi {
  _User(this.sessions);
  final _Sessions sessions;
  final writes = <String>[];
  Completer<void>? hold;
  @override
  Future<Session?> login(String u, String p) async =>
      Session(username: u, token: 't$u');
  @override
  Future<List<UserProgress>> getUserProgress() async => [];
  @override
  Future<UserProgress?> saveProgress({
    required String novelSlug,
    required int lastChapterRead,
    int? paragraphIndex,
  }) async {
    writes.add('${sessions.s?.username}: ch$lastChapterRead p$paragraphIndex');
    await hold?.future;
    return null;
  }
}

/// Refuses the first [refusals] requests the way the server's limit does.
class _BusyTts extends TtsApi {
  _BusyTts(this.refusals);
  int refusals;
  int calls = 0;
  @override
  Future<Uint8List> convertDualVoice({
    required String text,
    required String paragraphVoice,
    required String dialogueVoice,
    CancelToken? cancelToken,
    void Function()? onProgress,
  }) async {
    calls++;
    if (refusals-- > 0) {
      final o = RequestOptions();
      throw DioException(
        requestOptions: o,
        response: Response(
          requestOptions: o,
          statusCode: 429,
          headers: Headers.fromMap({
            'retry-after': ['1'],
          }),
        ),
      );
    }
    return Uint8List(4000);
  }
}

class _Online implements Connectivity {
  @override
  Future<List<ConnectivityResult>> checkConnectivity() async => [
    ConnectivityResult.wifi,
  ];
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _CountingEngine extends TtsEngine {
  int calls = 0;
  @override
  bool get isOnDevice => false;
  @override
  Future<TtsAudio> synthParagraph({
    required String text,
    required String paragraphVoice,
    required String dialogueVoice,
  }) async {
    calls++;
    return TtsAudio(Uint8List(4000), 'mp3');
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  (ProviderContainer, _User, _Ai) signedIn() {
    final ss = _Sessions();
    final api = _User(ss);
    final ai = _Ai();
    final c = ProviderContainer(
      overrides: [
        aiApiProvider.overrideWithValue(ai),
        authProvider.overrideWith(
          (_) => AuthNotifier(
            initialUser: 'alice',
            api: api,
            google: _Google(),
            sessions: ss,
          ),
        ),
        progressProvider.overrideWith(
          (ref) => ProgressNotifier(ref.watch(authProvider).user, api: api),
        ),
      ],
    );
    addTearDown(c.dispose);
    c.listen(progressProvider, (_, _) {});
    return (c, api, ai);
  }

  Future<void> switchToBob(ProviderContainer c) async {
    await c.read(authProvider.notifier).logout();
    await c.read(authProvider.notifier).login('bob', 'x');
    c.read(progressProvider);
  }

  test('the next account does not see the last one\'s questions', () async {
    final (c, _, ai) = signedIn();
    c.read(askSpoilersProvider('dracula').notifier).state = true;
    await c.read(askProvider('dracula').notifier).send('private');
    await switchToBob(c);
    await c.read(askProvider('dracula').notifier).send('mine');
    expect(c.read(askProvider('dracula')).map((t) => t.question), ['mine']);
    expect(c.read(askSpoilersProvider('dracula')), isFalse);
    expect(ai.sent.last, isEmpty);
  });

  test('a position waiting to be saved never goes to the next account', () async {
    final (c, api, _) = signedIn();
    api.hold = Completer();
    final p = c.read(progressProvider.notifier);
    unawaited(p.updateProgress('dracula', 5)); // slow, on the wire
    unawaited(p.updateProgress('dracula', 6)); // waits for it
    await Future<void>.delayed(Duration.zero);
    await switchToBob(c);
    api.hold!.complete();
    api.hold = null;
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(api.writes, ['alice: ch5 pnull']);
  });

  test('signing out runs the save while the session still counts', () async {
    final (c, api, _) = signedIn();
    final auth = c.read(authProvider.notifier);
    final saves = <bool>[];
    auth.onSignOut = ({required bool save}) async {
      saves.add(save);
      if (save) await c.read(progressProvider.notifier).flush();
    };
    final p = c.read(progressProvider.notifier);
    await p.recordPosition('dracula', 5, 1);
    unawaited(p.recordPosition('dracula', 5, 9)); // held back by the throttle
    await switchToBob(c);
    expect(api.writes, ['alice: ch5 p0', 'alice: ch5 p8']);
    await auth.onUnauthorized(); // the token is dead: nothing to save with
    expect(saves, [true, false]);
  });

  test('signing out works even if stopping playback fails', () async {
    final (c, _, _) = signedIn();
    final auth = c.read(authProvider.notifier);
    auth.onSignOut = ({required bool save}) async => throw StateError('x');
    await auth.logout();
    expect(c.read(authProvider).user, isNull);
  });

  test('the online voice waits out the server\'s limit', () async {
    final api = _BusyTts(1);
    final engine = RemoteTtsEngine(api, _Online());
    var progress = 0;
    final audio = await engine.synthStreaming(
      text: 'x',
      paragraphVoice: 'a',
      dialogueVoice: 'b',
      onProgress: () => progress++,
    );
    expect((audio.bytes.length, api.calls, progress), (4000, 2, 1));

    final stuck = _BusyTts(99);
    final cancel = CancelToken();
    final waiting = RemoteTtsEngine(stuck, _Online()).synthStreaming(
      text: 'x',
      paragraphVoice: 'a',
      dialogueVoice: 'b',
      cancelToken: cancel,
    );
    final failed = expectLater(waiting, throwsA(isA<DioException>()));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    cancel.cancel();
    await failed;
    expect(stuck.calls, 1);
  });

  test('dialogue does not load a hundred paragraphs ahead', () async {
    final engine = _CountingEngine();
    final tmp = Directory.systemTemp.createTempSync('ahead');
    final cache = AudioCacheManager(
      narratorVoice: 'a',
      dialogueVoice: 'b',
      engine: engine,
      cacheDirOverride: tmp,
    );
    final lines = List.filled(150, 'x' * 50);
    cache.setContext('b', 1);
    await cache.getAudio(
      paragraphIndex: 0,
      paragraphText: lines[0],
      allParagraphs: lines,
    );
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(engine.calls, 1 + const AudioCacheConfig().maxParagraphsAhead);
    cache.cancelPendingWork();
    tmp.deleteSync(recursive: true);
  });
}
