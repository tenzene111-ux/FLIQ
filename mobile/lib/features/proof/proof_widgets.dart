import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/data/proof_api.dart';
import '../../core/models/proof.dart';
import '../../core/ui/fliq_theme.dart';
import '../feed/format.dart';

// Pieces shared by the FLIQ PROOF screens.

IconData proofKindIcon(String kind) => switch (kind) {
  'skill' => Icons.workspace_premium_outlined,
  'project' => Icons.movie_filter_outlined,
  _ => Icons.emoji_events_outlined,
};

Color proofStatusColor(String status) => switch (status) {
  'active' => FliqColors.success,
  'pending' => FliqColors.warning,
  _ => FliqColors.danger,
};

String proofDay(DateTime d) {
  const m = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  final l = d.toLocal();
  return '${l.day} ${m[l.month - 1]} ${l.year}';
}

class ProofStatusChip extends StatelessWidget {
  const ProofStatusChip({super.key, required this.credential});
  final Credential credential;

  @override
  Widget build(BuildContext context) {
    final c = proofStatusColor(credential.status);
    final text = credential.status == 'pending' && credential.isSkill
        ? '${credential.vouchedBy.length}/${credential.vouchesNeeded} vouches'
        : credential.statusText;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        credential.isActive ? '✓ $text' : text,
        style: TextStyle(color: c, fontSize: 11, fontWeight: FontWeight.w700),
      ),
    );
  }
}

/// One credential as a card. [onTap] opens its details.
class CredentialCard extends StatelessWidget {
  const CredentialCard({
    super.key,
    required this.credential,
    this.onTap,
    this.showVisibility = false,
  });

  final Credential credential;
  final VoidCallback? onTap;
  final bool showVisibility;

  @override
  Widget build(BuildContext context) {
    final c = credential;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: FliqColors.surface2,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: FliqColors.border),
        ),
        child: InkWell(
          key: Key('credential_${c.id}'),
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    gradient: FliqColors.brandSoft,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    proofKindIcon(c.kind),
                    color: FliqColors.cyan,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        c.title,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 15,
                        ),
                      ),
                      if (c.detail != null && c.detail!.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            c.detail!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: FliqColors.muted,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          ProofStatusChip(credential: c),
                          Text(
                            proofKindLabel[c.kind] ?? c.kind,
                            style: const TextStyle(
                              color: FliqColors.muted2,
                              fontSize: 11,
                            ),
                          ),
                          if (showVisibility && c.visibility != null)
                            Text(
                              '· ${proofVisibilityLabel[c.visibility] ?? c.visibility}',
                              style: const TextStyle(
                                color: FliqColors.muted2,
                                fontSize: 11,
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class CollaboratorTile extends StatelessWidget {
  const CollaboratorTile({super.key, required this.person, this.trailing});
  final Collaborator person;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: Avatar(
      url: person.user.avatarUrl,
      name: person.user.displayName,
      size: 40,
    ),
    title: Text(person.user.displayName),
    subtitle: Text(
      '@${person.user.username} · ${person.summary}',
      style: const TextStyle(color: FliqColors.muted2, fontSize: 12),
    ),
    trailing: trailing,
  );
}

/// Copy or send the public check link for a credential.
Future<void> shareCredential(BuildContext context, Credential c) async {
  final link = proofCheckUrl(c.code);
  await SharePlus.instance.share(
    ShareParams(text: '${c.title}: check it on FLIQ PROOF $link'),
  );
}

Future<void> copyText(BuildContext context, String text, String done) async {
  await Clipboard.setData(ClipboardData(text: text));
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(done)));
  }
}
