import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../providers/audio_providers.dart';
import '../providers/playback_coordinator.dart';
import '../providers/sleep_timer_provider.dart';
import '../router.dart';
import '../theme/app_theme.dart';
import '../widgets/book_cover.dart';
import '../widgets/bottom_player_height.dart';
import '../widgets/now_playing_modal.dart';
import '../widgets/recap_chip.dart';
import 'aura_palette.dart';
import 'glass.dart';
import 'lumen_fx.dart';
import 'lumen_settings.dart';
import 'lumen_tokens.dart';
import 'playback_pulse.dart';
import 'soft_glow.dart';
import 'voice_orb.dart';
import 'word_light.dart';

/// Where the dock navigates from: it sits above the router, so it uses the
/// router and the root navigator directly instead of `context`.
class LumenNav {
  static GoRouter? router;
  static const tabPaths = ['/novels', '/downloads', '/profile'];
  static String get path =>
      router?.routerDelegate.currentConfiguration.uri.path ?? '';
  static void go(String p) => router?.go(p);
  static BuildContext? get navContext => rootNavigatorKey.currentContext;
}

/// True while the full player covers the whole screen.
final lumenPlayerCovering = ValueNotifier(false);

/// Counts sheets, dialogs and menus on the app navigator: the dock steps
/// aside while one is open (it lives above the navigator, so it would
/// otherwise float over them).
class LumenPopupObserver extends NavigatorObserver {
  final open = ValueNotifier(0);
  void _add(Route<dynamic>? r, int d) {
    if (r is PopupRoute) open.value = (open.value + d).clamp(0, 99);
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _add(route, 1);
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _add(route, -1);
  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _add(route, -1);
}

final lumenPopupObserver = LumenPopupObserver();

/// One dock for the whole app, drawn above every route (in LumenRoot), so
/// it never moves, flickers or remounts during page transitions. It has
/// its own Overlay for the morph, tooltips and menus.
class LumenDockHost extends StatefulWidget {
  const LumenDockHost({super.key, required this.router});
  final GoRouter router;

  @override
  State<LumenDockHost> createState() => _LumenDockHostState();
}

class _LumenDockHostState extends State<LumenDockHost> {
  late final OverlayEntry _entry = OverlayEntry(
    builder: (_) => ListenableBuilder(
      listenable: Listenable.merge(
          [widget.router.routerDelegate, lumenPopupObserver.open]),
      builder: (context, _) {
        final path = LumenNav.path;
        final popup = lumenPopupObserver.open.value > 0;
        if (path.isEmpty || path == '/login' || path == '/register') {
          return const SizedBox.shrink();
        }
        // Out of the way while typing.
        if (MediaQuery.viewInsetsOf(context).bottom > 0) {
          return const SizedBox.shrink();
        }
        return Align(
          alignment: Alignment.bottomCenter,
          // Hidden (state kept) while a sheet or dialog is up.
          child: Visibility(
            visible: !popup,
            maintainState: true,
            maintainAnimation: true,
            child: LumenDock(
                path: path,
                tabs: LumenNav.tabPaths.any((t) => path.startsWith(t))),
          ),
        );
      },
    ),
  );

  @override
  void initState() {
    super.initState();
    LumenNav.router = widget.router;
  }

  @override
  void dispose() {
    _entry.remove();
    _entry.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: Overlay(initialEntries: [_entry]),
    );
  }
}

/// The Dock (§3.2): one floating liquid-glass capsule replacing the tab bar
/// and mini player. Idle: three glyphs. Playing: it widens to cover, title
/// and a live orb, and the tabs fold into "⋯". Drag it up and it morphs, as
/// one shape, into the full player (§4.4); it can stop anywhere mid-way.
class LumenDock extends ConsumerStatefulWidget {
  const LumenDock({super.key, this.tabs = false, this.path = ''});

  /// Shell tabs (Library / Downloads / You). False on pushed routes.
  final bool tabs;

  /// Current location, so the tab highlight follows navigation.
  final String path;

