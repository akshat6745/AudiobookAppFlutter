import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../lumen/aura_palette.dart';
import '../lumen/lumen_settings.dart';
import '../models/novel.dart';
import '../providers/ai_providers.dart';
import '../services/ai_api.dart';
import '../theme/app_theme.dart';

/// Opens "Ask the book" and "Characters so far" for [novel] as one sheet,
/// with tabs when both are available. The server limits both to the
/// listener's saved position, so nothing here can spoil the story.
Future<void> showStorySheet(BuildContext context, Novel novel) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: false,
    builder: (_) => FractionallySizedBox(
      heightFactor: 0.94,
      child: StorySheet(novel: novel),
    ),
  );
}

/// Whether the sheet has anything to show for [slug].
bool storyAvailable(WidgetRef ref, String slug) {
  final features = ref.watch(aiFeaturesProvider).valueOrNull ?? const {};
  final cast = ref.watch(castProvider(slug)).valueOrNull;
  return features.contains('ask') || cast != null;
}

/// Entry point: an app-bar icon ([chip] false) or a quick-action chip.
/// Renders nothing until the server offers Ask or a cast exists.
class StoryButton extends ConsumerWidget {
  const StoryButton({
    super.key,
    required this.novel,
    this.chip = false,
    this.onPressed,
  });

  final Novel novel;

  /// Instead of opening the sheet from here (the player has no Navigator).
  final VoidCallback? onPressed;
  final bool chip;

  static const label = 'Ask & characters';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!storyAvailable(ref, novel.slug)) return const SizedBox.shrink();
    final open = onPressed ?? () => showStorySheet(context, novel);
    if (chip) {
      return ActionChip(
        avatar: const Icon(Icons.forum_outlined, size: 18),
        label: const Text(label),
        onPressed: open,
      );
    }
    return IconButton(
      tooltip: label,
      color: onPressed == null ? null : Theme.of(context).colorScheme.onSurface,
      icon: const Icon(Icons.forum_outlined),
      onPressed: open,
    );
  }
}

/// The one accent of the sheet: the playing book's in Lumen, else amber.
Color _accent(WidgetRef ref) => ref.watch(lumenEnabledProvider)
    ? ref.watch(currentAccentProvider)
    : AppColors.primary;

/// Too little height for everything around the answers: a phone on its side
/// with the keyboard open, or with very large text.
bool _short(BuildContext context) =>
    MediaQuery.sizeOf(context).height - MediaQuery.viewInsetsOf(context).bottom <
    MediaQuery.textScalerOf(context).scale(330);

/// While typing in so little height, only the question field stays.
bool _onlyFieldFits(BuildContext context) =>
    _short(context) && MediaQuery.viewInsetsOf(context).bottom > 0;

class StorySheet extends ConsumerWidget {
  const StorySheet({super.key, required this.novel});

  final Novel novel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final askOn = (ref.watch(aiFeaturesProvider).valueOrNull ?? const {})
        .contains('ask');
    final cast = ref.watch(castProvider(novel.slug)).valueOrNull;
    final tabs = <(String, Widget)>[
      if (askOn) ('Ask', _AskTab(slug: novel.slug)),
      if (cast != null) ('Characters', _CastTab(cast: cast)),
    ];

