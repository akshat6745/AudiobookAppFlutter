
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'aura_palette.dart';
import 'glass.dart';
import 'lumen_fx.dart';
import 'lumen_settings.dart';
import 'lumen_tokens.dart';
import 'voice_orb.dart';
import 'word_light.dart';

/// Dev "Lumen Lab" (roadmap phase 0): every effect with toggles, plus live
/// frame timings, so each can be checked at 60 fps on a real phone.
class LumenLabScreen extends ConsumerStatefulWidget {
  const LumenLabScreen({super.key});

  @override
  ConsumerState<LumenLabScreen> createState() => _LumenLabScreenState();
}

class _LumenLabScreenState extends ConsumerState<LumenLabScreen> {
  final _orb = ValueNotifier<(bool, double)>((true, 0.5));
  double _wordProgress = 0.4;
  final _frames = <FrameTiming>[];

  @override
  void initState() {
    super.initState();
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
  }

  void _onTimings(List<FrameTiming> t) {
    _frames.addAll(t);
    if (_frames.length > 120) _frames.removeRange(0, _frames.length - 120);
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    SchedulerBinding.instance.removeTimingsCallback(_onTimings);
    _orb.dispose();
    super.dispose();
  }

  String _frameStats() {
    if (_frames.isEmpty) return 'waiting for frames…';
    double ms(Duration d) => d.inMicroseconds / 1000;
    final build = _frames.map((f) => ms(f.buildDuration)).toList()..sort();
    final raster = _frames.map((f) => ms(f.rasterDuration)).toList()..sort();
    final slow = _frames
        .where((f) => f.buildDuration + f.rasterDuration >
            const Duration(milliseconds: 16))
        .length;
    double p90(List<double> v) => v[(v.length * 0.9).floor().clamp(0, v.length - 1)];
    return 'p90 build ${p90(build).toStringAsFixed(1)} ms · '
        'p90 raster ${p90(raster).toStringAsFixed(1)} ms · '
        'over budget $slow/${_frames.length}';
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(lumenSettingsProvider);
    final notifier = ref.read(lumenSettingsProvider.notifier);
    final tier = lumenTierOf(context, ref);
    final slow = ref.watch(slowFramesProvider);
    final aura = ref.watch(currentAuraProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Lumen Lab')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 120),
        children: [
          Text('FRAMES', style: LumenText.label()),
          const SizedBox(height: 6),
          Text(_frameStats(), style: const TextStyle(fontSize: 13)),
          Text(
              'Tier: ${tier.name}${slow ? ' (auto-downgraded: slow frames)' : ''}'
              '${MediaQuery.of(context).disableAnimations ? ' · system reduce motion' : ''}',
              style: TextStyle(fontSize: 13, color: LumenColors.inkMid)),
          const SizedBox(height: 16),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Lumen look'),
            value: st.enabled,
            onChanged: (v) => notifier.update(st.copyWith(enabled: v)),
          ),
          SegmentedButton<LumenTierChoice>(
            segments: const [
              ButtonSegment(value: LumenTierChoice.auto, label: Text('Auto')),
              ButtonSegment(value: LumenTierChoice.full, label: Text('Full')),
              ButtonSegment(value: LumenTierChoice.lite, label: Text('Lite')),
              ButtonSegment(value: LumenTierChoice.still, label: Text('Still')),
            ],
            selected: {st.tier},
            onSelectionChanged: (s) =>
                notifier.update(st.copyWith(tier: s.first)),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Haptics'),
            value: st.haptics,
            onChanged: (v) => notifier.update(st.copyWith(haptics: v)),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Sounds'),
            subtitle: const Text('Glass "tink" on save, swell at chapter end'),
            value: st.sound,
            onChanged: (v) => notifier.update(st.copyWith(sound: v)),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Tilt'),
            value: st.tilt,
            onChanged: (v) => notifier.update(st.copyWith(tilt: v)),
          ),
          const SizedBox(height: 20),
          Text('AURA', style: LumenText.label()),
          const SizedBox(height: 8),
          Row(children: [
            for (final c in [aura.dominant, aura.vibrant, aura.muted])
              Container(
                width: 40,
                height: 40,
                margin: const EdgeInsets.only(right: 8),
                decoration: BoxDecoration(
                  color: c,
                  shape: BoxShape.circle,
                  boxShadow: [BoxShadow(color: c, blurRadius: 14)],
                ),
              ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Shaders: aura ${LumenShaders.aura != null ? '✓' : 'fallback'}, '
                'orb ${LumenShaders.orb != null ? '✓' : 'fallback'} · '
                'text safety ×${aura.safeIntensity.toStringAsFixed(2)}',
                style: TextStyle(fontSize: 12, color: LumenColors.inkMid),
              ),
            ),
          ]),
          const SizedBox(height: 24),
          Text('VOICE ORB (simulated)', style: LumenText.label()),
          Center(child: OrbVisual(size: 200, preview: _orb)),
          ValueListenableBuilder(
            valueListenable: _orb,
            builder: (_, v, _) => Column(children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Speaking'),
                value: v.$1,
                onChanged: (p) => _orb.value = (p, v.$2),
              ),
              Slider(
                value: v.$2,
                onChanged: (l) => _orb.value = (v.$1, l),
              ),
            ]),
          ),
          const SizedBox(height: 16),
          Text('LIQUID GLASS', style: LumenText.label()),
          const SizedBox(height: 8),
          LumenGlass(
            radius: LumenRadius.lg,
            tint: aura.dominant,
            lite: tier != LumenTier.full,
            padding: const EdgeInsets.all(20),
            child: const Text('Glass bends the light behind it. '
                'Lite tier swaps the blur for a frosted fill.'),
          ),
          const SizedBox(height: 24),
          Text('WORD LIGHT', style: LumenText.label()),
          const SizedBox(height: 8),
          _StaticWordLight(progress: _wordProgress),
          Slider(
            value: _wordProgress,
            onChanged: (v) => setState(() => _wordProgress = v),
          ),
          const SizedBox(height: 16),
          Text('HAPTICS & SOUND', style: LumenText.label()),
          Wrap(spacing: 8, children: [
            OutlinedButton(onPressed: LumenHaptics.tick, child: const Text('tick')),
            OutlinedButton(onPressed: LumenHaptics.detent, child: const Text('detent')),
            OutlinedButton(onPressed: LumenHaptics.land, child: const Text('land')),
            OutlinedButton(onPressed: LumenHaptics.bloom, child: const Text('bloom')),
            OutlinedButton(
                onPressed: () => LumenSounds.tink(narrating: false),
                child: const Text('tink')),
            OutlinedButton(
                onPressed: () => LumenSounds.swell(narrating: false),
                child: const Text('swell')),
          ]),
        ],
      ),
    );
  }
}

class _StaticWordLight extends StatelessWidget {
  const _StaticWordLight({required this.progress});
  final double progress;
  static const _text = 'The lamp guttered, and for a moment the whole '
      'library seemed to lean in and listen.';

  @override
  Widget build(BuildContext context) {
    final n = litCharCount(_text, progress);
    return Text.rich(
      TextSpan(children: [
        TextSpan(
            text: _text.substring(0, n),
            style: const TextStyle(
                color: LumenColors.ink,
                shadows: [Shadow(blurRadius: 14, color: LumenColors.auraAmber)])),
        TextSpan(
            text: _text.substring(n),
            style: TextStyle(color: LumenColors.ink.withValues(alpha: 0.72))),
      ]),
      style: const TextStyle(fontSize: 20, height: 1.5),
    );
  }
}
