import 'package:flutter/material.dart';

import '../../core/data/fliq_api.dart';
import '../../core/data/live_fans_api.dart';
import '../../core/models/live_fans.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/glass.dart';
import '../feed/format.dart';
import 'fan_club.dart';
import 'gift_fx.dart';

/// The pictures of the 3 people who gave the most; tap for the whole ranking.
class TopGiftersPill extends StatelessWidget {
  const TopGiftersPill({
    super.key,
    required this.top,
    required this.onTap,
    this.me,
  });

  /// My username: if I'm one of them, my place shows instead.
  final String? me;

  final List<GiverRow> top;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final mine = top.indexWhere((g) => g.user.username == me);
    return Semantics(
      button: true,
      label: mine < 0 ? 'Gift ranking' : 'Gift ranking, you are #${mine + 1}',
      excludeSemantics: true,
      child: Glass(
        radius: 23,
        height: 46,
        child: InkWell(
          key: const Key('gift_ranking_pill'),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (mine >= 0)
                  Text(
                    '#${mine + 1} gifter',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  )
                else ...[
                  const Icon(
                    Icons.emoji_events,
                    size: 16,
                    color: Color(0xFFFFD54F),
                  ),
                  for (final g in top.take(2))
                    Padding(
                      padding: const EdgeInsets.only(left: 4),
                      child: Avatar(
                        url: g.user.avatarUrl,
                        name: g.user.displayName,
                        size: 24,
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Who gave the most, in this LIVE or in the host's last 7 days, and where I
/// stand.
class GiftRankingSheet extends StatefulWidget {
  const GiftRankingSheet({
    super.key,
    required this.api,
    required this.liveId,
    this.onSendGift,
  });

  final FliqApi api;
  final String liveId;

  /// Opens the gift menu; null for the host, who isn't ranked.
  final VoidCallback? onSendGift;

  @override
  State<GiftRankingSheet> createState() => _GiftRankingSheetState();
}

class _GiftRankingSheetState extends State<GiftRankingSheet> {
  bool _week = false;
  late Future<GiftRanking> _load = _ask();

  Future<GiftRanking> _ask() =>
      widget.api.giftRanking(widget.liveId, week: _week);

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.6,
      child: Column(
        children: [
          const SizedBox(height: 18),
          const Text(
            'Gift ranking',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          SegmentedButton<bool>(
            key: const Key('ranking_period'),
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: false, label: Text('This LIVE')),
              ButtonSegment(value: true, label: Text('Last 7 days')),
            ],
            selected: {_week},
            onSelectionChanged: (v) => setState(() {
              _week = v.first;
              _load = _ask();
            }),
          ),
          Expanded(
            child: FutureBuilder<GiftRanking>(
              future: _load,
              builder: (context, snap) {
                if (snap.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                final r = snap.data;
                if (r == null) {
                  return Center(
                    child: TextButton(
                      onPressed: () => setState(() {
                        _load = _ask();
                      }),
                      child: const Text("Couldn't load. Try again"),
                    ),
                  );
                }
                return Column(
                  children: [
                    Expanded(
                      child: r.top.isEmpty
                          ? const Center(
                              child: Text(
                                'No gifts yet.',
                                style: TextStyle(color: FliqColors.muted),
                              ),
                            )
                          : ListView(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              children: [
                                for (final (i, g) in r.top.indexed)
                                  ListTile(
                                    dense: true,
                                    leading: RankedAvatar(
                                      place: i + 1,
                                      user: g.user,
                                    ),
                                    title: Text(
                                      '@${g.user.username}',
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    trailing: CoinAmount(g.coins),
                                  ),
                              ],
                            ),
                    ),
                    if (widget.onSendGift != null) _mine(r),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    ),
  );

  Widget _mine(GiftRanking r) {
    final next = r.toNext;
    final String text;
    if (r.rank == 1) {
      text = "You're number 1";
    } else if (next == null) {
      text = 'Send a gift to be the first';
    } else if (r.rank == null) {
      text = '${formatCoins(next)} coins to get on the list';
    } else {
      text = '${formatCoins(next)} coins to move up';
    }
    return Container(
      color: Colors.white10,
      padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  r.rank == null ? 'Not ranked yet' : 'You · #${r.rank}',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                Text(
                  text,
                  style: const TextStyle(fontSize: 12, color: FliqColors.muted),
                ),
              ],
            ),
          ),
          FilledButton(
            onPressed: () {
              Navigator.of(context).pop();
              widget.onSendGift!();
            },
            child: const Text('Send a gift'),
          ),
        ],
      ),
    );
  }
}
