import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/config/app_config.dart';
import '../../core/data/fliq_api.dart';
import '../../core/models/creator.dart';
import '../../core/models/live.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/coin.dart';

/// Creator tools: wallet, earnings and analytics, in three tabs.
class CreatorScreen extends StatelessWidget {
  const CreatorScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Creator tools'),
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Wallet'),
              Tab(text: 'Earnings'),
              Tab(text: 'Analytics'),
            ],
          ),
        ),
        body: const TabBarView(
          children: [_WalletTab(), _EarningsTab(), _AnalyticsTab()],
        ),
      ),
    );
  }
}

/// Opens a page of the website (cash out and promote use Stripe there).
Future<void> openOnWebsite(BuildContext context, String path) async {
  final base = AppConfig.siteUrl.replaceAll(RegExp(r'/$'), '');
  final ok = await launchUrl(
    Uri.parse('$base$path'),
    mode: LaunchMode.externalApplication,
  );
  if (!ok && context.mounted) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('Open $base$path in your browser')));
  }
}

String shortDate(DateTime d) {
  const months = [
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
  return '${months[l.month - 1]} ${l.day}';
}

class _Message extends StatelessWidget {
  const _Message(this.text, {this.onRetry});
  final String text;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(text, textAlign: TextAlign.center),
          if (onRetry != null)
            TextButton(onPressed: onRetry, child: const Text('Try again')),
        ],
      ),
    ),
  );
}

class _WalletTab extends StatefulWidget {
  const _WalletTab();
  @override
  State<_WalletTab> createState() => _WalletTabState();
}

class _WalletTabState extends State<_WalletTab> {
  WalletBalance? _balance;
  final _rows = <WalletEntry>[];
  int? _next;
  String? _error;
  bool _loadingMore = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final api = context.read<FliqApi>();
    try {
      final results = await Future.wait([api.wallet(), api.walletHistory()]);
      final (rows, next) = results[1] as (List<WalletEntry>, int?);
      if (!mounted) return;
      setState(() {
        _error = null;
        _balance = results[0] as WalletBalance;
        _rows
          ..clear()
          ..addAll(rows);
        _next = next;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _more() async {
    if (_next == null || _loadingMore) return;
    setState(() => _loadingMore = true);
    try {
      final (rows, next) = await context.read<FliqApi>().walletHistory(
        offset: _next!,
      );
      if (!mounted) return;
      setState(() {
        _rows.addAll(rows);
        _next = next;
      });
    } on ApiException {
      // Leave the button so they can try again.
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) return _Message(_error!, onRetry: _load);
    final b = _balance;
    if (b == null) return const Center(child: CircularProgressIndicator());
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Expanded(
                  child: _Tile(label: 'Coins', value: '${b.coins}', coin: true),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _Tile(label: 'Diamonds', value: '💎 ${b.diamonds}'),
                ),
              ],
            ),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Text(
              'History',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          if (_rows.isEmpty)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'No gifts or purchases yet.',
                textAlign: TextAlign.center,
              ),
            ),
          for (final r in _rows)
            ListTile(
              key: Key('wallet_row_${r.id}'),
              title: Text(r.title),
              subtitle: Text(shortDate(r.createdAt)),
              trailing: r.kind == 'gift' && r.incoming
                  ? Text(
                      '+${r.diamonds} 💎',
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        color: Colors.green,
                      ),
                    )
                  : CoinText(
                      '${r.incoming ? '+' : '−'}${r.coins}',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: r.incoming ? Colors.green : null,
                      ),
                    ),
            ),
          if (_next != null)
            TextButton(
              onPressed: _loadingMore ? null : _more,
              child: Text(_loadingMore ? 'Loading…' : 'Show more'),
            ),
        ],
      ),
    );
  }
}

class _EarningsTab extends StatefulWidget {
  const _EarningsTab();
  @override
  State<_EarningsTab> createState() => _EarningsTabState();
}