  @override
  ConsumerState<LumenDock> createState() => _LumenDockState();
}

class _LumenDockState extends ConsumerState<LumenDock>
    with TickerProviderStateMixin {
  late final AnimationController _morph;

  // Swipe-to-dismiss: the bar follows the finger sideways or down; let go
  // far enough (or flick) and it slides away and playback stops.
  final _slide = ValueNotifier(Offset.zero);
  late final AnimationController _slideAnim = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 200));
  bool _downDrag = false;
  final _portal = OverlayPortalController();
  final _capsuleKey = GlobalKey();
  Rect _from = Rect.zero;

  static const height = 64.0;
  static const _tabRow = 46.0;

  LumenTier _tier = LumenTier.full;
  bool get _reduced => _tier == LumenTier.still;

  @override
  void initState() {
    super.initState();
    _morph = AnimationController(vsync: this)
      ..addStatusListener(_onStatus)
      ..addListener(() {
        final covered = _portal.isShowing && _morph.value >= 0.999;
        if (lumenPlayerCovering.value != covered) {
          lumenPlayerCovering.value = covered;
        }
      });
    final root = LumenNav.router?.backButtonDispatcher;
    if (root != null) {
      _back = root.createChildBackButtonDispatcher()..addCallback(_onBack);
    }
  }

  // Back closes the player first. The dock sits above the Router, so it
  // joins the router's back dispatcher directly (what BackButtonListener
  // does inside a route).
  ChildBackButtonDispatcher? _back;

  // Android predictive back only asks the app when the app has said it can
  // handle a pop; on a root tab it hasn't, so Back would close the app.
  // Claim it while the player is open, then hand it back to the router.
  void _claimBack(bool open) {
    if (!mounted) return;
    NavigationNotification(
            canHandlePop: open || (LumenNav.router?.canPop() ?? false))
        .dispatch(context);
  }
  Future<bool> _onBack() async {
    if (!_portal.isShowing) return false;
    close();
    return true;
  }

  @override
  void dispose() {
    lumenPlayerCovering.value = false;
    final back = _back;
    if (back != null) {
      back.removeCallback(_onBack);
      LumenNav.router?.backButtonDispatcher.forget(back);
    }
    _morph.dispose();
    _slideAnim.dispose();
    _slide.dispose();
    super.dispose();
  }

  void _onStatus(AnimationStatus s) {
    final closed = s == AnimationStatus.dismissed ||
        (s == AnimationStatus.completed && _morph.value <= 0.001);
    if (closed && _portal.isShowing) {
      _portal.hide();
      _claimBack(false);
      setState(() {});
    }
  }

  void _captureRect() {
    final box = _capsuleKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    _from = box.localToGlobal(Offset.zero) & box.size;
  }

  void _begin() {
    if (!_portal.isShowing) {
      _captureRect();
      _back?.takePriority();
      _claimBack(true);
      _portal.show();
      setState(() {});
    }
  }

  double get _travel =>
      (_from.top > 0 ? _from.top : MediaQuery.sizeOf(context).height * 0.8);

  Future<void> _slideTo(Offset to, {required bool dismiss}) async {
    final from = _slide.value;
    void step() => _slide.value = Offset.lerp(from, to,
        (dismiss ? Curves.easeIn : Curves.easeOutBack).transform(_slideAnim.value))!;
    _slideAnim
      ..reset()
      ..addListener(step);
    await _slideAnim.forward();
    _slideAnim.removeListener(step);
    if (!dismiss || !mounted) return;
    if (ref.read(lumenSettingsProvider).haptics) LumenHaptics.land();
    await ref.read(playbackCoordinatorProvider).stop();
    if (mounted) _slide.value = Offset.zero;
  }

  void _hDragUpdate(DragUpdateDetails d) =>
      _slide.value += Offset(d.delta.dx, 0);

  void _hDragEnd(DragEndDetails d) {
    final w = MediaQuery.sizeOf(context).width;
    final x = _slide.value.dx;
    final vx = d.velocity.pixelsPerSecond.dx;
    if (x.abs() > w * 0.3 || vx.abs() > 800) {
      final dir = (x.abs() > 1 ? x : vx).sign;
      _slideTo(Offset(dir * w * 1.1, 0), dismiss: true);
    } else {
      _slideTo(Offset.zero, dismiss: false);
    }
  }

  double? _dragFrom; // morph value when the current drag began

  void _dragUpdate(DragUpdateDetails d) {
    // Pulling the closed bar down dismisses it instead of opening.
    if (!_portal.isShowing && (_downDrag || d.delta.dy > 0)) {
      _downDrag = true;
      _slide.value = Offset(0, (_slide.value.dy + d.delta.dy).clamp(0.0, 400.0));
      return;
    }
    _begin();
    _dragFrom ??= _morph.value;
    _morph.stop();
    _morph.value = (_morph.value - d.delta.dy / _travel).clamp(0.0, 1.0);
  }

  void _dragEnd(DragEndDetails d) {
    final vy = d.velocity.pixelsPerSecond.dy;
    if (_downDrag) {
      _downDrag = false;
      final out = _slide.value.dy > 45 || vy > 600;
      _slideTo(out ? const Offset(0, 220) : Offset.zero, dismiss: out);
      return;
    }
    final from = _dragFrom ?? _morph.value;
    _dragFrom = null;
    final bool open;
    if (from > 0.5) {
      // Closing gesture: a short pull or any downward flick closes.
      open = !(vy > 250 || _morph.value < 0.85);
    } else {
      // Opening gesture: a short lift or any upward flick opens.
      open = vy < -250 || _morph.value > 0.15;
    }
    if (!open) _captureRect();
    LumenMotion.run(_morph, open ? 1 : 0, LumenSpring.morph,
        velocity: -vy / _travel, reduced: _reduced);
  }

  void open() {
    _begin();
    LumenMotion.run(_morph, 1, LumenSpring.morph, reduced: _reduced);
  }

  void close() {
    // The dock may have changed shape since opening (one row / two rows).
    _captureRect();
    lumenPlayerCovering.value = false;
    LumenMotion.run(_morph, 0, LumenSpring.morph, reduced: _reduced);
  }

  @override
  Widget build(BuildContext context) {
    // Pushed routes underneath the visible one keep their dock mounted;
    // don't let those subscribe or paint (same rule as GlobalMiniPlayer).
    // A book is loaded (not just "a paragraph is active"): stays put between
    // paragraphs and chapters instead of collapsing and re-expanding.
    final playing = ref.watch(audioStateProvider.select((s) => s.novel != null));
    if (!playing && !widget.tabs) return const SizedBox.shrink();
    _tier = lumenTierOf(context, ref);
    final lite = _tier != LumenTier.full;
    final aura = ref.watch(currentAuraProvider);
    final twoTier = playing && widget.tabs;

    final w = MediaQuery.sizeOf(context).width;
    final capsule = AnimatedBuilder(
      animation: Listenable.merge([_morph, _slide]),
      builder: (context, child) {
        final o = _slide.value;
        final fade = (1 - o.dx.abs() / w - o.dy / 220).clamp(0.0, 1.0);
        return Transform.translate(
          offset: o,
          child: Opacity(
            // The overlay draws the player while it's open.
            opacity: _portal.isShowing ? 0 : fade,
            child: child,
          ),
        );
      },
      child: AnimatedSize(
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic,
        child: SizedBox(
          key: _capsuleKey,
          height: twoTier ? height + _tabRow : height,
          child: LumenGlass(
            radius: twoTier ? 30 : height / 2,
            tint: aura.dominant,
            lite: lite,
            // Bright covers scroll under the dock; without this its icons
            // and title vanish on them.
            scrim: 0.55,
            // The dock is a fixed-height control: cap text growth here.
            // The full player and every screen honour system text size.
            child: MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.3,
              child: !playing
                  ? _TabGlyphs(path: widget.path)
                  : twoTier
                      // Playing on a tab: the player on top, the tabs
                      // underneath, so switching tabs is still one tap.
                      ? Column(children: [
                          SizedBox(
                            height: height,
                            child: _PlayingDockContent(onOpen: open),
                          ),
                          Container(
                              height: 0.5,
                              margin: const EdgeInsets.symmetric(horizontal: 18),
                              color: Colors.white.withValues(alpha: 0.1)),
                          Expanded(
                              child: _TabGlyphs(path: widget.path, compact: true)),
                        ])
                      : _PlayingDockContent(onOpen: open),
            ),
          ),
        ),
      ),
    );

    return OverlayPortal(
      controller: _portal,
      overlayLocation: OverlayChildLocation.rootOverlay,
      overlayChildBuilder: (_) => _MorphLayer(
        progress: _morph,
        from: _from,
        lite: lite,
        onClose: close,
        onDragUpdate: _dragUpdate,
        onDragEnd: _dragEnd,
      ),
      // Publishes its height so bottom controls stay above it.
      child: ReportBottomPlayerHeight(child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Semantics(
            hint: playing ? 'Swipe sideways or down to stop playback' : null,
            child: GestureDetector(
              onVerticalDragUpdate: playing ? _dragUpdate : null,
              onVerticalDragEnd: playing ? _dragEnd : null,
              onHorizontalDragUpdate: playing ? _hDragUpdate : null,
              onHorizontalDragEnd: playing ? _hDragEnd : null,
              child: capsule,
            ),
          ),
        ),
      )),
    );
  }
}