    final Widget title = tabs.length > 1
        ? TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            dividerHeight: 0,
            tabs: [for (final t in tabs) Tab(text: t.$1)],
          )
        : Padding(
            padding: const EdgeInsets.only(left: AppSpace.md),
            child: Text(
              tabs.isEmpty ? novel.title : tabs.single.$1,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
          );
    final sheet = Column(
      children: [
        // One row, so the answers keep the screen.
        if (_onlyFieldFits(context))
          const SizedBox.shrink()
        else
          Padding(
          padding: const EdgeInsets.fromLTRB(
              AppSpace.md, AppSpace.md, AppSpace.md, 0),
          child: Row(
            children: [
              Expanded(
                child: Align(alignment: Alignment.centerLeft, child: title),
              ),
              IconButton(
                tooltip: 'Close',
                icon: const Icon(Icons.close_rounded),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
        ),
        Expanded(
          child: switch (tabs.length) {
            0 => const Center(
              child: Text(
                'Nothing here yet.',
                style: TextStyle(color: AppColors.textMuted),
              ),
            ),
            1 => tabs.single.$2,
            _ => TabBarView(children: [for (final t in tabs) t.$2]),
          },
        ),
      ],
    );
    return tabs.length > 1
        ? DefaultTabController(length: tabs.length, child: sheet)
        : sheet;
  }
}

const _suggestions = [
  'What just happened?',
  "Remind me who's who so far",
  'Why does this matter?',
];

class _AskTab extends ConsumerStatefulWidget {
  const _AskTab({required this.slug});
  final String slug;

  @override
  ConsumerState<_AskTab> createState() => _AskTabState();
}

class _AskTabState extends ConsumerState<_AskTab>
    with AutomaticKeepAliveClientMixin {
  final _draft = TextEditingController();
  final _scroll = ScrollController();

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _draft.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _send(String q) {
    if (q.trim().isEmpty) return;
    _draft.clear();
    ref.read(askProvider(widget.slug).notifier).send(q);
    // The list runs from the bottom: 0 is the latest answer.
    if (_scroll.hasClients) {
      _scroll.animateTo(
        0,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final scheme = Theme.of(context).colorScheme;
    final turns = ref.watch(askProvider(widget.slug));
    final busy = turns.isNotEmpty && turns.last.pending;
    final spoilers = ref.watch(askSpoilersProvider(widget.slug));
    final accent = _accent(ref);
    final status = ref.watch(aiStatusProvider).valueOrNull;
    final left = status?.freeAsksLeft;
    final needsPro = status?.needsPro ?? false;
    final short = _short(context);
    final onlyField = _onlyFieldFits(context);

    return Column(
      children: [
        Expanded(
          child: turns.isEmpty
              ? Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(
                        horizontal: AppSpace.xxl),
                    child: Column(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(18),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: accent.withValues(alpha: 0.16),
                          ),
                          child: Icon(Icons.auto_awesome_rounded,
                              size: 28, color: accent),
                        ),
                        const SizedBox(height: AppSpace.xl),
                        Text(
                          spoilers
                              ? 'Ask about anything in the book.'
                              : 'Ask about anything you\'ve heard so far.',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontFamily: AppText.serifFamily,
                            fontFamilyFallback: AppText.serifFallback,
                            fontSize: 20,
                            height: 1.4,
                          ),
                        ),
                        const SizedBox(height: AppSpace.md),
                        const Text(
                          'Answers are written by AI and can be wrong.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13,
                            color: AppColors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              // From the bottom up, so it opens at the latest answer.
              : Align(
                  alignment: Alignment.bottomCenter,
                  child: ListView.builder(
                    controller: _scroll,
                    reverse: true,
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(
                      AppSpace.xl,
                      AppSpace.lg,
                      AppSpace.xl,
                      0,
                    ),
                    itemCount: turns.length,
                    itemBuilder: (_, i) => _TurnView(
                      turn: turns[turns.length - 1 - i],
                      accent: accent,
                      onRetry: i == 0 && !needsPro
                          ? ref.read(askProvider(widget.slug).notifier).retry
                          : null,
                    ),
                  ),
                ),
        ),
        if (needsPro)
          _ProCard(accent: accent, usedToday: left != null)
        else ...[
        // Always before the first question, then only when running low.
        if (!short && left != null && (turns.isEmpty || left <= 2))
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpace.sm),
            child: Text(
              left == 1
                  ? '1 free question left today'
                  : '$left free questions left today',
              style: const TextStyle(fontSize: 13, color: AppColors.textMuted),
            ),
          ),
        if (!short) SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
          child: Row(
            children: [
              for (final s in _suggestions)
                Padding(
                  padding: const EdgeInsets.only(right: AppSpace.sm),
                  child: ActionChip(
                    label: Text(s),
                    side: BorderSide.none,
                    shape: const StadiumBorder(),
                    backgroundColor: scheme.surfaceContainerHigh,
                    onPressed: busy ? null : () => _send(s),
                  ),
                ),
            ],
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              AppSpace.lg,
              AppSpace.sm,
              AppSpace.lg,
              AppSpace.xs + MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: Column(
              children: [
                TextField(
                  controller: _draft,
                  maxLength: 300,
                  minLines: 1,
                  maxLines: onlyField ? 1 : 4,
                  textInputAction: TextInputAction.send,
                  onSubmitted: busy ? null : _send,
                  decoration: InputDecoration(
                    hintText: 'Ask the book',
                    counterText: '',
                    fillColor: scheme.surfaceContainerHigh,
                    border: const OutlineInputBorder(
                      borderRadius: BorderRadius.all(Radius.circular(27)),
                      borderSide: BorderSide.none,
                    ),
                    contentPadding: const EdgeInsets.fromLTRB(20, 16, 8, 16),
                    suffixIcon: Padding(
                      padding: const EdgeInsets.all(5),
                      child: IconButton.filled(
                        tooltip: 'Ask',
                        style: IconButton.styleFrom(backgroundColor: accent),
                        onPressed: busy ? null : () => _send(_draft.text),
                        icon: Icon(
                          Icons.arrow_upward_rounded,
                          size: 22,
                          color: busy ? null : Colors.black,
                        ),
                      ),
                    ),
                  ),
                ),
                if (!onlyField) const SizedBox(height: AppSpace.xs),
                if (!onlyField) _SpoilerSwitch(
                  on: spoilers,
                  accent: accent,
                  onChanged: (v) => ref
                      .read(askSpoilersProvider(widget.slug).notifier)
                      .state = v,
                ),
              ],
            ),
          ),
        ),
        ],
      ],
    );
  }
}

