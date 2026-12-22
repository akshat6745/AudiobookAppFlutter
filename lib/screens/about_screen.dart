import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/api_client.dart';
import '../theme/app_theme.dart';
import '../widgets/bottom_player_height.dart';

/// What is AI-made, how questions are handled, and the credits the voices
/// need. Same facts as the website's About page.
class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  static const _sections = [
    (
      'Voices',
      'All voices are AI-generated. Selected books have full-cast character '
          'voices; every other book plays with standard voices, made as you '
          'listen. With online voices, the text being read is sent to '
          "Microsoft's speech service.",
    ),
    (
      'Recaps, characters and Ask',
      'These are written by AI and can be wrong. So can the small names under '
          'paragraphs in the reader, which show who is speaking: they are '
          'estimates and not part of the book. You can turn them off in the '
          'reading settings. When you ask a question, it is sent with your '
          'recent questions and passages from the book to '
          "Google's Gemini service, without your username. Google may use "
          "that text to improve its products, so please don't include "
          'personal information.',
    ),
    (
      'Your books',
      'Only upload books you have the right to use. Your uploads are private '
          'to your account. The books everyone can see are public-domain '
          'classics.',
    ),
    (
      'Credits',
      'Full-cast voices: Built with Fish Audio. The full-cast narrator is an '
          'AI voice based on speaker 6097 of the Hi-Fi Multi-Speaker English '
          'TTS Dataset (Bakhturina et al.), used under CC BY 4.0. The '
          'recording was changed to make the voice, and its speaker does not '
          'endorse Speaking Books.',
    ),
  ];

  static const _links = [
    ('Privacy policy', '$apiBaseUrl/privacy'),
    ('Fish Audio', 'https://fish.audio'),
    ('Hi-Fi Multi-Speaker English TTS Dataset', 'https://www.openslr.org/109/'),
    ('CC BY 4.0 licence', 'https://creativecommons.org/licenses/by/4.0/'),
  ];

  Future<void> _open(BuildContext context, String url) async {
    final messenger = ScaffoldMessenger.of(context);
    var opened = false;
    try {
      opened = await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {}
    if (!opened) {
      messenger.showSnackBar(SnackBar(content: Text("Couldn't open $url")));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('About')),
    body: ValueListenableBuilder<double>(
      valueListenable: bottomPlayerHeight,
      builder: (_, player, _) => ListView(
        padding: EdgeInsets.fromLTRB(
          AppSpace.gutter,
          AppSpace.sm,
          AppSpace.gutter,
          player + AppSpace.xxl,
        ),
        children: [
          for (final (title, text) in _sections) ...[
            Text(
              title,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: AppSpace.sm),
            Text(text, style: const TextStyle(fontSize: 15, height: 1.5)),
            const SizedBox(height: AppSpace.xl),
          ],
          for (final (label, url) in _links)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(label),
              trailing: const Icon(Icons.open_in_new_rounded, size: 18),
              onTap: () => _open(context, url),
            ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Open-source licences'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => showLicensePage(
              context: context,
              applicationName: 'Speaking Books',
            ),
          ),
        ],
      ),
    ),
  );
}
