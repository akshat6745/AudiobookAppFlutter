import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import '../services/load_error.dart';
import '../services/user_api.dart';
import '../theme/app_theme.dart';
import 'form_error.dart';

typedef SendFeedback = Future<void> Function(String kind, String message);

/// A short message to the owner, stored on the server with the username.
Future<void> showFeedbackSheet(BuildContext context) => showModalBottomSheet(
  context: context,
  // Above the tabs and the mini player.
  useRootNavigator: true,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => FeedbackSheet(send: userApi.sendFeedback),
);

class FeedbackSheet extends StatefulWidget {
  const FeedbackSheet({super.key, required this.send});
  final SendFeedback send;

  @override
  State<FeedbackSheet> createState() => _FeedbackSheetState();
}

class _FeedbackSheetState extends State<FeedbackSheet> {
  static const _kinds = {
    'bug': "Something's broken",
    'idea': 'Idea',
    'other': 'Other',
  };
  final _message = TextEditingController();
  String _kind = 'bug';
  bool _busy = false;
  bool _sent = false;
  String? _error;

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.send(_kind, _message.text.trim());
      if (!mounted) return;
      FocusManager.instance.primaryFocus?.unfocus();
      setState(() => _sent = true);
    } on DioException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = serverReason(e) ?? loadErrorText(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: EdgeInsets.fromLTRB(
      AppSpace.xl,
      AppSpace.xl,
      AppSpace.xl,
      AppSpace.xl + MediaQuery.viewInsetsOf(context).bottom,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          _sent ? 'Thank you' : 'Send feedback',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: AppSpace.lg),
        if (_sent) ...[
          const Text('Your message was sent.'),
          const SizedBox(height: AppSpace.xl),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ] else ...[
          Wrap(
            spacing: AppSpace.sm,
            children: [
              for (final MapEntry(:key, :value) in _kinds.entries)
                ChoiceChip(
                  label: Text(value),
                  selected: _kind == key,
                  onSelected: (_) => setState(() => _kind = key),
                ),
            ],
          ),
          const SizedBox(height: AppSpace.md),
          TextField(
            controller: _message,
            maxLength: 2000,
            minLines: 4,
            maxLines: 8,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              hintText: 'What happened, or what would you like to see?',
              counterText: '',
              fillColor: Theme.of(context).colorScheme.surfaceContainerHigh,
            ),
          ),
          const SizedBox(height: AppSpace.sm),
          const Text(
            'Sent with your username.',
            style: TextStyle(fontSize: 13, color: AppColors.textMuted),
          ),
          if (_error != null) ...[
            const SizedBox(height: AppSpace.md),
            FormError(_error!),
          ],
          const SizedBox(height: AppSpace.lg),
          ValueListenableBuilder(
            valueListenable: _message,
            builder: (_, text, _) => FilledButton(
              onPressed: _busy || text.text.trim().isEmpty ? null : _send,
              child: Text(_busy ? 'Sending…' : 'Send'),
            ),
          ),
        ],
      ],
    ),
  );
}