class _TabGlyphs extends StatelessWidget {
  const _TabGlyphs({required this.path, this.compact = false});
  final String path;
  final bool compact;

  static const _tabs = [
    ('/novels', Icons.auto_stories_outlined, Icons.auto_stories, 'Library'),
    ('/downloads', Icons.download_outlined, Icons.download_rounded, 'Downloads'),
    ('/profile', Icons.person_outline, Icons.person, 'You'),
  ];

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        for (final t in _tabs)
          _Glyph(
            icon: path.startsWith(t.$1) ? t.$3 : t.$2,
            label: t.$4,
            active: path.startsWith(t.$1),
            compact: compact,
            onTap: () => LumenNav.go(t.$1),
          ),
      ],
    );
  }
}

class _Glyph extends ConsumerWidget {
  const _Glyph({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
    this.compact = false,
  });
  final IconData icon;
  final String label;
  final bool active;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final aura = ref.watch(currentAuraProvider);
    return Semantics(
      selected: active,
      button: true,
      label: label,
      excludeSemantics: true,
      child: InkResponse(
        onTap: onTap,
        radius: 28,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 22, vertical: compact ? 4 : 8),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              // Glow drawn as a gradient, not a blurred shadow: the dock is
              // on screen all the time and redraws with every pulse.
              SoftGlow(
                color: active
                    ? aura.dominant.withValues(alpha: 0.55)
                    : Colors.transparent,
                spread: 9,
                child: Icon(icon,
                    size: 22,
                    color: active ? LumenColors.ink : LumenColors.inkLow),
              ),
              const SizedBox(height: 3),
              AnimatedContainer(
                duration: const Duration(milliseconds: 250),
                width: active ? 4 : 0,
                height: 4,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(colors: [
                    Color.lerp(aura.dominant, Colors.white, 0.4)!,
                    aura.dominant,
                  ]),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PlayingDockContent extends ConsumerWidget {
  const _PlayingDockContent({required this.onOpen});
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(audioStateProvider);
    final steady = ref.watch(steadyNarratingProvider);
    final sleep = ref.watch(sleepTimerProvider.select((t) => t.isActive));
    final novel = s.novel;
    return Row(
      children: [
        const SizedBox(width: 14),
        if (novel != null)
          BookCover(slug: novel.slug, title: novel.title, width: 26),
        const SizedBox(width: 12),
        Expanded(
          child: Semantics(
            button: true,
            hint: 'Opens the player. Or drag the dock up.',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onOpen,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(novel?.title ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: LumenColors.ink)),
                  Text(
                    '${sleep ? '☾ ' : ''}${nowPlayingLabel(s.chapter)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: LumenColors.inkMid),
                  ),
                ],
              ),
            ),
          ),
        ),
        Semantics(
          button: true,
          label: steady ? 'Pause' : 'Play',
          excludeSemantics: true,
          child: GestureDetector(
            onTap: () {
              if (ref.read(lumenSettingsProvider).haptics) LumenHaptics.land();
              lumenToggle(ref);
            },
            child: Stack(
              alignment: Alignment.center,
              children: [
                const OrbVisual(size: 52),
                Icon(
                  steady ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  size: 20,
                  color: Colors.white.withValues(alpha: 0.85),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 12),
      ],
    );
  }
}

/// The shape in flight between dock and full player, in the root overlay.
class _MorphLayer extends StatelessWidget {
  const _MorphLayer({
    required this.progress,
    required this.from,
    required this.lite,
    required this.onClose,
    required this.onDragUpdate,
    required this.onDragEnd,
  });

  final AnimationController progress;
  final Rect from;
  final bool lite;
  final VoidCallback onClose;
  final GestureDragUpdateCallback onDragUpdate;
  final GestureDragEndCallback onDragEnd;

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    // The player as one opaque layer, built once; the animation only moves
    // it (a transform), so opening and closing cost almost nothing.
    final player = RepaintBoundary(
      child: ColoredBox(
        color: const Color(0xFF060608),
        child: _FullPlayer(
          onClose: onClose,
          onDragUpdate: onDragUpdate,
          onDragEnd: onDragEnd,
        ),
      ),
    );
    return AnimatedBuilder(
      animation: progress,
      child: player,
      builder: (context, child) {
        final t = progress.value.clamp(0.0, 1.0);
        // Rises from the dock: starts with its top at the dock's top.
        final travel = (from.top > 0 ? from.top : screen.height * 0.85);
        final dy = (1 - t) * travel;
        final radius = 28.0 * (1 - t);
        return Stack(
          children: [
            Positioned.fill(
              child: IgnorePointer(
                ignoring: t < 0.05,
                child: GestureDetector(
                  onTap: onClose,
                  child: ColoredBox(
                      color: Colors.black.withValues(alpha: 0.5 * t)),
                ),
              ),
            ),
            Positioned.fill(
              child: IgnorePointer(
                // An almost-closed player must not swallow taps meant for
                // the page underneath.
                ignoring: t < 0.3,
                child: Transform.translate(
                  offset: Offset(0, dy),
                  child: Opacity(
                    opacity: (t / 0.15).clamp(0.0, 1.0),
                    child: ClipRRect(
                      borderRadius:
                          BorderRadius.vertical(top: Radius.circular(radius)),
                      child: child,
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Full player (§4.4): the spoken paragraph with word light, a huge orb with
/// the chapter light trail, and glass chips. Buttons mirror every orb
/// gesture.
class _FullPlayer extends ConsumerWidget {
  const _FullPlayer({
    required this.onClose,
    required this.onDragUpdate,
    required this.onDragEnd,
  });
  final VoidCallback onClose;
  final GestureDragUpdateCallback onDragUpdate;
  final GestureDragEndCallback onDragEnd;

  static const _speeds = [1.0, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0, 0.75];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(audioStateProvider);
    final steady = ref.watch(steadyNarratingProvider);
    final coord = ref.read(playbackCoordinatorProvider);
    final aura = ref.watch(currentAuraProvider);
    // The player sits on a solid background: blurring behind its chips
    // would cost a backdrop pass per chip per frame for no visible change.
    const lite = true;
    final idx = s.currentIndex;
    final text = idx != null && idx < s.content.length ? s.content[idx] : '';
    final size = MediaQuery.sizeOf(context);
    final orb = (size.width * 0.62).clamp(180.0, 300.0);

    return Material(
      type: MaterialType.transparency,
      child: SafeArea(
        child: Column(
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onVerticalDragUpdate: onDragUpdate,
              onVerticalDragEnd: onDragEnd,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
                child: Column(
                  children: [
                    Container(
                      width: 40,
                      height: 4,
                      margin: const EdgeInsets.only(top: 6, bottom: 4),
                      decoration: BoxDecoration(
                        color: Colors.white24,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    Row(
                      children: [
                        IconButton(
                          tooltip: 'Close player',
                          onPressed: onClose,
                          icon: const Icon(Icons.keyboard_arrow_down_rounded,
                              size: 30),
                        ),
                        Expanded(
                          child: Column(
                            children: [
                              Text('NOW PLAYING', style: LumenText.label()),
                              const SizedBox(height: 2),
                              Text(
                                s.novel?.title ?? '',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    color: LumenColors.ink),
                              ),
                              Text(
                                nowPlayingLabel(s.chapter),
                                style: TextStyle(
                                    fontSize: 12, color: LumenColors.inkMid),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 48),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            // The spoken paragraph, on a matte backing (text never sits on
            // moving light).
            Expanded(
              child: Container(
                margin: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(LumenRadius.md),
                ),
                // Pulling down at the top of the text closes the player
                // (the text box scrolls, so it would otherwise eat swipes).
                child: _PullToClose(
                  onDragUpdate: onDragUpdate,
                  onDragEnd: onDragEnd,
                  child: SingleChildScrollView(
                    child: WordLightText(
                      key: ValueKey('fp-${s.chapter?.chapterNumber}-$idx'),
                      paragraphIndex: idx,
                      text: text,
                      style: const TextStyle(
                        fontFamily: AppText.serifFamily,
                        fontFamilyFallback: AppText.serifFallback,
                        fontSize: 21,
                        height: 1.55,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            VoiceOrb(size: orb, onSwipeDown: onClose),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  tooltip: 'Previous paragraph',
                  iconSize: 30,
                  onPressed: coord.playPrevious,
                  icon: const Icon(Icons.skip_previous_rounded),
                ),
                const SizedBox(width: 20),
                IconButton.filled(
                  tooltip: steady ? 'Pause' : 'Play',
                  iconSize: 34,
                  style: IconButton.styleFrom(
                    backgroundColor: aura.dominant.withValues(alpha: 0.9),
                    foregroundColor: Colors.black,
                  ),
                  onPressed: () => lumenToggle(ref),
                  icon: Icon(steady
                      ? Icons.pause_rounded
                      : Icons.play_arrow_rounded),
                ),
                const SizedBox(width: 20),
                IconButton(
                  tooltip: 'Next paragraph',
                  iconSize: 30,
                  onPressed: coord.playNext,
                  icon: const Icon(Icons.skip_next_rounded),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              child: Row(
                children: [
                  if (s.novel != null &&
                      s.chapter != null &&
                      s.chapter!.chapterNumber !=
                          PlaybackCoordinator.recapChapterNumber)
                    RecapChip(
                      novel: s.novel!,
                      resumeChapter: s.chapter!.chapterNumber,
                      resumeParagraph: s.currentIndex ?? 0,
                      lumen: true,
                      trailingGap: 8,
                    ),
                  _Chip(
                    lite: lite,
                    icon: Icons.speed_rounded,
                    label: '${s.playbackSpeed.toStringAsFixed(2)}×',
                    tooltip: 'Speed (or pinch the orb)',
                    onTap: () {
                      final i = _speeds.indexWhere(
                          (v) => (v - s.playbackSpeed).abs() < 0.01);
                      coord.setSpeed(_speeds[(i + 1) % _speeds.length]);
                    },
                  ),
                  // Only this chip follows the per-second countdown.
                  Consumer(
                    builder: (context, ref, _) => _Chip(
                      lite: lite,
                      icon: Icons.bedtime_outlined,
                      label: sleepLabel(ref.watch(sleepTimerProvider)),
                      tooltip: 'Sleep timer (or long-press the orb)',
                      onTap: () => cycleSleepTimer(ref),
                    ),
                  ),
                  _Chip(
                    lite: lite,
                    icon: Icons.record_voice_over_outlined,
                    label: 'Voices & more',
                    onTap: () {
                      onClose();
                      final nav = LumenNav.navContext;
                      if (nav != null) {
                        // After the app underneath is visible again.
                        WidgetsBinding.instance.addPostFrameCallback(
                            (_) => showVoicesSheet(nav));
                      }
                    },
                  ),
                  _Chip(
                    lite: lite,
                    icon: Icons.menu_book_outlined,
                    label: 'Read along',
                    onTap: () => _readAlong(context, ref),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _readAlong(BuildContext context, WidgetRef ref) {
    final s = ref.read(audioStateProvider);
    final novel = s.novel;
    final chapter = s.chapter;
    if (novel == null || chapter == null) return;
    final args = ReaderArgs(
        novel: novel, chapter: chapter, startParagraph: s.currentIndex);
    final router = LumenNav.router;
    if (router == null) return;
    final onReader =
        router.routerDelegate.currentConfiguration.uri.path == '/reader';
    onClose();
    // Let the morph start closing first, then navigate.
    unawaited(Future.delayed(const Duration(milliseconds: 120), () {
      onReader
          ? router.pushReplacement('/reader', extra: args)
          : router.push('/reader', extra: args);
    }));
  }
}

class _Chip extends StatelessWidget {
  const _Chip({
    required this.lite,
    required this.icon,
    required this.label,
    required this.onTap,
    this.tooltip,
  });
  final bool lite;
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final chip = Padding(
      padding: const EdgeInsets.only(right: 8),
      child: GestureDetector(
        onTap: onTap,
        child: LumenGlass(
          radius: LumenRadius.pill,
          lite: lite,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 18, color: LumenColors.inkHigh),
              const SizedBox(width: 8),
              Text(label,
                  style: const TextStyle(fontSize: 13, color: LumenColors.ink)),
            ],
          ),
        ),
      ),
    );
    return Semantics(
      button: true,
      child: tooltip == null ? chip : Tooltip(message: tooltip!, child: chip),
    );
  }
}

/// Forwards a downward pull past the top of a scroll view to the player's
/// close drag.
class _PullToClose extends StatefulWidget {
  const _PullToClose(
      {required this.child, required this.onDragUpdate, required this.onDragEnd});
  final Widget child;
  final GestureDragUpdateCallback onDragUpdate;
  final GestureDragEndCallback onDragEnd;

  @override
  State<_PullToClose> createState() => _PullToCloseState();
}

class _PullToCloseState extends State<_PullToClose> {
  bool _pulling = false;

  bool _on(ScrollNotification n) {
    if (n is OverscrollNotification && n.dragDetails != null && n.overscroll < 0) {
      _pulling = true;
      widget.onDragUpdate(DragUpdateDetails(
        globalPosition: n.dragDetails!.globalPosition,
        delta: Offset(0, -n.overscroll),
        primaryDelta: -n.overscroll,
      ));
    } else if (n is ScrollEndNotification && _pulling) {
      _pulling = false;
      final v = n.dragDetails?.velocity ?? Velocity.zero;
      widget.onDragEnd(DragEndDetails(
          velocity: v, primaryVelocity: v.pixelsPerSecond.dy));
    }
    return false;
  }

  @override
  Widget build(BuildContext context) => NotificationListener<ScrollNotification>(
        onNotification: _on,
        // Clamping physics reports overscroll (bouncing would swallow it).
        child: ScrollConfiguration(
          behavior: ScrollConfiguration.of(context)
              .copyWith(physics: const ClampingScrollPhysics(), overscroll: false),
          child: widget.child,
        ),
      );
}
