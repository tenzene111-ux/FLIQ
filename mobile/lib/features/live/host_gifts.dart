import 'package:flutter/material.dart';

import '../../core/data/fliq_api.dart';
import '../../core/models/live.dart';
import '../feed/format.dart';
import 'gift_fx.dart';

/// The host's running total, under the header of their own LIVE. Tapping it
/// opens the list of who sent what.
class HostGiftsPill extends StatelessWidget {
  const HostGiftsPill({super.key, required this.summary, required this.onTap});

  final LiveGiftSummary summary;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '${formatCoins(summary.coins)} coins received. See gifts',
      excludeSemantics: true,
      child: Material(
        color: Colors.black54,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          key: const Key('host_gifts_pill'),
          onTap: onTap,
          borderRadius: BorderRadius.circular(20),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.card_giftcard, size: 16),
                const SizedBox(width: 8),
                CoinAmount(summary.coins, size: 14),
                const Icon(
                  Icons.chevron_right,
                  size: 16,
                  color: Colors.white60,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Host: totals, top gifters and every recent gift with its sender and coins.
class HostGiftsSheet extends StatefulWidget {
  const HostGiftsSheet({super.key, required this.api, required this.liveId});

  final FliqApi api;
  final String liveId;

  @override
  State<HostGiftsSheet> createState() => _HostGiftsSheetState();
}

class _HostGiftsSheetState extends State<HostGiftsSheet> {
  late Future<LiveGiftSummary> _load = widget.api.liveGifts(widget.liveId);

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.6,
        child: FutureBuilder<LiveGiftSummary>(
          future: _load,
          builder: (context, snap) {
            if (snap.hasError) {
              return Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text("Couldn't load your gifts."),
                    TextButton(
                      onPressed: () => setState(() {
                        _load = widget.api.liveGifts(widget.liveId);
                      }),
                      child: const Text('Try again'),
                    ),
                  ],
                ),
              );
            }
            final s = snap.data;
            if (s == null) {
              return const Center(child: CircularProgressIndicator());
            }
            return ListView(
              padding: const EdgeInsets.symmetric(vertical: 16),
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Gifts in this LIVE',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 8),
                      CoinAmount(s.coins, size: 24),
                      const SizedBox(height: 4),
                      Text(
                        'You earned ${formatCoins(s.diamonds)} diamonds from '
                        '${formatCoins(s.giftCount)} '
                        '${s.giftCount == 1 ? 'gift' : 'gifts'}',
                        style: const TextStyle(
                          fontSize: 12,
                          color: Colors.white70,
                        ),
                      ),
                    ],
                  ),
                ),
                if (s.gifts.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(32),
                    child: Text(
                      'No gifts yet. They show up here as they arrive.',
                      textAlign: TextAlign.center,
                    ),
                  )
                else ...[
                  const _Heading('Top gifters'),
                  for (final (i, g) in s.topGifters.indexed)
                    ListTile(
                      dense: true,
                      leading: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 24,
                            child: Text(
                              '${i + 1}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          Avatar(
                            url: g.user.avatarUrl,
                            name: g.user.displayName,
                            size: 36,
                          ),
                        ],
                      ),
                      title: Text('@${g.user.username}'),
                      trailing: CoinAmount(g.coins),
                    ),
                  const _Heading('Latest gifts'),
                  for (final g in s.gifts)
                    ListTile(
                      dense: true,
                      leading: Avatar(
                        url: g.user.avatarUrl,
                        name: g.user.displayName,
                        size: 36,
                      ),
                      title: Text('@${g.user.username}'),
                      subtitle: Text(
                        'sent ${g.giftEmoji} ${g.giftName}'
                        '${g.quantity > 1 ? ' x${g.quantity}' : ''}'
                        ' · ${timeAgo(g.createdAt)}',
                      ),
                      trailing: CoinAmount(g.coins),
                    ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
    child: Text(
      text,
      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
    ),
  );
}