/// Takes the question box's place when this plan has no questions left.
class _ProCard extends StatelessWidget {
  const _ProCard({required this.accent, required this.usedToday});
  final Color accent;

  /// Today's free questions are used up (else Ask is Pro only).
  final bool usedToday;

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: Container(
      width: double.infinity,
      margin: const EdgeInsets.all(AppSpace.lg),
      padding: const EdgeInsets.all(AppSpace.xl),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppRadius.sheet),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            usedToday
                ? "That's today's free questions"
                : 'Ask is part of Pro',
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: AppSpace.xs),
          Text(
            usedToday
                ? 'You get more tomorrow. Higher limits are coming with Pro.'
                : 'Pro is coming soon.',
            style: const TextStyle(
              fontSize: 14,
              height: 1.45,
              color: AppColors.textMuted,
            ),
          ),
        ],
      ),
    ),
  );
}

/// Off: answers use only what has been heard. On: the whole book.
class _SpoilerSwitch extends StatelessWidget {
  const _SpoilerSwitch({
    required this.on,
    required this.accent,
    required this.onChanged,
  });
  final bool on;
  final Color accent;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: () => onChanged(!on),
      child: Padding(
        padding: const EdgeInsets.only(left: AppSpace.md),
        child: Row(
          children: [
            Icon(
              on ? Icons.visibility_rounded : Icons.visibility_off_outlined,
              size: 20,
              color: on ? accent : AppColors.textMuted,
            ),
            const SizedBox(width: AppSpace.md),
            Expanded(
              child: Text.rich(
                TextSpan(
                  text: 'Spoilers',
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                  children: [
                    TextSpan(
                      text: on ? '  The whole book' : '  Only what you\'ve heard',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w400,
                        color: AppColors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Switch(
              value: on,
              onChanged: onChanged,
              trackOutlineColor:
                  const WidgetStatePropertyAll(Colors.transparent),
              activeTrackColor: accent,
              activeThumbColor: Colors.black,
            ),
          ],
        ),
      ),
    ),
  );
}

class _TurnView extends StatelessWidget {
  const _TurnView({required this.turn, required this.accent, this.onRetry});
  final AskTurn turn;
  final Color accent;

  /// Set for the latest question, which can be asked again if it failed.
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 26),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: Container(
              margin: const EdgeInsets.only(left: 48),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.16),
                borderRadius: const BorderRadius.all(
                  Radius.circular(20),
                ).copyWith(bottomRight: const Radius.circular(6)),
              ),
              child: Text(turn.question, style: const TextStyle(fontSize: 15)),
            ),
          ),
          const SizedBox(height: AppSpace.lg),
          if (turn.pending)
            const Text(
              'Thinking…',
              style: TextStyle(color: AppColors.textMuted),
            ),
          if (turn.error != null) ...[
            Text(turn.error!, style: const TextStyle(color: AppColors.error)),
            if (onRetry != null)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: accent,
                    padding: EdgeInsets.zero,
                  ),
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: const Text('Try again'),
                ),
              ),
          ],
          if (turn.answer != null) ...[
            SelectableText(
              turn.answer!,
              style: const TextStyle(
                fontFamily: AppText.serifFamily,
                fontFamilyFallback: AppText.serifFallback,
                fontSize: 18,
                height: 1.55,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              turn.spoilers ? 'Spoilers · ${turn.sourceNote}' : turn.sourceNote,
              style: TextStyle(
                fontSize: 13,
                color: turn.spoilers ? AppColors.error : accent,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _CastTab extends StatefulWidget {
  const _CastTab({required this.cast});
  final List<CastMember> cast;

  @override
  State<_CastTab> createState() => _CastTabState();
}

class _CastTabState extends State<_CastTab> {
  static const _searchFrom = 10;
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final shown = widget.cast.where((c) => c.matches(_query)).toList();
    return ListView(
      padding: const EdgeInsets.only(bottom: AppSpace.xl),
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(
            AppSpace.xl,
            AppSpace.lg,
            AppSpace.xl,
            AppSpace.sm,
          ),
          child: Text(
            'Who you\'ve met, up to the start of this chapter.',
            style: TextStyle(fontSize: 12, color: AppColors.textMuted),
          ),
        ),
        if (widget.cast.length >= _searchFrom)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpace.xl,
              AppSpace.xs,
              AppSpace.xl,
              AppSpace.sm,
            ),
            child: TextField(
              onChanged: (v) => setState(() => _query = v),
              decoration: const InputDecoration(
                hintText: 'Find a character',
                prefixIcon: Icon(Icons.search_rounded),
                isDense: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.all(
                    Radius.circular(AppRadius.sheet),
                  ),
                ),
              ),
            ),
          ),
        for (final c in shown) _CastTile(member: c),
        if (shown.isEmpty)
          const Padding(
            padding: EdgeInsets.all(AppSpace.xl),
            child: Text(
              'No one by that name yet.',
              style: TextStyle(color: AppColors.textMuted),
            ),
          ),
      ],
    );
  }
}

