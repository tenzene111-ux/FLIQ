import 'package:flutter/material.dart';

import '../../core/models/opportunity.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';

/// Money is shown exactly (1,250 coins), never rounded like view counts.
String exact(int n) =>
    n.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');

String coins(int n) => n == 0 ? 'To agree' : '${exact(n)} coins';

String errorText(Object e, [String fallback = 'Something went wrong.']) =>
    e is ApiException ? e.message : fallback;

void say(BuildContext context, String text) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

class Pill extends StatelessWidget {
  const Pill(this.text, {super.key, this.color = FliqColors.purple});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.18),
      borderRadius: BorderRadius.circular(FliqSizes.pill),
    ),
    child: Text(
      text,
      style: TextStyle(fontSize: 11, color: color, fontWeight: FontWeight.w600),
    ),
  );
}

Color statusColor(String s) => switch (s) {
  'open' ||
  'active' ||
  'released' ||
  'completed' ||
  'hired' => FliqColors.success,
  'held' ||
  'disputed' ||
  'submitted' ||
  'shortlisted' ||
  'offered' => FliqColors.warning,
  'removed' || 'declined' || 'cancelled' || 'refunded' => FliqColors.danger,
  _ => FliqColors.muted,
};

/// A listing in a list.
class ListingTile extends StatelessWidget {
  const ListingTile({super.key, required this.listing, required this.onTap});
  final Listing listing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l = listing;
    return Card(
      key: Key('listing_${l.code}'),
      color: FliqColors.surface2,
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(FliqSizes.radiusLg),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(FliqSizes.radiusLg),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Pill(l.kindLabel),
                  const SizedBox(width: 6),
                  Pill(l.category, color: FliqColors.cyan),
                  const Spacer(),
                  if (l.status != 'open')
                    Pill(l.status, color: statusColor(l.status)),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                l.title,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                [
                  if (l.owner != null) '@${l.owner!.username}',
                  l.isService
                      ? 'From ${coins(l.budgetCoins)}'
                      : coins(l.budgetCoins),
                  l.remote ? 'Remote' : (l.location ?? 'In person'),
                ].join(' · '),
                style: const TextStyle(fontSize: 12, color: FliqColors.muted),
              ),
              if (l.why.isNotEmpty) ...[
                const SizedBox(height: 6),
                Row(
                  children: [
                    const Icon(
                      Icons.auto_awesome,
                      size: 14,
                      color: FliqColors.magenta,
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        l.why.first,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          color: FliqColors.magenta,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              if (l.mine && l.applications != null) ...[
                const SizedBox(height: 6),
                Text(
                  '${l.applications} ${l.isService ? 'bookings' : 'applications'} · ${l.views ?? 0} views',
                  style: const TextStyle(fontSize: 12, color: FliqColors.muted),
                ),
              ],
              if (l.myApplicationStatus != null) ...[
                const SizedBox(height: 6),
                Pill(
                  'You applied · ${l.myApplicationStatus}',
                  color: statusColor(l.myApplicationStatus!),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class SkillChips extends StatelessWidget {
  const SkillChips(this.skills, {super.key, this.verified = const []});
  final List<String> skills;
  final List<String> verified;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 6,
    runSpacing: 6,
    children: [
      for (final s in verified)
        Chip(
          avatar: const Icon(
            Icons.verified,
            size: 16,
            color: FliqColors.success,
          ),
          label: Text(s),
          visualDensity: VisualDensity.compact,
        ),
      for (final s in skills.where(
        (s) => !verified.any((v) => v.toLowerCase() == s.toLowerCase()),
      ))
        Chip(label: Text(s), visualDensity: VisualDensity.compact),
    ],
  );
}

/// Asks for a line of text (and maybe a link); null when cancelled.
Future<({String text, String? link})?> askText(
  BuildContext context, {
  required String title,
  required String label,
  String action = 'Send',
  bool withLink = false,
  int minLength = 1,
  String? hint,
}) {
  final text = TextEditingController();
  final link = TextEditingController();
  return showDialog<({String text, String? link})>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (hint != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  hint,
                  style: const TextStyle(color: FliqColors.muted),
                ),
              ),
            TextField(
              key: const Key('opp_dialog_text'),
              controller: text,
              maxLines: 4,
              minLines: 2,
              maxLength: 2000,
              decoration: InputDecoration(labelText: label),
              onChanged: (_) => setState(() {}),
            ),
            if (withLink)
              TextField(
                key: const Key('opp_dialog_link'),
                controller: link,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(labelText: 'Link (optional)'),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('opp_dialog_ok'),
            onPressed: text.text.trim().length < minLength
                ? null
                : () => Navigator.pop(ctx, (
                    text: text.text.trim(),
                    link: link.text.trim().isEmpty ? null : link.text.trim(),
                  )),
            child: Text(action),
          ),
        ],
      ),
    ),
  );
}

Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String text,
  required String action,
  bool danger = false,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(text),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('opp_confirm_yes'),
          style: danger
              ? FilledButton.styleFrom(backgroundColor: FliqColors.danger)
              : null,
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(action),
        ),
      ],
    ),
  );
  return ok == true;
}