class _EarningsTabState extends State<_EarningsTab> {
  CreatorEarnings? _e;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final e = await context.read<FliqApi>().creatorEarnings();
      if (mounted)
        setState(() {
          _e = e;
          _error = null;
        });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _join() async {
    final adult = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Join the creator program'),
        content: const Text('You must be 18 or older to earn money on FLIQ.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('confirm_adult'),
            onPressed: () => Navigator.pop(c, true),
            child: const Text("I'm 18 or older"),
          ),
        ],
      ),
    );
    if (adult != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await context.read<FliqApi>().joinCreatorProgram();
      await _load();
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) return _Message(_error!, onRetry: _load);
    final e = _e;
    if (e == null) return const Center(child: CircularProgressIndicator());
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            children: [
              Expanded(
                child: _Tile(
                  label: 'Ready to cash out',
                  value: money(e.cashableCents),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _Tile(
                  label: 'Earned in total',
                  value: money(e.lifetimeCents),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '💎 ${e.cashableDiamonds} diamonds now · '
            '${e.last30DaysDiamonds} in the last 30 days. '
            'You keep ${e.sharePercent}% of every gift, '
            'and 1 diamond is worth Nu. 1.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (e.netCents > 0) ...[const SizedBox(height: 16), _CashOutSums(e)],
          const SizedBox(height: 20),
          if (!e.joined) ...[
            const Text(
              'To earn money',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            for (final c in e.checks)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  c.met ? Icons.check_circle : Icons.radio_button_unchecked,
                  color: c.met ? Colors.green : null,
                ),
                title: Text(c.label),
                trailing: Text('${c.have}/${c.need}'),
              ),
            FilledButton(
              key: const Key('join_creator'),
              onPressed: e.eligible && !_busy ? _join : null,
              child: Text(
                e.eligible ? 'Join the creator program' : 'Not there yet',
              ),
            ),
          ] else ...[
            FilledButton.icon(
              key: const Key('cash_out'),
              icon: const Icon(Icons.account_balance),
              onPressed: () => openOnWebsite(context, '/settings/payouts'),
              label: Text(e.payoutsEnabled ? 'Cash out' : 'Set up cash out'),
            ),
            const SizedBox(height: 4),
            Text(
              'Cash out opens FLIQ in your browser. The minimum is '
              '${money(e.minPayoutCents)}.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ],
      ),
    );
  }
}

/// What the host would receive after the bank fee and tax.
class _CashOutSums extends StatelessWidget {
  const _CashOutSums(this.e);
  final CreatorEarnings e;

  @override
  Widget build(BuildContext context) {
    Widget row(String label, String value, {bool bold = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: bold ? const TextStyle(fontWeight: FontWeight.w700) : null,
            ),
          ),
          Text(
            value,
            style: bold ? const TextStyle(fontWeight: FontWeight.w700) : null,
          ),
        ],
      ),
    );
    return Container(
      key: const Key('cash_out_sums'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          row('If you cash out now', money(e.cashableCents)),
          row('Bank fee', '- ${money(e.bankFeeCents)}'),
          row('Tax', e.taxCents > 0 ? '- ${money(e.taxCents)}' : 'None'),
          const Divider(),
          row('You receive', money(e.netCents), bold: true),
          const SizedBox(height: 4),
          Text(
            'You pay the bank fee and tax. They can change.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

class _AnalyticsTab extends StatefulWidget {
  const _AnalyticsTab();
  @override
  State<_AnalyticsTab> createState() => _AnalyticsTabState();
}

class _AnalyticsTabState extends State<_AnalyticsTab> {
  String _range = '7';
  AnalyticsOverview? _a;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final a = await context.read<FliqApi>().analytics(_range);
      if (mounted)
        setState(() {
          _a = a;
          _error = null;
        });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) return _Message(_error!, onRetry: _load);
    final a = _a;
    if (a == null) return const Center(child: CircularProgressIndicator());
    final gained = a.followersByDay.isEmpty
        ? 0
        : a.followersByDay.last.value - a.followersByDay.first.value;
    final periodViews = a.viewsByDay.fold<int>(0, (s, p) => s + p.value);
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: '7', label: Text('7 days')),
              ButtonSegment(value: '28', label: Text('28 days')),
              ButtonSegment(value: '90', label: Text('90 days')),
            ],
            selected: {_range},
            onSelectionChanged: (s) {
              setState(() => _range = s.first);
              _load();
            },
          ),
          const SizedBox(height: 16),
          Text(
            'Views per day · $periodViews in this period',
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          SizedBox(height: 120, child: _Bars(a.viewsByDay)),
          const SizedBox(height: 16),
          GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            childAspectRatio: 2.2,
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            children: [
              _Tile(label: 'Total views', value: '${a.views}'),
              _Tile(
                label: 'Followers',
                value: '${a.followers}${gained > 0 ? ' (+$gained)' : ''}',
              ),
              _Tile(label: 'Likes', value: '${a.likes}'),
              _Tile(label: 'Comments', value: '${a.comments}'),
            ],
          ),
        ],
      ),
    );
  }
}

/// A simple bar chart, one bar per day.
class _Bars extends StatelessWidget {
  const _Bars(this.points);
  final List<DayPoint> points;

  @override
  Widget build(BuildContext context) {
    final top = points.fold<int>(1, (m, p) => p.value > m ? p.value : m);
    final color = Theme.of(context).colorScheme.primary;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (final p in points)
          Expanded(
            child: Tooltip(
              message: '${p.date}: ${p.value}',
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 1),
                height: p.value == 0 ? 2 : 120 * p.value / top,
                color: p.value == 0 ? color.withValues(alpha: 0.2) : color,
              ),
            ),
          ),
      ],
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({required this.label, required this.value, this.coin = false});
  final String label;
  final String value;
  final bool coin;

  static const _big = TextStyle(fontSize: 18, fontWeight: FontWeight.w700);

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(label, style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 4),
        coin ? CoinText(value, style: _big) : Text(value, style: _big),
      ],
    ),
  );
}
