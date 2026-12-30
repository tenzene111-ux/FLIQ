import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/data/fliq_api.dart';
import '../../core/data/opportunity_api.dart';
import '../../core/models/opportunity.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import '../feed/format.dart';
import 'applications_screen.dart';
import 'listing_editor_screen.dart';
import 'matches_screen.dart';
import 'opportunity_widgets.dart';
import '../../core/ui/coin.dart';

class ListingScreen extends StatefulWidget {
  const ListingScreen({super.key, required this.code});
  final String code;

  @override
  State<ListingScreen> createState() => _ListingScreenState();
}

class _ListingScreenState extends State<ListingScreen> {
  late final FliqApi _api = context.read<FliqApi>();
  Listing? _l;
  int _commission = 0;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await _api.listing(widget.code);
      if (mounted) {
        setState(() {
          _l = r.listing;
          _commission = r.commissionPct;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted)
        setState(() => _error = errorText(e, "Couldn't load this listing."));
    }
  }

  Future<void> _run(Future<void> Function() f, [String? done]) async {
    setState(() => _busy = true);
    try {
      await f();
      if (done != null && mounted) say(context, done);
      await _load();
    } catch (e) {
      if (mounted) say(context, errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _apply(Listing l) async {
    final result = await showModalBottomSheet<({String message, int coins})>(
      context: context,
      isScrollControlled: true,
      backgroundColor: FliqColors.surface,
      builder: (_) => _ApplySheet(listing: l),
    );
    if (result == null) return;
    await _run(
      () => _api.applyTo(
        l.code,
        message: result.message,
        proposedCoins: result.coins,
      ),
      l.isService ? 'Request sent.' : 'Application sent.',
    );
  }

  Future<void> _report(Listing l) async {
    final r = await askText(
      context,
      title: 'Report this listing',
      label: "What's wrong? (scam, fake, asks to pay outside FLIQ...)",
      action: 'Report',
      minLength: 3,
    );
    if (r == null) return;
    await _run(
      () => _api.reportOpportunity(
        targetType: 'opportunity',
        target: l.code,
        reason:
            RegExp('pay|paypal|outside', caseSensitive: false).hasMatch(r.text)
            ? 'off_platform_payment'
            : RegExp('scam', caseSensitive: false).hasMatch(r.text)
            ? 'scam'
            : 'other',
        details: r.text,
      ),
      'Thanks. The FLIQ team will look at it.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = _l;
    return Scaffold(
      backgroundColor: FliqColors.background,
      appBar: AppBar(
        backgroundColor: FliqColors.background,
        title: Text(l?.kindLabel ?? 'Listing'),
        actions: [
          if (l != null)
            IconButton(
              key: const Key('opp_share'),
              tooltip: 'Copy link',
              icon: const Icon(Icons.link),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: l.link));
                say(context, 'Link copied.');
              },
            ),
          if (l != null && !l.mine)
            IconButton(
              key: const Key('opp_report'),
              tooltip: 'Report',
              icon: const Icon(Icons.flag_outlined),
              onPressed: () => _report(l),
            ),
        ],
      ),
      body: l == null
          ? Center(
              child: _error == null
                  ? const CircularProgressIndicator()
                  : Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(_error!, textAlign: TextAlign.center),
                    ),
            )
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Row(
                    children: [
                      Pill(l.category, color: FliqColors.cyan),
                      const SizedBox(width: 6),
                      Pill(l.status, color: statusColor(l.status)),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    l.title,
                    key: const Key('opp_title'),
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (l.owner != null)
                    Row(
                      children: [
                        Avatar(
                          url: l.owner!.avatarUrl,
                          name: l.owner!.displayName,
                          size: 32,
                        ),
                        const SizedBox(width: 8),
                        Text('${l.owner!.displayName} · @${l.owner!.username}'),
                      ],
                    ),
                  const SizedBox(height: 12),
                  _Fact(
                    coin: true,
                    text: l.isService
                        ? 'Price: from ${coins(l.budgetCoins)}'
                        : 'Budget: ${coins(l.budgetCoins)}',
                  ),
                  _Fact(
                    icon: Icons.place_outlined,
                    text: l.remote ? 'Remote' : (l.location ?? 'In person'),
                  ),
                  if (l.deadline != null)
                    _Fact(
                      icon: Icons.event_outlined,
                      text:
                          'Deadline: ${MaterialLocalizations.of(context).formatMediumDate(l.deadline!)}',
                    ),
                  _Fact(
                    icon: Icons.shield_outlined,
                    text:
                        'Paid through FLIQ: coins are held until each part is approved. FLIQ keeps $_commission%.',
                  ),
                  const SizedBox(height: 12),
                  Text(l.description, style: const TextStyle(height: 1.4)),
                  if (l.skills.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    SkillChips(l.skills),
                  ],
                  const SizedBox(height: 20),
                  ..._actions(l),
                ],
              ),
            ),
    );
  }

  List<Widget> _actions(Listing l) {
    if (l.mine) {
      return [
        if (l.status == 'held')
          Card(
            color: FliqColors.warning.withValues(alpha: 0.12),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                l.holdReason ?? 'Waiting for the FLIQ team.',
                key: const Key('opp_hold_reason'),
              ),
            ),
          ),
        Text(
          '${l.applications ?? 0} ${l.isService ? 'bookings' : 'applications'} · ${formatCount(l.views ?? 0)} views',
          style: const TextStyle(color: FliqColors.muted),
        ),
        const SizedBox(height: 10),
        GradientButton(
          key: const Key('opp_applications'),
          label: l.isService ? 'See bookings' : 'See applications',
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => ApplicationsScreen(listing: l),
            ),
          ),
        ),
        const SizedBox(height: 8),
        if (!l.isService)
          OutlinedButton.icon(
            key: const Key('opp_matches'),
            icon: const Icon(Icons.auto_awesome),
            label: const Text('Find creators who fit'),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => MatchesScreen(listing: l),
              ),
            ),
          ),
        Row(
          children: [
            TextButton.icon(
              key: const Key('opp_edit'),
              icon: const Icon(Icons.edit_outlined),
              label: const Text('Edit'),
              onPressed: () async {
                await Navigator.of(context).push(
                  MaterialPageRoute<String>(
                    builder: (_) => ListingEditorScreen(existing: l),
                  ),
                );
                _load();
              },
            ),
            if (l.status == 'open')
              TextButton(
                key: const Key('opp_pause'),
                onPressed: _busy
                    ? null
                    : () => _run(
                        () => _api.updateListing(l.code, {'status': 'paused'}),
                        'Paused.',
                      ),
                child: const Text('Pause'),
              ),
            if (l.status == 'paused')
              TextButton(
                key: const Key('opp_resume'),
                onPressed: _busy
                    ? null
                    : () => _run(
                        () => _api.updateListing(l.code, {'status': 'open'}),
                        'Open again.',
                      ),
                child: const Text('Open again'),
              ),
            if (l.status == 'open' || l.status == 'paused')
              TextButton(
                key: const Key('opp_close'),
                onPressed: _busy
                    ? null
                    : () => _run(
                        () => _api.updateListing(l.code, {'status': 'closed'}),
                        'Closed.',
                      ),
                child: const Text('Close'),
              ),
          ],
        ),
      ];
    }
    final status = l.myApplicationStatus;
    if (status != null && status != 'withdrawn') {
      return [
        Card(
          color: FliqColors.surface2,
          child: ListTile(
            key: const Key('opp_my_application'),
            leading: Icon(Icons.send_outlined, color: statusColor(status)),
            title: Text(switch (status) {
              'shortlisted' => "You're shortlisted",
              'declined' => 'They went with someone else',
              'hired' => "You're hired. See My deals.",
              _ => l.isService ? 'Request sent' : 'Application sent',
            }),
            subtitle: const Text(
              "You'll get a notification and a chat when they answer.",
            ),
          ),
        ),
        if (status == 'pending' || status == 'shortlisted')
          TextButton(
            key: const Key('opp_withdraw'),
            onPressed: _busy
                ? null
                : () => _run(
                    () => _api.withdrawApplication(l.code),
                    'Withdrawn.',
                  ),
            child: const Text('Withdraw'),
          ),
      ];
    }
    if (l.status != 'open') {
      return [const Text("This listing isn't taking applications right now.")];
    }
    return [
      GradientButton(
        key: const Key('opp_apply'),
        loading: _busy,
        label: l.isService ? 'Book this service' : 'Apply',
        onPressed: () => _apply(l),
      ),
      const SizedBox(height: 8),
      const Text(
        'Never pay or get paid outside FLIQ. Deals made in chats elsewhere are not protected.',
        style: TextStyle(fontSize: 12, color: FliqColors.muted),
      ),
    ];
  }
}

