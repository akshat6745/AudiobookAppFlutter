import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../services/novel_api.dart';
import '../theme/app_theme.dart';

/// 2:3 book cover with a hairline inner border (so dark covers don't vanish
/// into the background) and a typographic fallback instead of a generic icon.
class BookCover extends StatelessWidget {
  const BookCover({
    super.key,
    required this.slug,
    required this.title,
    required this.width,
    this.radius = AppRadius.cover,
  });

  final double radius;
  final String slug;
  final String title;
  final double width;

  double get height => width * 1.5;

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return Semantics(
      image: true,
      label: 'Cover of $title',
      excludeSemantics: true, // the initials of a missing cover
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: Stack(
          children: [
            CachedNetworkImage(
              imageUrl: novelApi.coverUrl(slug),
              width: width,
              height: height,
              fit: BoxFit.cover,
              // Decode at displayed size, not the backend's full resolution.
              memCacheWidth: (width * dpr).round(),
              memCacheHeight: (height * dpr).round(),
              placeholder: (_, __) => _Fallback(title: title, width: width),
              errorWidget: (_, __, ___) =>
                  _Fallback(title: title, width: width),
            ),
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(radius),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.08),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Fallback extends StatelessWidget {
  const _Fallback({required this.title, required this.width});
  final String title;
  final double width;

  @override
  Widget build(BuildContext context) {
    final words = title.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
    final initials = words.take(2).map((w) => w.characters.first.toUpperCase()).join();
    return Container(
      width: width,
      height: width * 1.5,
      alignment: Alignment.center,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF3A2F25), Color(0xFF231E22)],
        ),
      ),
      child: Text(
        initials,
        style: TextStyle(
          fontFamily: AppText.serifFamily,
          fontFamilyFallback: AppText.serifFallback,
          fontSize: width * 0.32,
          color: AppColors.primary.withValues(alpha: 0.85),
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
