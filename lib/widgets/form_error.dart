import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// An error under a sign-in form: light text on a dark card, so it reads on
/// the bright amber background (red text on it was unreadable).
class FormError extends StatelessWidget {
  const FormError(this.message, {super.key});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.symmetric(
            horizontal: AppSpace.md, vertical: AppSpace.sm + 2),
        decoration: BoxDecoration(
          color: AppColors.cardDark,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.error.withValues(alpha: 0.7)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.error_outline, size: 18, color: AppColors.error),
            const SizedBox(width: AppSpace.sm),
            Expanded(
              child: Text(
                message,
                style: const TextStyle(color: AppColors.textDark, height: 1.3),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