class _Fact extends StatelessWidget {
  const _Fact({this.icon, this.coin = false, required this.text});
  final IconData? icon;
  final bool coin;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        coin
            ? const CoinIcon(size: 18)
            : Icon(icon, size: 18, color: FliqColors.muted),
        const SizedBox(width: 8),
        Expanded(child: Text(text)),
      ],
    ),
  );
}

class _ApplySheet extends StatefulWidget {
  const _ApplySheet({required this.listing});
  final Listing listing;

  @override
  State<_ApplySheet> createState() => _ApplySheetState();
}

class _ApplySheetState extends State<_ApplySheet> {
  final _message = TextEditingController();
  late final _coins = TextEditingController(
    text: widget.listing.budgetCoins > 0 ? '${widget.listing.budgetCoins}' : '',
  );

  @override
  void dispose() {
    _message.dispose();
    _coins.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final service = widget.listing.isService;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        16,
        16,
        MediaQuery.of(context).viewInsets.bottom + 16,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            service ? 'Book this service' : 'Apply',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('opp_apply_message'),
            controller: _message,
            minLines: 3,
            maxLines: 6,
            maxLength: 2000,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: service
                  ? 'What do you need?'
                  : 'Why you? Share your plan and past work',
            ),
          ),
          TextField(
            key: const Key('opp_apply_coins'),
            controller: _coins,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: InputDecoration(
              labelText: service ? 'Your budget (coins)' : 'Your price (coins)',
            ),
          ),
          const SizedBox(height: 12),
          FilledButton(
            key: const Key('opp_apply_send'),
            onPressed: _message.text.trim().length < 10
                ? null
                : () => Navigator.pop(context, (
                    message: _message.text.trim(),
                    coins: int.tryParse(_coins.text) ?? 0,
                  )),
            child: const Text('Send'),
          ),
        ],
      ),
    );
  }
}
