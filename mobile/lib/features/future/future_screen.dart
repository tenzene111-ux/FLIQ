import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/fliq_api.dart';
import '../../core/models/capsule.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import '../feed/format.dart';
import 'capsule_screen.dart';
import 'new_capsule_screen.dart';

/// FLIQ FUTURE: your time capsules, ones you can add to, the ones made for
/// you, and public ones.
class FutureScreen extends StatefulWidget {
  const FutureScreen({super.key});

  @override
  State<FutureScreen> createState() => _FutureScreenState();
}

class _FutureScreenState extends State<FutureScreen> {
  static const _boxes = ['mine', 'shared', 'received', 'public'];
  final Map<String, List<TimeCapsule>?> _lists = {};
  final Map<String, String?> _errors = {};

  @override
  void initState() {
    super.initState();
    for (final b in _boxes) {
      _load(b);
    }
  }

  Future<void> _load(String box) async {
    try {
      final items = await context.read<FliqApi>().capsules(box);
      if (mounted) {
        setState(() {
          _lists[box] = items;
          _errors[box] = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _errors[box] = e.message);
    }
  }

  Future<void> _create() async {
    final made = await Navigator.of(context).push<TimeCapsule>(
      MaterialPageRoute(builder: (_) => const NewCapsuleScreen()),
    );
    if (made == null || !mounted) return;
    setState(() => _lists['mine'] = [made, ...?_lists['mine']]);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Sealed. It opens in ${timeUntil(made.unlockAt)}.'),
      ),
    );
    if (made.audience == CapsuleAudience.everyone) _load('public');
  }

  Future<void> _open(TimeCapsule c, String box) async {
    final deleted = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => CapsuleScreen(capsuleId: c.id)),
    );
    if (deleted == true && mounted) {
      setState(() {
        for (final b in _boxes) {
          _lists[b]?.removeWhere((x) => x.id == c.id);
        }
      });
    } else {
      _load(box);
    }
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('FLIQ FUTURE'),
          bottom: const TabBar(
            tabs: [
              Tab(key: Key('future_tab_mine'), text: 'Mine'),
              Tab(key: Key('future_tab_shared'), text: 'Shared'),
              Tab(key: Key('future_tab_received'), text: 'For me'),
              Tab(key: Key('future_tab_public'), text: 'Public'),
            ],
          ),
        ),
        floatingActionButton: FloatingActionButton.extended(
          key: const Key('future_new'),
          onPressed: _create,
          backgroundColor: FliqColors.pink,
          icon: const Icon(Icons.hourglass_top_rounded),
          label: const Text('New capsule'),
        ),
        body: TabBarView(children: [for (final b in _boxes) _list(b)]),
      ),
    );
  }

  Widget _list(String box) {
    final items = _lists[box];
    if (items == null) {
      final error = _errors[box];
      return error == null
          ? const SkeletonList(rows: 5)
          : EmptyState(
              icon: Icons.wifi_off_rounded,
              title: "Couldn't load capsules",
              message: error,
              actionLabel: 'Try again',
              onAction: () => _load(box),
            );
    }
    if (items.isEmpty) {
      return RefreshIndicator(
        onRefresh: () => _load(box),
        child: ListView(
          children: [
            const SizedBox(height: 120),
            EmptyState(
              icon: Icons.hourglass_empty_rounded,
              title: switch (box) {
                'mine' => 'No capsules yet',
                'shared' => 'Nothing to add to yet',
                'received' => 'Nothing for you yet',
                _ => 'No public capsules yet',
              },
              message: switch (box) {
                'mine' =>
                  'Seal notes, photos, videos or your voice for a date in '
                      'the future. Nobody can open it until then, not even '
                      'you.',
                'shared' =>
                  'When someone invites you to add to their capsule, it '
                      'shows up here.',
                'received' =>
                  'Capsules your friends make for you show up here.',
                _ => 'Capsules anyone shares with everyone show up here.',
              },
            ),
          ],
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: () => _load(box),
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
        itemCount: items.length,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (_, i) => CapsuleTile(
          capsule: items[i],
          showOwner: box != 'mine',
          onTap: () => _open(items[i], box),
        ),
      ),
    );
  }
}

/// One capsule in a list: a glowing card, sealed or open.
class CapsuleTile extends StatelessWidget {
  const CapsuleTile({
    super.key,
    required this.capsule,
    required this.onTap,
    this.showOwner = false,
  });

  final TimeCapsule capsule;
  final VoidCallback onTap;
  final bool showOwner;

  @override
  Widget build(BuildContext context) {
    final c = capsule;
    final sealed = c.isSealed;
    return InkWell(
      key: Key('capsule_${c.id}'),
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          color: FliqColors.surface2,
          border: Border.all(
            color: sealed
                ? FliqColors.purple.withValues(alpha: 0.45)
                : FliqColors.cyan.withValues(alpha: 0.45),
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: sealed ? FliqColors.brandGradient : null,
                color: sealed ? null : FliqColors.cyan.withValues(alpha: 0.2),
              ),
              child: c.occasion != null
                  ? Center(
                      child: Text(
                        c.occasion!.emoji,
                        style: const TextStyle(fontSize: 22),
                      ),
                    )
                  : Icon(
                      sealed ? Icons.lock_rounded : Icons.lock_open_rounded,
                      color: Colors.white,
                    ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    c.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 15,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    [
                      if (showOwner) '@${c.owner.username}',
                      sealed
                          ? 'Opens in ${timeUntil(c.unlockAt)}'
                          : 'Opened ${formatDay(c.unlockAt)}',
                      if (!showOwner) c.audience.label,
                      if (c.itemCount > 0)
                        '${c.itemCount} ${c.itemCount == 1 ? 'thing' : 'things'}',
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: FliqColors.muted,
                      fontSize: 12.5,
                    ),
                  ),
                ],
              ),
            ),
            if (showOwner)
              Avatar(
                url: c.owner.avatarUrl,
                name: c.owner.displayName,
                size: 30,
              ),
          ],
        ),
      ),
    );
  }
}

/// "12 Mar 2031".
String formatDay(DateTime d) {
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
  return '${d.day} ${months[d.month - 1]} ${d.year}';
}
