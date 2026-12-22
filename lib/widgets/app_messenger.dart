import 'package:flutter/material.dart';

import 'bottom_player_height.dart';

/// The app's [ScaffoldMessenger]: lifts every snackbar above the floating
/// player (mini player or Lumen dock), which would otherwise cover it.
class AppMessenger extends ScaffoldMessenger {
  const AppMessenger({super.key, required super.child});

  @override
  ScaffoldMessengerState createState() => _AppMessengerState();
}

class _AppMessengerState extends ScaffoldMessengerState {
  @override
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason> showSnackBar(
    SnackBar snackBar, {
    AnimationStyle? snackBarAnimationStyle,
  }) {
    final player = bottomPlayerHeight.value;
    return super.showSnackBar(
      player <= 0 || snackBar.margin != null
          ? snackBar
          : SnackBar(
              content: snackBar.content,
              action: snackBar.action,
              duration: snackBar.duration,
              behavior: SnackBarBehavior.floating,
              margin: EdgeInsets.fromLTRB(16, 0, 16, player + 4),
            ),
      snackBarAnimationStyle: snackBarAnimationStyle,
    );
  }
}
