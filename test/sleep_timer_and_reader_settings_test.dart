import 'package:audiobook_app/providers/last_position_provider.dart';
import 'package:audiobook_app/providers/reader_settings_provider.dart';
import 'package:audiobook_app/providers/sleep_timer_provider.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SleepTimerNotifier', () {
    test('duration mode fires the expiry callback once and turns off', () async {
      var fired = 0;
      final t = SleepTimerNotifier(() async => fired++);
      t.setDuration(const Duration(milliseconds: 30));
      expect(t.state.mode, SleepTimerMode.duration);
      expect(t.state.remaining(), isNotNull);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(fired, 1);
      expect(t.state.isActive, isFalse);
      t.dispose();
    });

    test('cancel prevents expiry', () async {
      var fired = 0;
      final t = SleepTimerNotifier(() async => fired++);
      t.setDuration(const Duration(milliseconds: 30));
      t.cancel();
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(fired, 0);
      t.dispose();
    });

    test('end of chapter is consumed exactly once', () {
      final t = SleepTimerNotifier(() async {});
      expect(t.consumeEndOfChapter(), isFalse);
      t.setEndOfChapter();
      expect(t.consumeEndOfChapter(), isTrue);
      expect(t.consumeEndOfChapter(), isFalse);
      t.dispose();
    });

    test('switching from duration to end-of-chapter cancels the countdown',
        () async {
      var fired = 0;
      final t = SleepTimerNotifier(() async => fired++);
      t.setDuration(const Duration(milliseconds: 30));
      t.setEndOfChapter();
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(fired, 0);
      expect(t.state.mode, SleepTimerMode.endOfChapter);
      t.dispose();
    });

    test('formatCountdown', () {
      expect(formatCountdown(const Duration(minutes: 4, seconds: 5)), '4:05');
      expect(formatCountdown(const Duration(hours: 1, minutes: 2)), '1:02:00');
    });
  });

  group('ReaderSettings', () {
    test('round-trips and clamps font size', () {
      const s = ReaderSettings(fontSize: 20, serif: false);
      final back = ReaderSettings.fromJson(s.toJson());
      expect(back.fontSize, 20);
      expect(back.serif, isFalse);
      expect(s.copyWith(fontSize: 99).fontSize, ReaderSettings.maxFont);
      expect(s.copyWith(fontSize: 1).fontSize, ReaderSettings.minFont);
    });

    test('missing fields fall back to defaults', () {
      final s = ReaderSettings.fromJson(const {});
      expect(s.fontSize, const ReaderSettings().fontSize);
      expect(s.serif, isTrue);
    });
  });

  group('LastPosition', () {
    test('old entries without chapterTitle still parse', () {
      final p = LastPosition.fromJson(const {
        'chapter': 3,
        'paragraph': 12,
        'preview': 'x',
        'updatedAt': '2026-11-01T10:00:00.000',
      });
      expect(p.chapterTitle, '');
      expect(p.paragraph, 12);
    });

    test('chapterTitle round-trips', () {
      final p = LastPosition(
        chapter: 1,
        paragraph: 2,
        preview: 'y',
        updatedAt: DateTime(2026),
        chapterTitle: 'The Storm',
      );
      expect(LastPosition.fromJson(p.toJson()).chapterTitle, 'The Storm');
    });
  });
}
