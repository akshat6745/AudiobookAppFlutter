import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';

/// Card surfaced at the top of the chapter list when the server has a
/// reading position for this novel: [chapterNumber], plus [paragraph] (app
/// index) when the backend tracks it.
class ContinueReadingCard extends StatelessWidget {
  const ContinueReadingCard({
    super.key,
    this.paragraph,
    required this.chapterNumber,
    required this.chapterTitle,
    required this.onTap,
  });

  final int? paragraph;
  final int chapterNumber;
  final String chapterTitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 12, 12, 8),
      color: AppColors.cardDark,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.bookmark, color: AppColors.primary, size: 18),
                  SizedBox(width: 8),
                  Text(
                    'CONTINUE',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.1,
                      color: AppColors.primary,
                    ),
                  ),
                  Spacer(),
                  Icon(Icons.play_circle,
                      color: AppColors.primary, size: 28),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                'Chapter $chapterNumber: $chapterTitle',
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if ((paragraph ?? 0) > 0) ...[
                const SizedBox(height: 4),
                Text(
                  'Resume at paragraph $paragraph',
                  style: const TextStyle(
                    fontSize: 13,
                    color: AppColors.textMuted,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
