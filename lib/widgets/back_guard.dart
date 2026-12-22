import 'package:flutter/widgets.dart';

/// Keeps Android sending Back to the app while a main tab still has
/// something to close (search, selection).
///
/// Whenever a page, dialog or the player closes, the root navigator reports
/// "nothing left to pop" without asking the tab below, and the next Back
/// would leave the app. This sits above the router and corrects that report.
class BackGuard extends StatelessWidget {
  const BackGuard({super.key, required this.child});
  final Widget child;

  /// Set by the tab while it has something to close.
  static bool held = false;

  @override
  Widget build(BuildContext context) =>
      NotificationListener<NavigationNotification>(
        onNotification: (n) {
          if (n.canHandlePop || !held) return false;
          const NavigationNotification(canHandlePop: true).dispatch(context);
          return true;
        },
        child: child,
      );
}
