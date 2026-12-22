import 'package:audiobook_app/theme/app_theme.dart';
import 'package:audiobook_app/widgets/feedback_sheet.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> open(WidgetTester tester, SendFeedback send) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                builder: (_) => FeedbackSheet(send: send),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('sends the kind and message, then says so', (tester) async {
    final sent = <(String, String)>[];
    await open(tester, (kind, message) async => sent.add((kind, message)));
    await tester.tap(find.text('Send')); // nothing written yet
    expect(sent, isEmpty);
    await tester.tap(find.text('Idea'));
    await tester.enterText(find.byType(TextField), '  A map  ');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send'));
    await tester.pumpAndSettle();
    expect(sent, [('idea', 'A map')]);
    expect(find.text('Your message was sent.'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(FeedbackSheet), findsNothing);
  });

  testWidgets('keeps the message when the server refuses it', (tester) async {
    final request = RequestOptions(path: '/user/feedback');
    await open(
      tester,
      (_, _) async => throw DioException(
        requestOptions: request,
        response: Response(
          requestOptions: request,
          statusCode: 429,
          data: {'detail': 'Too many requests. Please try again later.'},
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'Hello');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send'));
    await tester.pumpAndSettle();
    expect(
      find.text('Too many requests. Please try again later.'),
      findsOneWidget,
    );
    expect(find.text('Hello'), findsOneWidget);
  });
}
