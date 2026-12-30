import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/fliq_api.dart';
import '../../core/data/proof_api.dart';
import '../../core/models/proof.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import 'proof_screen.dart';
import 'proof_widgets.dart';

/// On a profile: "3 credentials" when the person shows some. On your own
/// profile it opens your full list.
class ProfileProofChip extends StatefulWidget {
  const ProfileProofChip({
    super.key,
    required this.username,
    this.isMe = false,
  });
  final String username;
  final bool isMe;

  @override
  State<ProfileProofChip> createState() => _ProfileProofChipState();
}

class _ProfileProofChipState extends State<ProfileProofChip> {
  ProfileProof? _proof;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final p = await context.read<FliqApi>().profileProof(widget.username);
      if (mounted) setState(() => _proof = p);
    } on ApiException {
      // Not worth an error on someone's profile: just leave it out.
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = _proof;
    final n = p?.credentials.length ?? 0;
    // Nothing shown, nothing added (your own list is in Settings too).
    if (n == 0) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: ActionChip(
        key: const Key('profile_proof'),
        avatar: const Icon(Icons.workspace_premium_outlined, size: 18),
        label: Text('$n ${n == 1 ? 'credential' : 'credentials'}'),
        backgroundColor: FliqColors.surface2,
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => widget.isMe
                ? const ProofScreen()
                : ProfileProofScreen(username: widget.username, first: p!),
          ),
        ),
      ),
    );
  }
}

/// Someone's credentials, as they chose to show them.
class ProfileProofScreen extends StatelessWidget {
  const ProfileProofScreen({
    super.key,
    required this.username,
    required this.first,
  });
  final String username;
  final ProfileProof first;

  Future<void> _report(BuildContext context, Credential c) async {
    final reason = TextEditingController();
    final go = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Report this credential'),
        content: TextField(
          key: const Key('report_reason'),
          controller: reason,
          maxLines: 3,
          decoration: const InputDecoration(hintText: "What's wrong with it?"),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            key: const Key('report_send'),
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Report'),
          ),
        ],
      ),
    );
    if (go != true || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await context.read<FliqApi>().reportCredential(c.id, reason.text.trim());
      messenger.showSnackBar(
        const SnackBar(content: Text('Thanks. The FLIQ team will look at it.')),
      );
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  void _open(BuildContext context, Credential c) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: FliqColors.surface,
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                c.title,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                ),
              ),
              if (c.detail != null)
                Text(
                  c.detail!,
                  style: const TextStyle(color: FliqColors.muted),
                ),
              const SizedBox(height: 8),
              Text(
                [
                  proofIssuerLabel[c.issuer]
                          ?.replaceAll('you', 'them')
                          .replaceAll('your', 'their') ??
                      c.issuer,
                  if (c.issuedAt != null) 'issued ${proofDay(c.issuedAt!)}',
                  if (c.expiresAt != null) 'expires ${proofDay(c.expiresAt!)}',
                ].join(' · '),
                style: const TextStyle(color: FliqColors.muted2, fontSize: 12),
              ),
              if (c.vouchedBy.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    'Vouched for by ${c.vouchedBy.map((v) => '@${v.user.username}').join(', ')}',
                    style: const TextStyle(
                      color: FliqColors.muted,
                      fontSize: 12,
                    ),
                  ),
                ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => copyText(
                        sheet,
                        proofCheckUrl(c.code),
                        'Check link copied',
                      ),
                      icon: const Icon(Icons.verified_outlined, size: 18),
                      label: const Text('Check link'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  TextButton(
                    key: const Key('credential_report'),
                    onPressed: () {
                      Navigator.pop(sheet);
                      _report(context, c);
                    },
                    child: const Text(
                      'Report',
                      style: TextStyle(color: FliqColors.danger),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final collabs = first.collaborators;
    return Scaffold(
      appBar: AppBar(title: Text("@$username's credentials")),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          for (final c in first.credentials)
            CredentialCard(credential: c, onTap: () => _open(context, c)),
          if (collabs != null && collabs.isNotEmpty) ...[
            const SizedBox(height: 12),
            const Text(
              'Worked with',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            for (final p in collabs) CollaboratorTile(person: p),
          ],
        ],
      ),
    );
  }
}
