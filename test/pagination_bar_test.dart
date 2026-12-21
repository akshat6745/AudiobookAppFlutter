import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:audiobook_app/widgets/bottom_player_height.dart';
import 'package:audiobook_app/widgets/chapter_list/pagination_bar.dart';

void main() {
  tearDown(resetBottomPlayerHeight);

  Widget screen({required bool player, double playerHeight = 122}) =>
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              Column(
                children: [
                  const Expanded(child: SizedBox()),
                  PaginationBar(
                    currentPage: 2,
                    totalPages: 5,
                    isLoading: false,
                    onPrev: () {},
                    onNext: () {},
                    onJump: () {},
                  ),
                ],
              ),
              if (player)
                Align(
                  alignment: Alignment.bottomCenter,
                  child: ReportBottomPlayerHeight(
                    child: SizedBox(
                      key: const Key('player'),
                      height: playerHeight,
                      width: double.infinity,
                    ),
                  ),
                ),
            ],
          ),
        ),
      );

  testWidgets('the page bar sits above a tall player, never behind it', (
    t,
  ) async {
    await t.pumpWidget(screen(player: true));
    await t.pumpAndSettle();
    final bar = t.getRect(find.text('Page 2 of 5'));
    final player = t.getRect(find.byKey(const Key('player')));
    expect(bar.bottom, lessThanOrEqualTo(player.top));
    expect(
      t.getRect(find.byTooltip('Next page')).bottom,
      lessThanOrEqualTo(player.top),
    );
  });

  testWidgets('with nothing playing it drops back to the bottom', (t) async {
    await t.pumpWidget(screen(player: true));
    await t.pumpAndSettle();
    final raised = t.getRect(find.text('Page 2 of 5')).bottom;
    await t.pumpWidget(screen(player: false));
    await t.pumpAndSettle();
    expect(bottomPlayerHeight.value, 0);
    expect(
      t.getRect(find.text('Page 2 of 5')).bottom,
      greaterThan(raised + 100),
    );
  });
}
