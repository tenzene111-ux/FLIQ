import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/fliq_api.dart';

/// Reasons people can pick when reporting, in the order they are shown.
const reportReasons = <(String, String)>[
  ('spam', 'Spam or fake account'),
  ('harassment', 'Bullying or harassment'),
  ('hate', 'Hate speech'),
  ('violence', 'Violence'),
  ('sexual', 'Nudity or sexual content'),
  ('dangerous', 'Dangerous acts or self-harm'),
  ('scam', 'Scam or fraud'),
  ('copyright', 'Copyright'),
  ('other', 'Something else'),
];

/// Asks why, then sends a report about a video, user, comment, message or
/// LIVE. Shows a thank-you note when it went through.
Future<void> showReportSheet(
  BuildContext context, {
  required String targetType,
  required String targetId,
  String title = 'Report',
}) async {
  final reason = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    builder: (sheet) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 4),
              child: Text(
                title,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                "Why are you reporting this? The person won't know it was you.",
                style: TextStyle(color: Colors.white60),
              ),
            ),
            for (final (id, label) in reportReasons)
              ListTile(
                key: Key('report_reason_$id'),
                title: Text(label),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(sheet).pop(id),
              ),
          ],
        ),
      ),
    ),
  );
  if (reason == null || !context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);
  try {
    await context.read<FliqApi>().report(
      targetType: targetType,
      targetId: targetId,
      reason: reason,
    );
    messenger.showSnackBar(
      const SnackBar(
        key: Key('report_sent'),
        content: Text('Thanks. Our team will review it.'),
      ),
    );
  } catch (_) {
    messenger.showSnackBar(
      const SnackBar(content: Text("Couldn't send the report. Try again.")),
    );
  }
}

/// Asks to confirm, then blocks [username]. Returns true when blocked.
Future<bool> confirmBlock(BuildContext context, String username) async {
  final yes = await showDialog<bool>(
    context: context,
    builder: (d) => AlertDialog(
      title: Text('Block @$username?'),
      content: const Text(
        "They won't be able to find your profile, see your posts or message "
        "you. They won't be told. You can unblock them in Settings.",
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(d).pop(false),
          child: const Text('Cancel'),
        ),
        TextButton(
          key: const Key('block_confirm'),
          onPressed: () => Navigator.of(d).pop(true),
          child: const Text('Block', style: TextStyle(color: Colors.redAccent)),
        ),
      ],
    ),
  );
  if (yes != true || !context.mounted) return false;
  final messenger = ScaffoldMessenger.of(context);
  try {
    await context.read<FliqApi>().block(username);
    messenger.showSnackBar(
      SnackBar(key: const Key('blocked'), content: Text('@$username blocked')),
    );
    return true;
  } catch (_) {
    messenger.showSnackBar(
      const SnackBar(content: Text("Couldn't block. Try again.")),
    );
    return false;
  }
}

/// A sheet with "Report" and "Block" for a person.
Future<void> showUserSafetySheet(
  BuildContext context, {
  required String userId,
  required String username,
  VoidCallback? onBlocked,
}) async {
  final pick = await showModalBottomSheet<String>(
    context: context,
    builder: (sheet) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            key: const Key('user_report'),
            leading: const Icon(Icons.flag_outlined),
            title: Text('Report @$username'),
            onTap: () => Navigator.of(sheet).pop('report'),
          ),
          ListTile(
            key: const Key('user_block'),
            leading: const Icon(Icons.block, color: Colors.redAccent),
            title: Text(
              'Block @$username',
              style: const TextStyle(color: Colors.redAccent),
            ),
            onTap: () => Navigator.of(sheet).pop('block'),
          ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
  if (!context.mounted) return;
  if (pick == 'report') {
    await showReportSheet(
      context,
      targetType: 'user',
      targetId: userId,
      title: 'Report @$username',
    );
  } else if (pick == 'block') {
    if (await confirmBlock(context, username)) onBlocked?.call();
  }
}
