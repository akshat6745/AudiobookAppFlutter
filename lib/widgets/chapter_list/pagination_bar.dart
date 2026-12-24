import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import '../bottom_player_height.dart';

/// Bottom bar with prev / next page buttons and a tappable page indicator
/// that opens a "Go to page" dialog. Used by the chapter list screen.
class PaginationBar extends StatelessWidget {
  const PaginationBar({
    super.key,
    required this.currentPage,
    required this.totalPages,
    required this.isLoading,
    required this.onPrev,
    required this.onNext,
    required this.onJump,
  });

  final int currentPage;
  final int totalPages;
  final bool isLoading;
  final VoidCallback? onPrev;
  final VoidCallback? onNext;
  final VoidCallback? onJump;

  @override
  Widget build(BuildContext context) {
    // A floating pill that always sits just above the player (mini player
    // or Lumen dock), however tall it is, and drops to the bottom edge when
    // nothing is playing. A fixed offset used to leave it hidden behind the
    // taller two-row dock.
    return ValueListenableBuilder<double>(
      valueListenable: bottomPlayerHeight,
      builder: (context, player, child) => AnimatedPadding(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        padding: EdgeInsets.fromLTRB(
          AppSpace.lg,
          AppSpace.xs,
          AppSpace.lg,
          (player > 0 ? player : MediaQuery.paddingOf(context).bottom) +
              AppSpace.sm,
        ),
        child: child,
      ),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.xs),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          borderRadius: BorderRadius.circular(28),
          border: Border.all(color: Theme.of(context).colorScheme.outline),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.35),
              blurRadius: 16,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Row(
          children: [
            IconButton(
              tooltip: 'Previous page',
              icon: const Icon(Icons.chevron_left),
              onPressed: isLoading ? null : onPrev,
            ),
            Expanded(
              child: Semantics(
                button: onJump != null,
                hint: onJump != null ? 'Go to a page' : null,
                child: GestureDetector(
                onTap: onJump,
                behavior: HitTestBehavior.opaque,
                child: Center(
                  child: isLoading
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'Page $currentPage of $totalPages',
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(width: 6),
                            if (onJump != null)
                              const Icon(
                                Icons.edit,
                                size: 14,
                                color: AppColors.textMuted,
                              ),
                          ],
                        ),
                ),
              )),
            ),
            IconButton(
              tooltip: 'Next page',
              icon: const Icon(Icons.chevron_right),
              onPressed: isLoading ? null : onNext,
            ),
          ],
        ),
      ),
    );
  }
}
