import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../lumen/constellation.dart';
import '../lumen/lumen_settings.dart';
import '../providers/auth_providers.dart';
import '../services/user_api.dart';
import '../theme/app_theme.dart';
import '../widgets/tts_mode_selector.dart';
import '../widgets/tts_model_download_tile.dart';

class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authProvider).user ?? '—';
    final initial = user.isNotEmpty && user != '—'
        ? user[0].toUpperCase()
        : '?';
    final lumen = ref.watch(lumenEnabledProvider);

    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(
          AppSpace.gutter,
          AppSpace.xl,
          AppSpace.gutter,
          170,
        ),
        children: [
          Row(
            children: [
              if (lumen)
                ConstellationAvatar(initial: initial)
              else
                CircleAvatar(
                  radius: 28,
                  backgroundColor: AppColors.primary.withValues(alpha: 0.16),
                  child: Text(
                    initial,
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w600,
                      color: AppColors.primary,
                    ),
                  ),
                ),
              const SizedBox(width: AppSpace.lg),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('SIGNED IN AS', style: AppText.overline),
                    const SizedBox(height: 2),
                    Text(
                      user,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.xxl),
          const _SectionHeader('Voice'),
          const TtsModeSelector(),
          const SizedBox(height: AppSpace.md),
          const TtsModelDownloadTile(),
          const SizedBox(height: AppSpace.xxl),
          const _SectionHeader('Appearance'),
          const _AppearanceSection(),
          const SizedBox(height: AppSpace.xxl),
          const _SectionHeader('Account'),
          const _LinkGoogleButton(),
          const SizedBox(height: AppSpace.md),
          OutlinedButton(
            onPressed: () async {
              await ref.read(authProvider.notifier).logout();
              if (context.mounted) context.go('/login');
            },
            child: const Text('Log out'),
          ),
          const SizedBox(height: AppSpace.xxl),
          // Destructive action last and visually quiet.
          const _DeleteAccountButton(),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.label);
  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpace.md),
      child: Text(label.toUpperCase(), style: AppText.overline),
    );
  }
}

class _DeleteAccountButton extends ConsumerStatefulWidget {
  const _DeleteAccountButton();

  @override
  ConsumerState<_DeleteAccountButton> createState() =>
      _DeleteAccountButtonState();
}

class _DeleteAccountButtonState extends ConsumerState<_DeleteAccountButton> {
  bool _deleting = false;

  Future<void> _confirmAndDelete() async {
    final user = ref.read(authProvider).user ?? 'your account';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete account?'),
        content: Text(
          'This will permanently delete "$user" and all of your saved reading progress. This action cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.error),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete account'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _deleting = true);
    final error = await ref.read(authProvider.notifier).deleteAccount();
    if (!mounted) return;
    setState(() => _deleting = false);

    if (error == null) {
      context.go('/login');
    } else {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error)));
    }
  }

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      onPressed: _deleting ? null : _confirmAndDelete,
      style: OutlinedButton.styleFrom(
        foregroundColor: AppColors.error,
        side: const BorderSide(color: AppColors.error),
      ),
      icon: _deleting
          ? const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.delete_forever_outlined),
      label: Text(_deleting ? 'Deleting account...' : 'Delete account'),
    );
  }
}

/// Whether the signed-in account already has Google linked (asked of the
/// server, so linking on the website shows here too). Null = unknown.
final googleLinkedProvider = FutureProvider.autoDispose<bool?>((ref) {
  final user = ref.watch(authProvider.select((s) => s.user));
  if (user == null) return Future.value(null);
  return userApi.fetchGoogleLinked();
});

/// Lets a password account add Google as a second way in. Hidden once the
/// account is linked.
class _LinkGoogleButton extends ConsumerStatefulWidget {
  const _LinkGoogleButton();

  @override
  ConsumerState<_LinkGoogleButton> createState() => _LinkGoogleButtonState();
}

class _LinkGoogleButtonState extends ConsumerState<_LinkGoogleButton> {
  bool _linking = false;

  Future<void> _link() async {
    setState(() => _linking = true);
    final result = await ref.read(authProvider.notifier).linkGoogle();
    if (!mounted) return;
    setState(() => _linking = false);
    if (result == null) return; // dismissed the Google sheet
    if (result.linked) ref.invalidate(googleLinkedProvider);
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(result.message)));
  }

  @override
  Widget build(BuildContext context) {
    final linked = ref.watch(googleLinkedProvider);
    if (linked.valueOrNull == true) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: AppSpace.sm),
        child: Row(
          children: [
            Icon(Icons.check_circle, size: 18, color: AppColors.success),
            SizedBox(width: AppSpace.sm),
            Text(
              'Google account linked',
              style: TextStyle(color: AppColors.textMuted),
            ),
          ],
        ),
      );
    }
    // Don't flash a button that may disappear a moment later.
    if (linked.isLoading && !linked.hasValue) return const SizedBox.shrink();
    return OutlinedButton.icon(
      onPressed: _linking ? null : _link,
      icon: _linking
          ? const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.link),
      label: Text(_linking ? 'Linking...' : 'Link Google account'),
    );
  }
}

/// Lumen (beta) switch and quality tier. The Lab is a dev tool, so it only
/// shows in debug builds.
class _AppearanceSection extends ConsumerWidget {
  const _AppearanceSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final st = ref.watch(lumenSettingsProvider);
    final n = ref.read(lumenSettingsProvider.notifier);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Lumen look (beta)'),
          subtitle: const Text(
            'Light from your book, a voice orb and a '
            'floating dock',
          ),
          value: st.enabled,
          onChanged: (v) => n.update(st.copyWith(enabled: v)),
        ),
        if (st.enabled) ...[
          const SizedBox(height: AppSpace.sm),
          SegmentedButton<LumenTierChoice>(
            expandedInsets: EdgeInsets.zero,
            segments: const [
              ButtonSegment(value: LumenTierChoice.auto, label: Text('Auto')),
              ButtonSegment(value: LumenTierChoice.full, label: Text('Full')),
              ButtonSegment(value: LumenTierChoice.lite, label: Text('Lite')),
              ButtonSegment(value: LumenTierChoice.still, label: Text('Still')),
            ],
            selected: {st.tier},
            onSelectionChanged: (s) => n.update(st.copyWith(tier: s.first)),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Haptics'),
            value: st.haptics,
            onChanged: (v) => n.update(st.copyWith(haptics: v)),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Interface sounds'),
            value: st.sound,
            onChanged: (v) => n.update(st.copyWith(sound: v)),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Tilt parallax'),
            value: st.tilt,
            onChanged: (v) => n.update(st.copyWith(tilt: v)),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Particle orb'),
            subtitle: const Text('Off: the glass orb'),
            value: st.particleOrb,
            onChanged: (v) => n.update(st.copyWith(particleOrb: v)),
          ),
        ],
        if (kDebugMode)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.science_outlined),
            title: const Text('Lumen Lab'),
            onTap: () => context.push('/lumen-lab'),
          ),
      ],
    );
  }
}
