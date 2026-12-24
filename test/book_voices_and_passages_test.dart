import 'dart:async';

import 'package:audiobook_app/models/saved_passage.dart';
import 'package:audiobook_app/providers/book_voices_provider.dart';
import 'package:audiobook_app/providers/passages_provider.dart';
import 'package:audiobook_app/services/passages_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakePassagesApi extends PassagesApi {
  final List<SavedPassage> rows = [];
  bool failDelete = false;
  bool failList = false;

  /// Hold an answer back until completed.
  Completer<void>? holdList, holdDelete;
  int _id = 0;

  @override
  Future<List<SavedPassage>> list(String novelSlug) async {
    if (failList) throw Exception('offline');
    final found = rows.where((p) => p.novelSlug == novelSlug).toList();
    await holdList?.future;
    return found;
  }

  @override
  Future<SavedPassage> save({
    required String novelSlug,
    required int chapterNumber,
    required int paragraphIndex,
    required String text,
  }) async {
    // Server upserts on (novel, chapter, paragraph) and keeps the id.
    final i = rows.indexWhere((p) =>
        p.novelSlug == novelSlug &&
        p.chapterNumber == chapterNumber &&
        p.paragraphIndex == paragraphIndex);
    final row = SavedPassage(
      id: i >= 0 ? rows[i].id : 'p${_id++}',
      novelSlug: novelSlug,
      chapterNumber: chapterNumber,
      paragraphIndex: paragraphIndex,
      text: text,
    );
    if (i >= 0) {
      rows[i] = row;
    } else {
      rows.add(row);
    }
    return row;
  }

  @override
  Future<void> delete(String id) async {
    final fail = failDelete;
    if (fail) await holdDelete?.future;
    if (fail) throw Exception('offline');
    rows.removeWhere((p) => p.id == id);
  }
}

Future<void> pump() => Future<void>.delayed(Duration.zero);

void main() {
  group('BookVoicesNotifier', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('remembers voices per book and persists them', () async {
      final a = BookVoicesNotifier();
      await a.ready;
      await a.remember('wok', 'am_eric', 'bf_emma');
      await a.remember('romance', 'af_heart', 'am_michael');
      expect(a.state['wok']!.narrator, 'am_eric');

      final reloaded = BookVoicesNotifier();
      await reloaded.ready;
      expect(reloaded.state['romance']!.dialogue, 'am_michael');
      expect(reloaded.state.length, 2);
    });
  });

  group('PassagesNotifier', () {
    late FakePassagesApi api;
    late PassagesNotifier n;

    setUp(() async {
      api = FakePassagesApi();
      n = PassagesNotifier('wok', api: api);
      await pump();
    });

    test('save converts the reader index to the backend index', () async {
      await n.save(3, 5, 'Life before death.');
      expect(api.rows.single.paragraphIndex, 4);
      expect(n.isSaved(3, 5), isTrue);
      expect(n.isSaved(3, 4), isFalse);
    });

    test('saving the same paragraph twice keeps one entry', () async {
      await n.save(3, 5, 'a');
      await n.save(3, 5, 'b');
      expect(n.state.value!.length, 1);
      expect(n.state.value!.single.text, 'b');
    });

    test('list is kept in reading order', () async {
      await n.save(4, 2, 'later');
      await n.save(1, 9, 'earlier');
      await n.save(4, 1, 'middle');
      expect(n.state.value!.map((p) => p.text), ['earlier', 'middle', 'later']);
    });

    test('a failed delete puts the passage back', () async {
      await n.save(3, 5, 'keep me');
      api.failDelete = true;
      final id = n.state.value!.single.id;
      await expectLater(n.remove(id), throwsException);
      expect(n.state.value!.single.id, id);
    });

    test('a failed delete does not bring back another deleted one', () async {
      await n.save(1, 1, 'a');
      await n.save(2, 1, 'b');
      await n.save(3, 1, 'c');
      final [a, b, _] = n.state.value!;
      api
        ..failDelete = true
        ..holdDelete = Completer();
      final failing = expectLater(n.remove(a.id), throwsException);
      api.failDelete = false;
      await n.remove(b.id);
      api.holdDelete!.complete();
      await failing;
      expect(n.state.value!.map((p) => p.text), ['a', 'c']);
    });

    test('saving after the list could not be loaded still shows the others',
        () async {
      await n.save(1, 1, 'old');
      api.failList = true;
      n = PassagesNotifier('wok', api: api);
      await pump();
      api.failList = false;
      await n.save(2, 1, 'new');
      await pump();
      expect(n.state.value!.map((p) => p.text), ['old', 'new']);
    });

    test('a passage saved while the list loads stays', () async {
      await n.save(1, 1, 'old');
      final slow = api.holdList = Completer();
      n = PassagesNotifier('wok', api: api);
      await pump();
      api.holdList = null;
      await n.save(2, 1, 'new');
      await pump();
      slow.complete(); // the list as it was before
      await pump();
      expect(n.state.value!.map((p) => p.text), ['old', 'new']);
    });

    test('a passage is deleted although its list was just closed', () async {
      await n.save(1, 1, 'a');
      final id = n.state.value!.single.id;
      n.dispose();
      await n.remove(id);
      expect(api.rows, isEmpty);
    });
  });
}
