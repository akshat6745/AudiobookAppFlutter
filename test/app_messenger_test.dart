import 'package:audiobook_app/services/load_error.dart';
import 'package:audiobook_app/theme/app_theme.dart';
import 'package:audiobook_app/widgets/app_messenger.dart';
import 'package:audiobook_app/widgets/bottom_player_height.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('a snackbar sits above the floating player', (t) async {
    addTearDown(resetBottomPlayerHeight);
    await t.pumpWidget(MaterialApp(
      theme: buildTheme(),
      builder: (_, child) => AppMessenger(
        child: Stack(children: [
          child!,
          const Align(
            alignment: Alignment.bottomCenter,
            child: ReportBottomPlayerHeight(
              child: SizedBox(key: Key('player'), height: 150),
            ),
          ),
        ]),
      ),
      home: const Scaffold(body: SizedBox.expand()),
    ));
    await t.pump();
    ScaffoldMessenger.of(t.element(find.byType(Scaffold)))
        .showSnackBar(const SnackBar(content: Text('failed')));
    await t.pumpAndSettle();
    expect(t.getRect(find.text('failed')).bottom,
        lessThan(t.getRect(find.byKey(const Key('player'))).top));
  });

  test('load errors never show the exception', () {
    final o = RequestOptions(path: '/x');
    expect(loadErrorText(DioException(requestOptions: o)),
        contains('connection'));
    expect(
        loadErrorText(DioException(
            requestOptions: o,
            response: Response(requestOptions: o, statusCode: 503))),
        contains('server'));
    expect(loadErrorText(StateError('boom')), isNot(contains('boom')));
  });
}
