import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../providers/audio_providers.dart';
import '../providers/playback_coordinator.dart';
import '../providers/sleep_timer_provider.dart';
import '../router.dart';
import '../widgets/book_cover.dart';
import '../widgets/bottom_player_height.dart';
import 'aura_palette.dart';
import 'chapter_names.dart';
import 'listening_time.dart';
import 'lumen_backdrop.dart';
import 'lumen_fx.dart';
import 'lumen_player.dart';
import 'lumen_settings.dart';
import 'lumen_tokens.dart';
import 'playback_pulse.dart';

/// Where the dock navigates from: it sits above the router, so it uses the
/// router and the root navigator directly instead of `context`.
class LumenNav {
  static GoRouter? router;
  static const tabPaths = ['/novels', '/downloads', '/profile'];

  /// The page on top. Not the configuration's `uri`: that stays on the tab
  /// when a book or the reader is pushed over it.
  static String get path {
    final stack = router?.routerDelegate.currentConfiguration;
    return stack == null || stack.isEmpty ? '' : stack.last.matchedLocation;
  }

  static void go(String p) => router?.go(p);
  static BuildContext? get navContext => rootNavigatorKey.currentContext;
}

/// True while the full player covers the whole screen.
final lumenPlayerCovering = ValueNotifier(false);

/// The reader sets this while someone just listens: the controls step aside
/// and come back on touch.
final lumenReaderQuiet = ValueNotifier(false);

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
      listenable: Listenable.merge([
        widget.router.routerDelegate,
        lumenPopupObserver.open,
      ]),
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
              tabs: LumenNav.tabPaths.any((t) => path.startsWith(t)),
            ),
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

