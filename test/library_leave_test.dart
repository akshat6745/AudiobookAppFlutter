import 'dart:async';
import 'dart:io';

import 'package:audiobook_app/lumen/aura_palette.dart';
import 'package:audiobook_app/lumen/lumen_root.dart';
import 'package:audiobook_app/lumen/lumen_settings.dart';
import 'package:audiobook_app/providers/ai_providers.dart';
import 'package:audiobook_app/providers/auth_providers.dart';
import 'package:audiobook_app/providers/progress_providers.dart';
import 'package:audiobook_app/screens/novel_list_screen.dart';
import 'package:audiobook_app/services/api_client.dart';
import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Picker extends FilePicker {
  _Picker(this.path);
  final String path;
  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = true,
    int compressionQuality = 30,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async =>
      FilePickerResult([PlatformFile(name: 'new.epub', path: path, size: 4)]);
}

Map<String, Object?> _json(String title) => {
      'slug': title.toLowerCase(),
      'title': title,
      'chapterCount': 3,
      'isOwner': true,
    };

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  /// The library with a server that holds [slow] requests until [answer].
  Future<(GoRouter, Completer<void>)> open(
      WidgetTester t, String slow, List<Map<String, Object?>> shelf) async {
    final answer = Completer<void>();
    final fake = InterceptorsWrapper(onRequest: (o, h) async {
      if (o.path == '/novels') {
        return h.resolve(
            Response(requestOptions: o, statusCode: 200, data: [...shelf]));
      }
      if (!o.path.startsWith(slow)) {
        return h.reject(DioException(requestOptions: o));
      }
      await answer.future;
      final deleting = o.method == 'DELETE';
      deleting ? shelf.clear() : shelf.add(_json('New'));
      h.resolve(Response(
          requestOptions: o,
          statusCode: 200,
          data: deleting
              ? {'deleted': true}
              : {
                  ..._json('New'),
                  'message': 'Novel uploaded to D1 + R2 with 0 images',
                }));
    });
    apiClient.interceptors.insert(0, fake);
    addTearDown(() => apiClient.interceptors.remove(fake));
    final router = GoRouter(initialLocation: '/novels', routes: [
      GoRoute(
          path: '/novels',
          builder: (_, _) => const Scaffold(body: NovelListScreen())),
      GoRoute(
          path: '/downloads',
          builder: (_, _) => const Scaffold(body: Text('Other tab'))),
    ]);
    addTearDown(router.dispose);
    await t.pumpWidget(ProviderScope(
      overrides: [
        authProvider.overrideWith((_) => AuthNotifier(initialUser: 'ann')),
        progressProvider.overrideWith((_) => ProgressNotifier(null)),
        lumenSettingsProvider
            .overrideWith((_) => LumenSettingsNotifier(load: false)),
        auraForSlugProvider.overrideWith((_, _) async => AuraColors.fallback),
        recapProvider.overrideWith((_, _) async => null),
        aiFeaturesProvider.overrideWith((_) async => const <String>{}),
      ],
      child: MaterialApp.router(
          theme: buildLumenTheme(), routerConfig: router),
    ));
    await t.pumpAndSettle();
    return (router, answer);
  }

  Future<void> leaveAndReturn(
      WidgetTester t, GoRouter router, Completer<void> answer,
      {String? message}) async {
    router.go('/downloads');
    await t.pumpAndSettle();
    expect(find.text('Other tab'), findsOneWidget);
    answer.complete();
    await t.pumpAndSettle();
    if (message != null) expect(find.text(message), findsOneWidget);
    router.go('/novels');
    await t.pumpAndSettle();
  }

  testWidgets('a book uploaded while on another tab is on the shelf',
      (t) async {
    final dir = Directory.systemTemp.createTempSync('leave');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/new.epub')..writeAsBytesSync([1, 2, 3, 4]);
    FilePicker.platform = _Picker(file.path);
    final (router, answer) = await open(t, '/upload-epub', [_json('Old')]);
    expect(find.text('New'), findsNothing);
    await t.tap(find.byTooltip('Add an EPUB'));
    await t.pump();
    await leaveAndReturn(t, router, answer,
        message: 'Novel uploaded to D1 + R2 with 0 images');
    expect(find.text('New'), findsWidgets);
  });

  testWidgets('a book deleted while on another tab is gone', (t) async {
    final (router, answer) = await open(t, '/novel/old', [_json('Old')]);
    await t.longPress(find.text('Old').last);
    await t.pumpAndSettle();
    await t.tap(find.text('Delete'));
    await t.pumpAndSettle();
    await t.tap(find.text('Delete').last);
    await t.pump(const Duration(seconds: 1));
    await leaveAndReturn(t, router, answer, message: 'Deleted "Old".');
    expect(find.text('Old'), findsNothing);
  });
}
