import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/fliq_api.dart';
import '../../core/data/opportunity_api.dart';
import '../../core/models/opportunity.dart';
import '../../core/ui/fliq_theme.dart';
import '../feed/format.dart';
import 'contract_screen.dart';
import 'opportunity_widgets.dart';

/// Your contracts and the real money that moved through them.
class DealsScreen extends StatefulWidget {
  const DealsScreen({super.key});

  @override
  State<DealsScreen> createState() => _DealsScreenState();
}

class _DealsScreenState extends State<DealsScreen> {
  late final FliqApi _api = context.read<FliqApi>();
  Deals? _deals;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final d = await _api.deals();
      if (mounted) setState(() => _deals = d);
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _deals;
    return Scaffold(
      backgroundColor: FliqColors.background,
      appBar: AppBar(
        backgroundColor: FliqColors.background,
        title: const Text('My deals'),
      ),
      body: d == null
          ? Center(
              child: _error == null
                  ? const CircularProgressIndicator()
                  : Text(_error!),
            )
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  GridView.count(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    crossAxisCount: 2,
                    mainAxisSpacing: 8,
                    crossAxisSpacing: 8,
                    childAspectRatio: 2.3,
                    children: [
                      _tile(
                        'deals_earned',
                        'Earned',
                        '${exact(d.summary.earnedDiamonds)} diamonds',
                      ),
                      _tile(
                        'deals_held_for_me',
                        'Held for you',
                        coins(d.summary.heldForMe)
                            .replaceAll('To agree', '0 coins'),
                      ),
                      _tile(
                        'deals_spent',
                        'Paid to creators',
                        '${exact(d.summary.spentCoins)} coins',
                      ),
                      _tile(
                        'deals_held_from_me',
                        'You have held',
                        '${exact(d.summary.heldFromMe)} coins',
                      ),
                      _tile(
                        'deals_refunded',
                        'Refunded to you',
                        '${exact(d.summary.refundedToMe)} coins',
                      ),
                      _tile(
                        'deals_commission',
                        'FLIQ commission',
                        '${exact(d.summary.commissionPaid)} (${d.commissionPct}%)',
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Only real payments are counted. Diamonds can be cashed out from your wallet.',
                    style: TextStyle(fontSize: 11, color: FliqColors.muted),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Contracts',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
                  ),
                  if (d.contracts.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 24),
                      child: Text(
                        'No contracts yet. Apply to a listing, or post one, to get started.',
                        style: TextStyle(color: FliqColors.muted),
                      ),
                    ),
                  for (final c in d.contracts)
                    ListTile(
                      key: Key('deal_${c.code}'),
                      contentPadding: EdgeInsets.zero,
                      leading: Avatar(
                        url: c.other?.avatarUrl,
                        name: c.other?.displayName ?? '?',
                        size: 40,
                      ),
                      title: Text(
                        c.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        '${c.me == 'client' ? 'You hired' : 'Working for'} @${c.other?.username ?? ''} · ${c.done}/${c.milestones} done · ${coins(c.totalCoins)}',
                        style: const TextStyle(fontSize: 12),
                      ),
                      trailing: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Pill(
                            contractStatusLabel(c.status),
                            color: statusColor(c.status),
                          ),
                          if (c.waitingOnMe)
                            const Padding(
                              padding: EdgeInsets.only(top: 4),
                              child: Text(
                                'Your turn',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: FliqColors.pink,
                                ),
                              ),
                            ),
                        ],
                      ),
                      onTap: () async {
                        await Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => ContractScreen(code: c.code),
                          ),
                        );
                        _load();
                      },
                    ),
                ],
              ),
            ),
    );
  }

  Widget _tile(String key, String label, String value) => Container(
    key: Key(key),
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(
      color: FliqColors.surface2,
      borderRadius: BorderRadius.circular(FliqSizes.radius),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(
          value,
          style: const TextStyle(fontWeight: FontWeight.w700),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        Text(
          label,
          style: const TextStyle(fontSize: 11, color: FliqColors.muted),
        ),
      ],
    ),
  );
}