/// Bottom of every screen: a solid mini player while a book is loaded, and
/// the tabs on the three main pages. Drag the mini player up and the full
/// player rises with the finger; it can stop anywhere mid-way.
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
    vsync: this,
    duration: const Duration(milliseconds: 200),
  );
  bool _downDrag = false;
  final _portal = OverlayPortalController();
  final _capsuleKey = GlobalKey();
  Rect _from = Rect.zero;

  bool _reduced = false;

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
      canHandlePop: open || (LumenNav.router?.canPop() ?? false),
    ).dispatch(context);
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
    final closed =
        s == AnimationStatus.dismissed ||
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
    void step() => _slide.value = Offset.lerp(
      from,
      to,
      (dismiss ? Curves.easeIn : Curves.easeOutBack).transform(
        _slideAnim.value,
      ),
    )!;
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
      _slide.value = Offset(
        0,
        (_slide.value.dy + d.delta.dy).clamp(0.0, 400.0),
      );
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
    LumenMotion.run(
      _morph,
      open ? 1 : 0,
      LumenSpring.morph,
      velocity: -vy / _travel,
      reduced: _reduced,
    );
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
    // A book is loaded (not just "a paragraph is active"): stays put between
    // paragraphs and chapters instead of collapsing and re-expanding.
    final playing = ref.watch(
      audioStateProvider.select((s) => s.novel != null),
    );
    if (!playing && !widget.tabs) return const SizedBox.shrink();
    _reduced = lumenReduced(context);

    final w = MediaQuery.sizeOf(context).width;
    final mini = AnimatedBuilder(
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
      child: SizedBox(
        key: _capsuleKey,
        height: MediaQuery.textScalerOf(context).scale(1) > 1.15 ? 74 : 66,
        child: _MiniPlayer(onOpen: open),
      ),
    );

    return OverlayPortal(
      controller: _portal,
      overlayLocation: OverlayChildLocation.rootOverlay,
      overlayChildBuilder: (_) => _MorphLayer(
        progress: _morph,
        from: _from,
        onClose: close,
        onDragUpdate: _dragUpdate,
        onDragEnd: _dragEnd,
      ),
      // Publishes its height so bottom controls stay above it.
      child: ReportBottomPlayerHeight(
        child: ValueListenableBuilder<bool>(
          valueListenable: lumenReaderQuiet,
          builder: (_, quiet, child) => IgnorePointer(
            ignoring: quiet,
            child: AnimatedOpacity(
              opacity: quiet ? 0 : 1,
              duration: const Duration(milliseconds: 260),
              child: child,
            ),
          ),
          // Solid behind the controls; the page fades out just above them.
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              IgnorePointer(
                child: Container(
                  height: 20,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        LumenColors.base.withValues(alpha: 0),
                        LumenColors.base,
                      ],
                    ),
                  ),
                ),
              ),
              ColoredBox(
                color: LumenColors.base,
                child: SafeArea(
                  top: false,
                  // Fixed-height controls: cap text growth here. The full player
                  // and every screen honour system text size.
                  child: MediaQuery.withClampedTextScaling(
                    maxScaleFactor: 1.3,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (playing)
                          Padding(
                            padding: EdgeInsets.fromLTRB(
                              12,
                              0,
                              12,
                              widget.tabs ? 0 : 12,
                            ),
                            child: Semantics(
                              hint: 'Swipe sideways or down to stop playback',
                              child: GestureDetector(
                                onVerticalDragUpdate: _dragUpdate,
                                onVerticalDragEnd: _dragEnd,
                                onHorizontalDragUpdate: _hDragUpdate,
                                onHorizontalDragEnd: _hDragEnd,
                                child: mini,
                              ),
                            ),
                          ),
                        if (widget.tabs) _Tabs(path: widget.path),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Library, Downloads, You, with a pill that slides to the open one.
class _Tabs extends ConsumerWidget {
  const _Tabs({required this.path});
  final String path;

  static const _tabs = [
    ('/novels', 'Library', Icons.auto_stories_outlined, Icons.auto_stories),
    ('/downloads', 'Downloads', Icons.download_outlined, Icons.download),
    ('/profile', 'You', Icons.person_outline_rounded, Icons.person_rounded),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accent = ref.watch(currentAccentProvider);
    final open = _tabs.indexWhere((t) => path.startsWith(t.$1));
    return SizedBox(
      height: 68,
      child: Stack(
        children: [
          if (open >= 0)
            AnimatedAlign(
              duration: lumenReduced(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 260),
              curve: Curves.easeOutCubic,
              alignment: Alignment(open - 1.0, -1),
              child: FractionallySizedBox(
                widthFactor: 1 / _tabs.length,
                child: Center(
                  heightFactor: 1,
                  child: Container(
                    margin: const EdgeInsets.only(top: 8),
                    width: 60,
                    height: 32,
                    decoration: BoxDecoration(
                      color: lumenTint(accent, 0.24),
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                ),
              ),
            ),
          Row(
            children: [
              for (final (i, (route, label, icon, filled)) in _tabs.indexed)
                Expanded(
                  child: Semantics(
                    selected: i == open,
                    button: true,
                    child: InkResponse(
                      onTap: () => LumenNav.go(route),
                      radius: 44,
                      child: Column(
                        children: [
                          const SizedBox(height: 8),
                          SizedBox(
                            height: 32,
                            child: Icon(
                              i == open ? filled : icon,
                              size: 22,
                              color: i == open ? accent : LumenColors.muted,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            label,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: i == open
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                              color: i == open
                                  ? LumenColors.ink
                                  : LumenColors.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MiniPlayer extends ConsumerWidget {
  const _MiniPlayer({required this.onOpen});
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(audioStateProvider);
    final steady = ref.watch(steadyNarratingProvider);
    final sleep = ref.watch(sleepTimerProvider.select((t) => t.isActive));
    final accent = ref.watch(currentAccentProvider);
    final timeline = ref.watch(chapterTimelineProvider);
    final novel = s.novel;
    final chapter = s.chapter;
    final done = timeline.fractionAt(s.currentIndex ?? 0);
    final where = [
      if (chapter != null) ChapterName.of(chapter).short,
      if (s.content.isNotEmpty) timeline.leftLabel(done, s.playbackSpeed),
    ].join(' · ');
    return ClipRSuperellipse(
      borderRadius: BorderRadius.circular(22),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 450),
        color: lumenTint(accent, 0.17),
        child: Row(
          children: [
            const SizedBox(width: 10),
            if (novel != null)
              BookCover(
                slug: novel.slug,
                title: novel.title,
                width: 32,
                radius: 7,
              ),
            const SizedBox(width: 12),
            Expanded(
              child: Semantics(
                container: true,
                button: true,
                hint: 'Opens the player',
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onOpen,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        novel?.title ?? '',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          height: 1.3,
                          fontWeight: FontWeight.w600,
                          color: LumenColors.ink,
                        ),
                      ),
                      Row(
                        children: [
                          if (sleep)
                            const Padding(
                              padding: EdgeInsets.only(right: 4),
                              child: Icon(
                                Icons.bedtime_outlined,
                                size: 13,
                                color: LumenColors.muted,
                                semanticLabel: 'Sleep timer on',
                              ),
                            ),
                          Expanded(
                            child: Text(
                              where,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: LumenText.small,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: steady ? 'Pause' : 'Play',
              constraints: const BoxConstraints.tightFor(width: 48, height: 48),
              padding: EdgeInsets.zero,
              color: LumenColors.ink,
              onPressed: () {
                if (ref.read(lumenSettingsProvider).haptics) {
                  LumenHaptics.land();
                }
                lumenToggle(ref);
              },
              // The ring is how far the chapter has come.
              icon: Stack(
                alignment: Alignment.center,
                children: [
                  ExcludeSemantics(
                    child: SizedBox.square(
                      dimension: 42,
                      child: CircularProgressIndicator(
                        value: done,
                        strokeWidth: 2.5,
                        strokeCap: StrokeCap.round,
                        color: accent,
                        backgroundColor: LumenColors.ink.withValues(
                          alpha: 0.14,
                        ),
                      ),
                    ),
                  ),
                  Icon(
                    steady ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    size: 24,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
          ],
        ),
      ),
    );
  }
}

/// The shape in flight between dock and full player, in the root overlay.
class _MorphLayer extends StatelessWidget {
  const _MorphLayer({
    required this.progress,
    required this.from,
    required this.onClose,
    required this.onDragUpdate,
    required this.onDragEnd,
  });

  final AnimationController progress;
  final Rect from;
  final VoidCallback onClose;
  final GestureDragUpdateCallback onDragUpdate;
  final GestureDragEndCallback onDragEnd;

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    // The player as one opaque layer, built once; the animation only moves
    // it (a transform), so opening and closing cost almost nothing.
    final player = RepaintBoundary(
      child: Consumer(
        builder: (_, ref, player) => LumenBackdrop(
          accent: ref.watch(currentAccentProvider),
          child: player!,
        ),
        child: LumenPlayer(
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
                    color: Colors.black.withValues(alpha: 0.5 * t),
                  ),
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
                      borderRadius: BorderRadius.vertical(
                        top: Radius.circular(radius),
                      ),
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
