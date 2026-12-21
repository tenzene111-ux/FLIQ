import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/fliq_api.dart';
import '../../core/data/opportunity_api.dart';
import '../../core/models/opportunity.dart';
import '../../core/ui/fliq_theme.dart';
import '../feed/format.dart';
import '../inbox/chat_screen.dart';
import 'opportunity_widgets.dart';

String _day(DateTime t) {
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
  final l = t.toLocal();
  return '${l.day} ${m[l.month - 1]}';
}

const _disputeReasons = {
  'not_delivered': 'Not delivered',
  'not_as_agreed': 'Not what was agreed',
  'late': 'Late',
  'unresponsive': 'Stopped replying',
  'other': 'Something else',
};

/// One contract: terms, milestones with their money, disputes and history.
class ContractScreen extends StatefulWidget {
  const ContractScreen({super.key, required this.code});
  final String code;

  @override
  State<ContractScreen> createState() => _ContractScreenState();
}

class _ContractScreenState extends State<ContractScreen> {
  late final FliqApi _api = context.read<FliqApi>();
  Contract? _c;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final c = await _api.contract(widget.code);
      if (mounted) setState(() => _c = c);
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    }
  }

  Future<void> _run(Future<Contract> Function() f, [String? done]) async {
    setState(() => _busy = true);
    try {
      final c = await f();
      if (!mounted) return;
      setState(() => _c = c);
      if (done != null) say(context, done);
    } catch (e) {
      if (mounted) say(context, errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _contractAction(String action) async {
    final c = _c!;
    final texts = {
      'accept': (
        'Accept this contract?',
        'You agree to the terms and milestones.',
        'Accept',
      ),
      'decline': (
        'Decline this contract?',
        'The offer will be closed.',
        'Decline',
      ),
      'cancel': (
        'Cancel this contract?',
        'Nothing more can be funded. Coins already paid out stay paid.',
        'Cancel contract',
      ),
    };
    final t = texts[action]!;
    if (!await confirm(
      context,
      title: t.$1,
      text: t.$2,
      action: t.$3,
      danger: action != 'accept',
    ))
      return;
    await _run(() => _api.contractAction(c.code, action));
  }

  Future<void> _milestone(Milestone m, String action) async {
    final c = _c!;
    switch (action) {
      case 'fund':
        if (!await confirm(
          context,
          title: 'Fund "${m.title}"?',
          text:
              '${coins(m.coins)} leave your wallet now. FLIQ holds them until you approve the work, or they come back if it is refunded.',
          action: 'Fund',
        )) {
          return;
        }
        return _run(
          () => _api.milestoneAction(c.code, m.id, 'fund'),
          'Funded. The creator can start.',
        );
      case 'submit':
        final r = await askText(
          context,
          title: 'Deliver "${m.title}"',
          label: 'What you delivered',
          action: 'Deliver',
          withLink: true,
          hint: 'The client has 7 days to approve or ask for changes. After that it is paid to you automatically.',
        );
        if (r == null) return;
        return _run(
          () => _api.milestoneAction(c.code, m.id, 'submit', {
            'note': r.text,
            'link': ?r.link,
          }),
          'Delivered.',
        );
      case 'approve':
        if (!await confirm(
          context,
          title: 'Approve and pay?',
          text:
              '${exact(m.creatorGets)} diamonds go to the creator (after ${c.commissionPct}% FLIQ commission). This can\'t be undone.',
          action: 'Approve and pay',
        )) {
          return;
        }
        return _run(
          () => _api.milestoneAction(c.code, m.id, 'approve'),
          'Paid. Thank you!',
        );
      case 'changes':
        final r = await askText(
          context,
          title: 'Ask for changes',
          label: 'What needs changing',
          action: 'Send',
        );
        if (r == null) return;
        return _run(
          () => _api.milestoneAction(c.code, m.id, 'changes', {'note': r.text}),
        );
      case 'refund':
        if (!await confirm(
          context,
          title: 'Refund "${m.title}"?',
          text:
              'All ${coins(m.coins)} go back to the client. You won\'t be paid for this part.',
          action: 'Refund',
          danger: true,
        )) {
          return;
        }
        return _run(
          () => _api.milestoneAction(c.code, m.id, 'refund'),
          'Refunded.',
        );
      case 'dispute':
        final reason = await showModalBottomSheet<String>(
          context: context,
          backgroundColor: FliqColors.surface,
          builder: (ctx) => SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const ListTile(
                  title: Text(
                    'What went wrong?',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                for (final e in _disputeReasons.entries)
                  ListTile(
                    key: Key('dispute_reason_${e.key}'),
                    title: Text(e.value),
                    onTap: () => Navigator.pop(ctx, e.key),
                  ),
              ],
            ),
          ),
        );
        if (reason == null || !mounted) return;
        final r = await askText(
          context,
          title: 'Open a dispute',
          label: 'Explain what happened',
          action: 'Open dispute',
          minLength: 10,
          hint: 'The coins stay held while the FLIQ team looks at the chat and the deliveries and decides.',
        );
        if (r == null) return;
        return _run(
          () => _api.milestoneAction(c.code, m.id, 'dispute', {
            'reason': reason,
            'details': r.text,
          }),
          'Dispute opened. The FLIQ team will review it.',
        );
    }
  }

  void _chat() {
    final c = _c!;
    if (c.conversationId == null) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ChatScreen(
          conversationId: c.conversationId!,
          title: c.other?.displayName ?? 'Chat',
          username: c.other?.username,
          avatarUrl: c.other?.avatarUrl,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    return Scaffold(
      backgroundColor: FliqColors.background,
      appBar: AppBar(
        backgroundColor: FliqColors.background,
        title: const Text('Contract'),
        actions: [
          if (c?.conversationId != null)
            IconButton(
              key: const Key('contract_chat'),
              tooltip: 'Message',
              icon: const Icon(Icons.chat_bubble_outline),
              onPressed: _chat,
            ),
        ],
      ),
      body: c == null
          ? Center(
              child: _error == null
                  ? const CircularProgressIndicator()
                  : Text(_error!),
            )
          : RefreshIndicator(
              onRefresh: _load,
              child: AbsorbPointer(
                absorbing: _busy,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
                  children: _body(c),
                ),
              ),
            ),
    );
  }

  List<Widget> _body(Contract c) {
    final other = c.other;
    final live = c.status == 'active' || c.status == 'disputed';
    return [
      Row(
        children: [
          Expanded(
            child: Text(
              c.title,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
            ),
          ),
          Pill(contractStatusLabel(c.status), color: statusColor(c.status)),
        ],
      ),
      const SizedBox(height: 8),
      if (other != null)
        Row(
          children: [
            Avatar(url: other.avatarUrl, name: other.displayName, size: 28),
            const SizedBox(width: 8),
            Text(
              '${c.me == 'client' ? 'Creator' : 'Client'}: @${other.username}',
              style: const TextStyle(color: FliqColors.muted),
            ),
          ],
        ),
      const SizedBox(height: 12),
      Container(
        key: const Key('contract_money'),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: FliqColors.surface2,
          borderRadius: BorderRadius.circular(FliqSizes.radius),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: [
            _stat('Total', coins(c.totalCoins)),
            _stat('Creator gets', '${exact(c.creatorGets)} diamonds'),
            _stat('FLIQ', '${c.commissionPct}%'),
          ],
        ),
      ),
      const SizedBox(height: 12),
      const Text('Terms', style: TextStyle(fontWeight: FontWeight.w700)),
      const SizedBox(height: 4),
      Text(c.terms),
      if (c.canAnswerOffer) ...[
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: FilledButton(
                key: const Key('contract_accept'),
                onPressed: () => _contractAction('accept'),
                child: const Text('Accept'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton(
                key: const Key('contract_decline'),
                onPressed: () => _contractAction('decline'),
                child: const Text('Decline'),
              ),
            ),
          ],
        ),
      ] else if (c.status == 'offered')
        const Padding(
          padding: EdgeInsets.only(top: 12),
          child: Text(
            'Waiting for the other side to accept.',
            style: TextStyle(color: FliqColors.muted),
          ),
        ),
      const SizedBox(height: 20),
      const Text(
        'Milestones',
        style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
      ),
      for (final m in c.milestones) _milestoneCard(c, m),
      if (c.disputes.isNotEmpty) ...[
        const SizedBox(height: 16),
        const Text(
          'Disputes',
          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
        ),
        for (final d in c.disputes)
          ListTile(
            key: Key('contract_dispute_${d.id}'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.gavel, color: FliqColors.warning),
            title: Text(_disputeReasons[d.reason] ?? d.reason),
            subtitle: Text(
              [
                d.details,
                if (d.status == 'open') 'Waiting for the FLIQ team.',
                if (d.resolution != null)
                  'Decision: ${d.resolution}${d.note != null ? ' · ${d.note}' : ''}',
              ].join('\n'),
            ),
          ),
      ],
      const SizedBox(height: 16),
      const Text(
        'History',
        style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
      ),
      for (final h in c.history)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Text(
            '${h.at != null ? '${timeAgo(h.at!)} · ' : ''}${h.by} · ${h.kind.replaceAll('_', ' ')}',
            style: const TextStyle(fontSize: 12, color: FliqColors.muted),
          ),
        ),
      if (live || c.status == 'offered') ...[
        const SizedBox(height: 20),
        TextButton(
          key: const Key('contract_cancel'),
          onPressed: () => _contractAction('cancel'),
          child: const Text(
            'Cancel contract',
            style: TextStyle(color: FliqColors.danger),
          ),
        ),
      ],
      const SizedBox(height: 8),
      const Text(
        'Keep payments on FLIQ. Anyone asking you to pay outside FLIQ (bank transfer, gift cards, crypto) is not protected. Report it with the flag on the listing.',
        style: TextStyle(fontSize: 11, color: FliqColors.muted2),
      ),
    ];
  }

  Widget _stat(String label, String value) => Column(
    children: [
      Text(value, style: const TextStyle(fontWeight: FontWeight.w700)),
      Text(
        label,
        style: const TextStyle(fontSize: 11, color: FliqColors.muted),
      ),
    ],
  );

  static const _actionLabels = {
    'fund': 'Fund',
    'submit': 'Deliver',
    'approve': 'Approve and pay',
    'changes': 'Ask for changes',
    'refund': 'Refund',
    'dispute': 'Dispute',
  };

  Widget _milestoneCard(Contract c, Milestone m) => Card(
    key: Key('milestone_${m.id}'),
    color: FliqColors.surface2,
    margin: const EdgeInsets.only(top: 8),
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  m.title,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              Text(coins(m.coins)),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            milestoneStatusLabel(m.status),
            style: TextStyle(fontSize: 12, color: statusColor(m.status)),
          ),
          if (m.submissionNote != null) ...[
            const SizedBox(height: 6),
            Text(
              'Delivered: ${m.submissionNote}${m.submissionLink != null ? '\n${m.submissionLink}' : ''}',
            ),
          ],
          if (m.changesNote != null) ...[
            const SizedBox(height: 6),
            Text(
              'Changes asked: ${m.changesNote}',
              style: const TextStyle(color: FliqColors.warning),
            ),
          ],
          if (m.autoReleaseAt != null && m.status == 'submitted')
            Text(
              'Paid automatically on ${_day(m.autoReleaseAt!)} if nothing is said.',
              style: const TextStyle(fontSize: 11, color: FliqColors.muted),
            ),
          if (m.paidDiamonds > 0 || m.refundedCoins > 0)
            Text(
              [
                if (m.paidDiamonds > 0)
                  'Paid ${exact(m.paidDiamonds)} diamonds',
                if (m.commissionCoins > 0) 'FLIQ ${exact(m.commissionCoins)}',
                if (m.refundedCoins > 0) 'Refunded ${coins(m.refundedCoins)}',
              ].join(' · '),
              style: const TextStyle(fontSize: 12, color: FliqColors.muted),
            ),
          if (m.actions.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final a in m.actions)
                  (a == 'fund' || a == 'approve' || a == 'submit')
                      ? FilledButton(
                          key: Key('milestone_${a}_${m.id}'),
                          onPressed: () => _milestone(m, a),
                          child: Text(_actionLabels[a] ?? a),
                        )
                      : OutlinedButton(
                          key: Key('milestone_${a}_${m.id}'),
                          onPressed: () => _milestone(m, a),
                          child: Text(_actionLabels[a] ?? a),
                        ),
              ],
            ),
          ],
        ],
      ),
    ),
  );
}
