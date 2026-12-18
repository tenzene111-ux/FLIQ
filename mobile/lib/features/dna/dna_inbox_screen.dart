import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/dna_api.dart';
import '../../core/data/fliq_api.dart';
import '../../core/models/dna.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import 'lineage_screen.dart';

/// Settings → Credits, remixes & claims: credits people gave you, remix
/// requests (yours and to you) and copyright claims.
class DnaInboxScreen extends StatelessWidget {
  const DnaInboxScreen({super.key});

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 3,
    child: Scaffold(
      backgroundColor: FliqColors.background,
      appBar: AppBar(
        title: const Text('Credits, remixes & claims'),
        bottom: const TabBar(
          tabs: [
            Tab(key: Key('dna_tab_credits'), text: 'Credits'),
            Tab(key: Key('dna_tab_remixes'), text: 'Remixes'),
            Tab(key: Key('dna_tab_claims'), text: 'Claims'),
          ],
        ),
      ),
      body: const TabBarView(
        children: [_CreditsTab(), _RemixTab(), _ClaimsTab()],
      ),
    ),
  );
}

void _openDna(BuildContext context, String videoId) => Navigator.of(context)
    .push(
      MaterialPageRoute<void>(builder: (_) => LineageScreen(videoId: videoId)),
    );

/// Loads a list and shows it, or an empty / error state.
class _Loader<T> extends StatefulWidget {
  const _Loader({required this.load, required this.row, required this.empty});
  final Future<List<T>> Function(FliqApi api) load;
  final Widget Function(BuildContext context, T item) row;
  final String empty;

  @override
  State<_Loader<T>> createState() => _LoaderState<T>();
}

class _LoaderState<T> extends State<_Loader<T>> {
  List<T>? _items;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final items = await widget.load(context.read<FliqApi>());
      if (mounted) setState(() => (_items = items, _error = null));
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    if (_error != null && items == null) {
      return EmptyState(
        icon: Icons.wifi_off_rounded,
        title: "Couldn't load this",
        message: _error,
        actionLabel: 'Try again',
        onAction: _load,
      );
    }
    if (items == null) return const Center(child: CircularProgressIndicator());
    if (items.isEmpty)
      return EmptyState(icon: Icons.account_tree_outlined, title: widget.empty);
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        children: [for (final i in items) widget.row(context, i)],
      ),
    );
  }
}

class _CreditsTab extends StatelessWidget {
  const _CreditsTab();

  @override
  Widget build(BuildContext context) => _Loader<MyCredit>(
    load: (api) => api.myCredits(),
    empty: 'Nobody has credited you yet',
    row: (context, c) => ListTile(
      key: Key('my_credit_${c.videoId}'),
      leading: const Icon(Icons.badge_outlined, color: FliqColors.cyan),
      title: Text(
        '${creditRoleLabel(c.role)} on @${c.owner?.username ?? ''}\'s video',
        style: const TextStyle(color: Colors.white),
      ),
      subtitle: Text(
        '${c.caption.isEmpty ? 'Video' : c.caption} · ${c.sharePct}% of gifts · ${switch (c.status) {
          'invited' => 'waiting for your answer',
          'accepted' => 'accepted',
          _ => 'declined',
        }}',
        maxLines: 2,
        style: const TextStyle(color: FliqColors.muted, fontSize: 12),
      ),
      onTap: () => _openDna(context, c.videoId),
    ),
  );
}

class _RemixTab extends StatelessWidget {
  const _RemixTab();

  @override
  Widget build(BuildContext context) => _Loader<RemixRequestInfo>(
    load: (api) async => [
      ...await api.remixRequests('incoming'),
      ...await api.remixRequests('outgoing'),
    ],
    empty: 'No remix requests',
    row: (context, r) => ListTile(
      key: Key('my_request_${r.id}'),
      leading: const Icon(Icons.call_split_rounded, color: FliqColors.magenta),
      title: Text(
        r.status == 'pending' &&
                r.sourceOwner != null &&
                r.requester?.id != null &&
                r.sourceOwner!.id != r.requester!.id
            ? '@${r.requester!.username} → @${r.sourceOwner!.username}: ${r.kind}'
            : '${r.kind} of @${r.sourceOwner?.username ?? ''}',
        style: const TextStyle(color: Colors.white),
      ),
      subtitle: Text(
        '${r.sourceCaption.isEmpty ? 'Video' : r.sourceCaption} · ${switch (r.status) {
          'pending' => 'waiting for an answer',
          'approved' => 'approved',
          'used' => 'made',
          'declined' => 'declined',
          _ => r.status,
        }}${r.sharePct > 0 ? ' · ${r.sharePct}% to the original' : ''}',
        style: const TextStyle(color: FliqColors.muted, fontSize: 12),
      ),
      onTap: r.sourceId == null ? null : () => _openDna(context, r.sourceId!),
    ),
  );
}

class _ClaimsTab extends StatelessWidget {
  const _ClaimsTab();

  @override
  Widget build(BuildContext context) => _Loader<CopyrightClaimInfo>(
    load: (api) async => [
      ...await api.copyrightClaims('against'),
      ...await api.copyrightClaims('mine'),
    ],
    empty: 'No copyright claims',
    row: (context, c) => ListTile(
      key: Key('my_claim_${c.id}'),
      leading: const Icon(Icons.copyright_rounded, color: FliqColors.warning),
      title: Text(
        '@${c.claimant.username} on @${c.videoOwner?.username ?? ''}\'s video',
        style: const TextStyle(color: Colors.white),
      ),
      subtitle: Text(
        '${c.description} · ${c.status}',
        maxLines: 2,
        style: const TextStyle(color: FliqColors.muted, fontSize: 12),
      ),
      onTap: () => _openDna(context, c.videoId),
    ),
  );
}