class _CastTile extends StatelessWidget {
  const _CastTile({required this.member});
  final CastMember member;

  @override
  Widget build(BuildContext context) {
    final c = member;
    final title = Text(
      c.name,
      style: const TextStyle(
        fontFamily: AppText.serifFamily,
        fontFamilyFallback: AppText.serifFallback,
        fontSize: 16,
        fontWeight: FontWeight.w600,
        color: AppColors.textDark,
      ),
    );
    final subtitle = c.role.isEmpty
        ? null
        : Text(
            c.role,
            style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
          );
    final hasDetails =
        c.facts.isNotEmpty ||
        c.aliases.isNotEmpty ||
        c.firstChapterLabel != null;
    if (!hasDetails) {
      return ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: AppSpace.xl),
        title: title,
        subtitle: subtitle,
      );
    }
    return ExpansionTile(
      tilePadding: const EdgeInsets.symmetric(horizontal: AppSpace.xl),
      childrenPadding: const EdgeInsets.fromLTRB(
        AppSpace.xl,
        0,
        AppSpace.xl,
        AppSpace.md,
      ),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      shape: const Border(),
      collapsedShape: const Border(),
      title: title,
      subtitle: subtitle,
      children: [
        if (c.aliases.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpace.sm),
            child: Text(
              'Also called ${c.aliases.join(', ')}',
              style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
            ),
          ),
        for (final f in c.facts)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpace.xs),
            child: Text(
              f,
              style: TextStyle(
                fontFamily: AppText.serifFamily,
                fontFamilyFallback: AppText.serifFallback,
                fontSize: 14,
                height: 1.45,
                color: AppColors.textDark.withValues(alpha: 0.88),
              ),
            ),
          ),
        if (c.firstChapterLabel != null)
          Padding(
            padding: const EdgeInsets.only(top: AppSpace.xs),
            child: Text(
              'First met in ${c.firstChapterLabel}',
              style: TextStyle(
                fontSize: 11,
                color: Theme.of(context).colorScheme.primary,
              ),
            ),
          ),
      ],
    );
  }
}
