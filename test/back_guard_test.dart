import 'package:audiobook_app/widgets/back_guard.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() => BackGuard.held = false);

  testWidgets('"nothing to pop" is corrected only while a tab holds Back',
      (t) async {
    final seen = <bool>[];
    late BuildContext inner;
    await t.pumpWidget(NotificationListener<NavigationNotification>(
      onNotification: (n) {
        seen.add(n.canHandlePop);
        return true;
      },
      child: BackGuard(
        child: Builder(builder: (c) {
          inner = c;
          return const SizedBox();
        }),
      ),
    ));
    void report(bool v) =>
        NavigationNotification(canHandlePop: v).dispatch(inner);
    report(false);
    BackGuard.held = true;
    report(false);
    report(true);
    BackGuard.held = false;
    report(false);
    expect(seen, [false, true, true, false]);
  });
}
