import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/dream_api.dart';
import '../../core/data/fliq_api.dart';
import '../../core/models/dream.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import 'dream_screen.dart';
import 'new_dream_screen.dart';

/// FLIQ DREAM: your AI stories, and ones other people shared publicly.
class DreamsScreen extends StatefulWidget {
  const DreamsScreen({super.key});

  @override
  State<DreamsScreen> createState() => _DreamsScreenState();
}

class _DreamsScreenState extends State<DreamsScreen> {
  int _reload = 0;

  Future<void> _open(String code) async {
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => DreamScreen(code: code)));
    if (mounted) setState(() => _reload++);
  }

  Future<void> _new() async {
    final code = await Navigator.of(
      context,
    ).push<String>(MaterialPageRoute(builder: (_) => const NewDreamScreen()));
    if (code != null && mounted) await _open(code);
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        backgroundColor: FliqColors.background,
        appBar: AppBar(
          backgroundColor: FliqColors.background,
          title: const Text('Dream'),
          bottom: const TabBar(
            tabs: [
              Tab(text: 'My dreams'),
              Tab(text: 'Explore'),
            ],
          ),
        ),
        floatingActionButton: FloatingActionButton.extended(
          key: const Key('dream_new'),
          onPressed: _new,
          icon: const Icon(Icons.auto_awesome),
          label: const Text('New dream'),
        ),
        body: TabBarView(
          children: [
            _DreamList(
              key: Key('dream_mine_$_reload'),
              mine: true,
              onOpen: _open,
              onNew: _new,
            ),
            _DreamList(
              key: Key('dream_explore_$_reload'),
              mine: false,
              onOpen: _open,
              onNew: _new,
            ),
          ],
        ),
      ),
    );
  }
}

class _DreamList extends StatefulWidget {
  const _DreamList({
    super.key,
    required this.mine,
    required this.onOpen,
    required this.onNew,
  });
  final bool mine;
  final void Function(String code) onOpen;
  final VoidCallback onNew;

  @override
  State<_DreamList> createState() => _DreamListState();
}

class _DreamListState extends State<_DreamList> {
  late Future<({List<DreamCard> dreams, DreamPrices? prices})> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<({List<DreamCard> dreams, DreamPrices? prices})> _load() async {
    final api = context.read<FliqApi>();
    if (widget.mine) {
      final r = await api.myDreams();
      return (dreams: r.dreams, prices: r.prices as DreamPrices?);
    }
    return (dreams: await api.exploreDreams(), prices: null);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder(
      future: _future,
      builder: (context, snap) {
        if (snap.hasError) {
          final e = snap.error;
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                e is ApiException ? e.message : "Couldn't load dreams.",
                textAlign: TextAlign.center,
              ),
            ),
          );
        }
        if (!snap.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final data = snap.data!;
        return RefreshIndicator(
          onRefresh: () async {
            setState(() => _future = _load());
            await _future;
          },
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
            children: [
              if (data.prices != null) _PriceNote(data.prices!),
              if (data.dreams.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 48),
                  child: Column(
                    children: [
                      const Icon(
                        Icons.auto_awesome,
                        size: 48,
                        color: FliqColors.purple,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        widget.mine
                            ? 'Describe a story idea and AI writes it as a short story where you choose what happens.'
                            : 'No public dreams yet. Share one of yours with everyone to be first.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: FliqColors.muted),
                      ),
                      if (widget.mine) ...[
                        const SizedBox(height: 16),
                        FilledButton(
                          onPressed: widget.onNew,
                          child: const Text('Start a dream'),
                        ),
                      ],
                    ],
                  ),
                ),
              for (final d in data.dreams)
                _DreamTile(
                  d,
                  showOwner: !widget.mine,
                  onTap: () => widget.onOpen(d.code),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _PriceNote extends StatelessWidget {
  const _PriceNote(this.p);
  final DreamPrices p;

  @override
  Widget build(BuildContext context) {
    final text = !p.storiesOn
        ? "FLIQ DREAM isn't switched on yet."
        : [
            '${p.freeStoriesLeft} free ${p.freeStoriesLeft == 1 ? 'story' : 'stories'} left today',
            if (p.imagesOn)
              p.freeIllustratedLeft > 0
                  ? '${p.freeIllustratedLeft} free with pictures'
                  : 'pictures ${p.imageCoins} coins',
            if (p.videoOn) 'video ${p.videoCoins} coins a scene',
          ].join(' · ');
    return Container(
      key: const Key('dream_prices'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: FliqColors.surface2,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: FliqColors.border),
      ),
      child: Row(
        children: [
          const Icon(Icons.toll_outlined, size: 18, color: FliqColors.muted),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(fontSize: 13, color: FliqColors.muted),
            ),
          ),
        ],
      ),
    );
  }
}

class _DreamTile extends StatelessWidget {
  const _DreamTile(this.d, {required this.onTap, this.showOwner = false});
  final DreamCard d;
  final VoidCallback onTap;
  final bool showOwner;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: FliqColors.surface2,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: Key('dream_tile_${d.code}'),
          onTap: onTap,
          child: Row(
            children: [
              SizedBox(
                width: 84,
                height: 112,
                child: d.cover != null
                    ? Image.network(
                        d.cover!,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => const _Cover(),
                      )
                    : const _Cover(),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        d.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (d.logline != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          d.logline!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13,
                            color: FliqColors.muted,
                          ),
                        ),
                      ],
                      const SizedBox(height: 8),
                      Text(
                        [
                          if (showOwner && d.owner != null)
                            '@${d.owner!.username}',
                          if (d.status != 'ready') dreamStatusText(d.status),
                          dreamStyles[d.style] ?? d.style,
                          if (d.plays > 0)
                            '${d.plays} ${d.plays == 1 ? 'play' : 'plays'}',
                          if (!showOwner) _vis(d.visibility),
                        ].join(' · '),
                        style: const TextStyle(
                          fontSize: 12,
                          color: FliqColors.muted2,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _vis(String v) => switch (v) {
  'public' => 'Public',
  'link' => 'Link only',
  _ => 'Private',
};

class _Cover extends StatelessWidget {
  const _Cover();
  @override
  Widget build(BuildContext context) => const DecoratedBox(
    decoration: BoxDecoration(gradient: FliqColors.brandGradient),
    child: Center(child: Icon(Icons.auto_awesome, color: Colors.white70)),
  );
}
