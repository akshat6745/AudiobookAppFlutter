import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'lumen_tokens.dart';

/// Liquid glass (§2 Materials): blurs and bends what's behind it, a thin
/// bright rim, a faint colour split at the edge, tinted by the aura.
/// [lite] drops the backdrop blur (the expensive part) for a frosted fill.
class LumenGlass extends StatelessWidget {
  const LumenGlass({
    super.key,
    required this.child,
    this.radius = LumenRadius.md,
    this.tint,
    this.lite = false,
    this.padding,
    this.strength = 1,
    this.blurBehind = true,
    this.scrim = 0,
  });

  final Widget child;
  final double radius;
  final Color? tint;
  final bool lite;
  final EdgeInsetsGeometry? padding;

  /// 0..1: how much glass (fill + rim) shows. The dock morph animates it.
  final double strength;

  /// False: same glass (gradient + rim) without blurring what's behind.
  /// For glass that sits on the slow aura, where a blur is invisible but
  /// costs a full-screen-sized pass every frame.
  final bool blurBehind;

  /// 0..1 darkening of the blurred backdrop, for glass that floats over
  /// content of any brightness and must keep its text readable.
  final double scrim;

  @override
  Widget build(BuildContext context) {
    final shape = RoundedSuperellipseBorder(
        borderRadius: BorderRadius.circular(radius));
    final t = tint ?? LumenColors.auraAmber;
    Widget body = DecoratedBox(
      decoration: ShapeDecoration(
        shape: shape,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.lerp(Colors.white, t, 0.35)!
                .withValues(alpha: (lite ? 0.14 : 0.10) * strength),
            Colors.white.withValues(alpha: (lite ? 0.08 : 0.03) * strength),
            t.withValues(alpha: 0.06 * strength),
          ],
          stops: const [0, 0.55, 1],
        ),
      ),
      child: CustomPaint(
        foregroundPainter: _RimPainter(radius, t, strength),
        child: Padding(padding: padding ?? EdgeInsets.zero, child: child),
      ),
    );
    if (!lite && !blurBehind) {
      // Glass look, no backdrop pass.
    } else if (!lite) {
      body = BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: scrim == 0
            ? body
            : ColoredBox(
                color: Colors.black.withValues(alpha: scrim * strength),
                child: body,
              ),
      );
    } else {
      body = DecoratedBox(
        decoration: ShapeDecoration(
          shape: shape,
          color: const Color(0xFF14121A).withValues(alpha: 0.86 * strength),
        ),
        child: body,
      );
    }
    return ClipRSuperellipse(
      borderRadius: BorderRadius.circular(radius),
      child: body,
    );
  }
}

class _RimPainter extends CustomPainter {
  _RimPainter(this.radius, this.tint, this.strength);
  final double radius;
  final Color tint;
  final double strength;

  @override
  void paint(Canvas canvas, Size size) {
    if (strength <= 0) return;
    final rect = Offset.zero & size;
    final r = RSuperellipse.fromRectAndRadius(
        rect.deflate(0.5), Radius.circular(radius));
    // Bright rim, strongest at the top-left where the light comes from.
    canvas.drawRSuperellipse(
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: 0.42 * strength),
            Colors.white.withValues(alpha: 0.06 * strength),
            tint.withValues(alpha: 0.30 * strength),
          ],
        ).createShader(rect),
    );
    // Faint chromatic split along the bottom edge.
    canvas.drawRSuperellipse(
      r.shift(const Offset(0, 0.8)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.6
        ..color = const Color(0xFF6AD7FF).withValues(alpha: 0.10 * strength),
    );
  }

  @override
  bool shouldRepaint(_RimPainter old) =>
      old.radius != radius || old.tint != tint || old.strength != strength;
}
