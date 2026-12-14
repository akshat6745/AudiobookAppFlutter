import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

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
    backgroundColor: AppColors.surfaceDark,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(AppRadius.sheet),
      ),
    ),
    builder: (_) => FractionallySizedBox(
      heightFactor: 0.85,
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
  const StoryButton({super.key, required this.novel, this.chip = false});

  final Novel novel;
  final bool chip;

  static const label = 'Ask & characters';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!storyAvailable(ref, novel.slug)) return const SizedBox.shrink();
    void open() => showStorySheet(context, novel);
    if (chip) {
      return ActionChip(
        avatar: const Icon(Icons.forum_outlined, size: 18),
        label: const Text(label),
        onPressed: open,
      );
    }
    return IconButton(
      tooltip: label,
      icon: const Icon(Icons.forum_outlined),
      onPressed: open,
    );
  }
}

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

    final header = Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpace.xl,
        AppSpace.md,
        AppSpace.sm,
        AppSpace.sm,
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('THE STORY SO FAR', style: AppText.overline),
                const SizedBox(height: AppSpace.xs),
                Text(
                  novel.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontFamily: AppText.serifFamily,
                    fontFamilyFallback: AppText.serifFallback,
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                    color: AppColors.primary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  askOn && ref.watch(askSpoilersProvider(novel.slug))
                      ? 'Spoilers on: answers can reveal what happens later.'
                      : 'Knows only what you\'ve heard. No spoilers.',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textMuted,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Close',
            icon: const Icon(Icons.close_rounded),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      ),
    );

    if (tabs.isEmpty) {
      return Column(
        children: [
          header,
          const Expanded(
            child: Center(
              child: Text(
                'Nothing here yet.',
                style: TextStyle(color: AppColors.textMuted),
              ),
            ),
          ),
        ],
      );
    }
    if (tabs.length == 1) {
      return Column(
        children: [
          header,
          const Divider(height: 1),
          Expanded(child: tabs.single.$2),
        ],
      );
    }
    return DefaultTabController(
      length: tabs.length,
      child: Column(
        children: [
          header,
          TabBar(tabs: [for (final t in tabs) Tab(text: t.$1)]),
          Expanded(child: TabBarView(children: [for (final t in tabs) t.$2])),
        ],
      ),
    );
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
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final turns = ref.watch(askProvider(widget.slug));
    final busy = turns.isNotEmpty && turns.last.pending;
    final spoilers = ref.watch(askSpoilersProvider(widget.slug));
    ref.listen(askProvider(widget.slug), (_, _) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) {
          _scroll.animateTo(
            _scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOut,
          );
        }
      });
    });

    return Column(
      children: [
        SwitchListTile(
          dense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: AppSpace.xl),
          title: const Text('Allow spoilers'),
          subtitle: const Text(
            'Answer from the whole book, including what happens later',
            style: TextStyle(fontSize: 11, color: AppColors.textMuted),
          ),
          activeThumbColor: AppColors.error,
          value: spoilers,
          onChanged: (v) =>
              ref.read(askSpoilersProvider(widget.slug).notifier).state = v,
        ),
        const Divider(height: 1),
        Expanded(
          child: ListView(
            controller: _scroll,
            padding: const EdgeInsets.fromLTRB(
              AppSpace.xl,
              AppSpace.lg,
              AppSpace.xl,
              AppSpace.lg,
            ),
            children: [
              if (turns.isEmpty)
                Wrap(
                  spacing: AppSpace.sm,
                  runSpacing: AppSpace.sm,
                  children: [
                    for (final s in _suggestions)
                      ActionChip(label: Text(s), onPressed: () => _send(s)),
                  ],
                ),
              for (final t in turns) _TurnView(turn: t),
            ],
          ),
        ),
        const Divider(height: 1),
        SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              AppSpace.lg,
              AppSpace.sm,
              AppSpace.sm,
              AppSpace.sm + MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _draft,
                    maxLength: 300,
                    textInputAction: TextInputAction.send,
                    onSubmitted: busy ? null : _send,
                    decoration: const InputDecoration(
                      hintText:
                          'Ask about a character, a place, what happened…',
                      counterText: '',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.all(
                          Radius.circular(AppRadius.sheet),
                        ),
                      ),
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: AppSpace.lg,
                        vertical: AppSpace.md,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: AppSpace.sm),
                FilledButton(
                  onPressed: busy ? null : () => _send(_draft.text),
                  child: const Text('Ask'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _TurnView extends StatelessWidget {
  const _TurnView({required this.turn});
  final AskTurn turn;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpace.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: Container(
              margin: const EdgeInsets.only(left: AppSpace.xxl),
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpace.md,
                vertical: AppSpace.sm,
              ),
              decoration: const BoxDecoration(
                color: AppColors.cardDark,
                borderRadius: BorderRadius.only(
                  topLeft: Radius.circular(AppRadius.card),
                  topRight: Radius.circular(AppRadius.card),
                  bottomLeft: Radius.circular(AppRadius.card),
                  bottomRight: Radius.circular(4),
                ),
              ),
              child: Text(
                turn.question,
                style: const TextStyle(color: AppColors.textDark),
              ),
            ),
          ),
          const SizedBox(height: AppSpace.sm),
          if (turn.pending)
            const Text(
              'Thinking…',
              style: TextStyle(color: AppColors.textMuted),
            ),
          if (turn.error != null)
            Text(turn.error!, style: const TextStyle(color: AppColors.error)),
          if (turn.answer != null) ...[
            Text(
              turn.answer!,
              style: TextStyle(
                fontFamily: AppText.serifFamily,
                fontFamilyFallback: AppText.serifFallback,
                fontSize: 16,
                height: 1.5,
                color: AppColors.textDark.withValues(alpha: 0.92),
              ),
            ),
            const SizedBox(height: AppSpace.xs),
            Text(
              turn.spoilers ? 'Spoilers · ${turn.sourceNote}' : turn.sourceNote,
              style: TextStyle(
                fontSize: 11,
                color: turn.spoilers ? AppColors.error : AppColors.textMuted,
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
                color: AppColors.primary.withValues(alpha: 0.85),
              ),
            ),
          ),
      ],
    );
  }
}
