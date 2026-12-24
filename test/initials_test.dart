import 'package:audiobook_app/providers/auth_providers.dart';
import 'package:audiobook_app/providers/progress_providers.dart';
import 'package:audiobook_app/screens/profile_screen.dart';
import 'package:audiobook_app/services/api_client.dart';
import 'package:audiobook_app/widgets/book_cover.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Covers without a picture show the title's initials, the profile the user's.
void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    // For the cover's picture cache.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (_) async => '/nowhere');
  });

  for (final (title, initials) in [
    ('the Way of Kings', 'TW'),
    ('🔥 Phoenix', '🔥P'),
    ('किताब श्री', 'किश्री'), // whole letters with their vowel signs
    ('', ''),
  ]) {
    testWidgets('cover of "$title"', (t) async {
      await t.pumpWidget(MaterialApp(
          home: BookCover(slug: 's', title: title, width: 80)));
      await t.pump();
      expect(t.takeException(), isNull);
      expect(find.text(initials), findsOneWidget);
    });
  }

  testWidgets('a user name that starts with an emoji', (t) async {
    final offline = InterceptorsWrapper(
        onRequest: (o, h) => h.reject(DioException(requestOptions: o)));
    apiClient.interceptors.insert(0, offline);
    addTearDown(() => apiClient.interceptors.remove(offline));
    await t.pumpWidget(ProviderScope(
      overrides: [
        progressProvider.overrideWith((_) => ProgressNotifier(null)),
        authProvider.overrideWith((_) => AuthNotifier(initialUser: '🔥fan')),
      ],
      child: const MaterialApp(home: Scaffold(body: ProfileScreen())),
    ));
    await t.pump(const Duration(milliseconds: 100)); // requests fail
    expect(t.takeException(), isNull);
    expect(find.text('🔥'), findsOneWidget);
  });
}
