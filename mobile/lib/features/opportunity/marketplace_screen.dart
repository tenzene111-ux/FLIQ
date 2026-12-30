import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/fliq_api.dart';
import '../../core/data/opportunity_api.dart';
import '../../core/models/opportunity.dart';
import '../../core/ui/fliq_theme.dart';
import 'deals_screen.dart';
import 'listing_editor_screen.dart';
import 'listing_screen.dart';
import 'market_profile_screen.dart';
import 'opportunity_widgets.dart';

/// FLIQ OPPORTUNITY: brand deals, creative projects and services.
class MarketplaceScreen extends StatefulWidget {
  const MarketplaceScreen({super.key, this.initialTab = 0});
  final int initialTab;

  @override
  State<MarketplaceScreen> createState() => _MarketplaceScreenState();
}

class _MarketplaceScreenState extends State<MarketplaceScreen> {
  static const tabs = [
    ('for-you', 'For you'),
    ('brand', 'Brand deals'),
    ('project', 'Projects'),
    ('service', 'Services'),
    ('mine', 'My listings'),
    ('applied', 'Applied'),
  ];
  final _search = TextEditingController();
  int _reload = 0;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _push(Widget page) async {
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => page));
    if (mounted) setState(() => _reload++);
  }

  Future<void> _post() async {
    final code = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const ListingEditorScreen()),
    );
    if (code != null && mounted) await _push(ListingScreen(code: code));
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: tabs.length,
      initialIndex: widget.initialTab,
      child: Scaffold(
        backgroundColor: FliqColors.background,
        appBar: AppBar(
          backgroundColor: FliqColors.background,
          title: const Text('Opportunities'),
          actions: [
            IconButton(
              key: const Key('opp_deals'),
              tooltip: 'My deals',
              icon: const Icon(Icons.handshake_outlined),
              onPressed: () => _push(const DealsScreen()),
            ),
            IconButton(
              key: const Key('opp_profile'),
              tooltip: 'My marketplace profile',
              icon: const Icon(Icons.badge_outlined),
              onPressed: () => _push(const MarketProfileScreen()),
            ),
          ],
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(104),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                  child: TextField(
                    key: const Key('opp_search'),
                    controller: _search,
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) => setState(() => _reload++),
                    decoration: const InputDecoration(
                      hintText: 'Search skills, brands, projects',
                      prefixIcon: Icon(Icons.search),
                      isDense: true,
                    ),
                  ),
                ),
                TabBar(
                  isScrollable: true,
                  tabAlignment: TabAlignment.start,
                  tabs: [for (final t in tabs) Tab(text: t.$2)],
                ),
              ],
            ),
          ),
        ),
        floatingActionButton: FloatingActionButton.extended(
          key: const Key('opp_new'),
          onPressed: _post,
          icon: const Icon(Icons.add),
          label: const Text('Post'),
        ),
        body: TabBarView(
          children: [
            for (final t in tabs)
              _ListingList(
                key: Key('opp_tab_${t.$1}_$_reload'),
                tab: t.$1,
                query: _search.text.trim(),
                onOpen: (code) => _push(ListingScreen(code: code)),
                onProfile: () => _push(const MarketProfileScreen()),
              ),
          ],
        ),
      ),
    );
  }
}

class _ListingList extends StatefulWidget {
  const _ListingList({
    super.key,
    required this.tab,
    required this.query,
    required this.onOpen,
    required this.onProfile,
  });
  final String tab;
  final String query;
  final void Function(String code) onOpen;
  final VoidCallback onProfile;

  @override
  State<_ListingList> createState() => _ListingListState();
}

class _ListingListState extends State<_ListingList> {
  List<Listing>? _items;
  bool _personalised = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await context.read<FliqApi>().listings(
        tab: widget.tab,
        q: widget.query,
      );
      if (mounted) {
        setState(() {
          _items = r.listings;
          _personalised = r.personalised;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted)
        setState(() => _error = errorText(e, "Couldn't load listings."));
    }
  }

  String get _empty => switch (widget.tab) {
    'mine' => "You haven't posted anything yet. Tap Post to offer a deal, a project or your service.",
    'applied' => "You haven't applied to anything yet.",
    'service' => 'No services offered yet.',
    _ => 'Nothing posted here yet. Be the first!',
  };

  @override
  Widget build(BuildContext context) {
    final items = _items;
    if (items == null && _error == null) {
      return const Center(child: CircularProgressIndicator());
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.only(top: 8, bottom: 96),
        children: [
          if (widget.tab == 'for-you' && !_personalised)
            Card(
              key: const Key('opp_profile_hint'),
              color: FliqColors.surface3,
              margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: ListTile(
                leading: const Icon(
                  Icons.auto_awesome,
                  color: FliqColors.magenta,
                ),
                title: const Text('Get matched to opportunities'),
                subtitle: const Text(
                  'Add your skills to your marketplace profile.',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: widget.onProfile,
              ),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Text(_error!, textAlign: TextAlign.center),
            )
          else if (items!.isEmpty)
            Padding(
              padding: const EdgeInsets.all(32),
              child: Text(
                _empty,
                textAlign: TextAlign.center,
                style: const TextStyle(color: FliqColors.muted),
              ),
            )
          else
            for (final l in items)
              ListingTile(listing: l, onTap: () => widget.onOpen(l.code)),
        ],
      ),
    );
  }
}
