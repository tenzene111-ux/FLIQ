import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/fliq_api.dart';
import '../../core/data/realm_api.dart';
import '../../core/models/realm.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import 'realm_editor_screen.dart';
import 'realm_play_screen.dart';
import 'realm_world.dart';

/// FLIQ REALM home: Discover published worlds (busiest first, or newest,
/// with search), your own worlds, and making a new one from a sentence.
class RealmListScreen extends StatefulWidget {
  const RealmListScreen({super.key, this.startOnMine = false});
  final bool startOnMine;

  @override
  State<RealmListScreen> createState() => _RealmListScreenState();
}

class _RealmListScreenState extends State<RealmListScreen> {
  late final FliqApi _api = context.read<FliqApi>();
  List<Realm>? _discover;
  List<Realm>? _mine;
  String? _error;
  String _sort = 'popular';
  final _search = TextEditingController();
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    _debounce?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final r = await Future.wait([
        _api.realmDiscover(sort: _sort, q: _search.text.trim()),
        _api.realmMine(),
      ]);
      if (mounted)
        setState(() => (_discover = r[0], _mine = r[1], _error = null));
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _create() async {
    final made = await Navigator.of(context).push<RealmMade>(
      MaterialPageRoute(builder: (_) => const RealmCreateScreen()),
    );
    if (made == null || !mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            RealmEditorScreen(code: made.realm.code, note: made.note),
      ),
    );
    if (mounted) unawaited(_load());
  }

  Future<void> _open(Realm r, {bool edit = false}) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => edit
            ? RealmEditorScreen(code: r.code)
            : RealmPlayScreen(code: r.code),
      ),
    );
    if (mounted) unawaited(_load());
  }

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 2,
    initialIndex: widget.startOnMine ? 1 : 0,
    child: Scaffold(
      appBar: AppBar(
        title: const Text('Worlds'),
        bottom: const TabBar(
          tabs: [
            Tab(key: Key('realm_tab_discover'), text: 'Discover'),
            Tab(key: Key('realm_tab_mine'), text: 'My worlds'),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('realm_new'),
        onPressed: _create,
        icon: const Icon(Icons.auto_awesome_rounded),
        label: const Text('Make a world'),
      ),
      body: _error != null
          ? EmptyState(
              icon: Icons.error_outline,
              title: _error!,
              actionLabel: 'Try again',
              onAction: _load,
            )
          : TabBarView(children: [_discoverTab(), _mineTab()]),
    ),
  );

  Widget _discoverTab() {
    final list = _discover;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(
          FliqSizes.pad,
          FliqSizes.pad,
          FliqSizes.pad,
          96,
        ),
        children: [
          TextField(
            key: const Key('realm_search'),
            controller: _search,
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search_rounded),
              hintText: 'Search worlds',
            ),
            onChanged: (_) {
              _debounce?.cancel();
              _debounce = Timer(const Duration(milliseconds: 400), _load);
            },
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              for (final s in const {
                'popular': 'Busy now',
                'new': 'Newest',
              }.entries)
                ChoiceChip(
                  key: Key('realm_sort_${s.key}'),
                  label: Text(s.value),
                  selected: _sort == s.key,
                  onSelected: (_) {
                    setState(() => _sort = s.key);
                    _load();
                  },
                ),
            ],
          ),
          const SizedBox(height: 8),
          if (list == null)
            const Padding(
              padding: EdgeInsets.all(40),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (list.isEmpty)
            const EmptyState(
              icon: Icons.public_rounded,
              title: 'No worlds yet',
              message: 'Published worlds show up here. Make the first one!',
            )
          else
            for (final r in list) RealmCard(realm: r, onTap: () => _open(r)),
        ],
      ),
    );
  }

  Widget _mineTab() {
    final list = _mine;
    if (list == null) return const Center(child: CircularProgressIndicator());
    if (list.isEmpty) {
      return EmptyState(
        icon: Icons.auto_awesome_rounded,
        title: 'Make your first world',
        message: 'Describe it in a sentence and FLIQ sets it up for you.',
        actionLabel: 'Make a world',
        onAction: _create,
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        FliqSizes.pad,
        FliqSizes.pad,
        FliqSizes.pad,
        96,
      ),
      children: [
        for (final r in list)
          RealmCard(
            realm: r,
            showStatus: true,
            onTap: () => _open(r, edit: true),
            onPlay: () => _open(r),
          ),
      ],
    );
  }
}

/// A world in a list.
class RealmCard extends StatelessWidget {
  const RealmCard({
    super.key,
    required this.realm,
    required this.onTap,
    this.onPlay,
    this.showStatus = false,
  });
  final Realm realm;
  final VoidCallback onTap;
  final VoidCallback? onPlay;
  final bool showStatus;

  @override
  Widget build(BuildContext context) {
    final r = realm;
    final p = realmPalette(r.theme);
    final status = switch (r.status) {
      'published' =>
        r.visibility == 'public' ? 'Published' : 'Published · ${r.visibility}',
      'hidden' => 'Hidden after reports',
      _ => 'Draft',
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: FliqColors.surface2,
        borderRadius: BorderRadius.circular(FliqSizes.radius),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: Key('realm_card_${r.code}'),
          onTap: onTap,
          child: Row(
            children: [
              Container(
                width: 92,
                height: 92,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [p.skyTop, p.accent],
                  ),
                ),
                child: Icon(
                  switch (r.template) {
                    'island' => Icons.beach_access_rounded,
                    'arena' => Icons.stadium_rounded,
                    'space' => Icons.rocket_launch_rounded,
                    'town' => Icons.location_city_rounded,
                    _ => Icons.park_rounded,
                  },
                  color: Colors.white,
                  size: 36,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        r.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 16,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        showStatus ? status : 'by @${r.owner.username}',
                        style: const TextStyle(
                          color: FliqColors.muted,
                          fontSize: 13,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          for (final a in r.activities)
                            _Tag(switch (a) {
                              'collect' => 'Collect',
                              'quiz' => 'Quiz',
                              'race' => 'Race',
                              _ => a,
                            }),
                          if (r.playersNow > 0)
                            _Tag('${r.playersNow} here now', hot: true),
                          if (r.plays > 0) _Tag('${r.plays} played'),
                          if (r.aiMade) const _Tag('AI'),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              if (onPlay != null)
                IconButton(
                  key: Key('realm_play_${r.code}'),
                  tooltip: 'Play',
                  icon: const Icon(Icons.play_circle_fill_rounded, size: 32),
                  onPressed: onPlay,
                ),
              const SizedBox(width: 6),
            ],
          ),
        ),
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag(this.text, {this.hot = false});
  final String text;
  final bool hot;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
    decoration: BoxDecoration(
      color: hot
          ? FliqColors.pink.withValues(alpha: 0.25)
          : FliqColors.surface3,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Text(text, style: const TextStyle(fontSize: 11)),
  );
}

/// Making a world from a sentence. With AI on, the first 3 a day are free,
/// then 1 coin each (or the simple builder, for free).
class RealmCreateScreen extends StatefulWidget {
  const RealmCreateScreen({super.key});

  @override
  State<RealmCreateScreen> createState() => _RealmCreateScreenState();
}

class _RealmCreateScreenState extends State<RealmCreateScreen> {
  late final FliqApi _api = context.read<FliqApi>();
  final _prompt = TextEditingController();
  RealmOptions? _options;
  String? _template;
  bool _useCoin = false;
  bool _busy = false;
  String? _error;

  static const _ideas = [
    'A treasure hunt on a tropical island',
    'A space race around the moon',
    'A quiz garden about Bhutan',
    'A cosy town with a fountain and lamps',
  ];

  @override
  void initState() {
    super.initState();
    _api
        .realmOptions()
        .then((o) {
          if (mounted) setState(() => _options = o);
        })
        .catchError((Object _) {});
  }

  @override
  void dispose() {
    _prompt.dispose();
    super.dispose();
  }

  Future<void> _make() async {
    final text = _prompt.text.trim();
    if (text.length < 3) {
      setState(() => _error = 'Describe your world in a few words.');
      return;
    }
    setState(() => (_busy = true, _error = null));
    try {
      final made = await _api.realmGenerate(
        text,
        template: _template,
        useCoin: _useCoin,
      );
      if (mounted) Navigator.of(context).pop(made);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final o = _options;
    final String aiLine;
    if (o == null) {
      aiLine = '';
    } else if (!o.ai) {
      aiLine = 'The simple builder sets up your world from your words.';
    } else if (o.freeAiLeft > 0) {
      aiLine =
          'AI sets it up for you. ${o.freeAiLeft} free AI ${o.freeAiLeft == 1 ? 'setup' : 'setups'} left today.';
    } else {
      aiLine =
          'You\'ve used today\'s free AI setups. Use ${o.aiCoinPrice} coin for AI, or the simple builder for free.';
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Make a world')),
      body: ListView(
        padding: const EdgeInsets.all(FliqSizes.pad),
        children: [
          const Text(
            'Describe your world',
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          const Text(
            'Worlds are built from safe ready-made pieces: 5 templates, trees and houses, stars to collect, quiz boards and race checkpoints.',
            style: TextStyle(color: FliqColors.muted),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('realm_prompt'),
            controller: _prompt,
            maxLength: 300,
            minLines: 2,
            maxLines: 4,
            decoration: const InputDecoration(
              hintText: 'A treasure hunt on a tropical island…',
            ),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final i in _ideas)
                ActionChip(
                  label: Text(i),
                  onPressed: () => setState(() => _prompt.text = i),
                ),
            ],
          ),
          const SizedBox(height: 16),
          const Text(
            'Template (optional)',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(
                key: const Key('realm_make_tpl_auto'),
                label: const Text('Let FLIQ pick'),
                selected: _template == null,
                onSelected: (_) => setState(() => _template = null),
              ),
              for (final t in realmTemplates.entries)
                ChoiceChip(
                  key: Key('realm_make_tpl_${t.key}'),
                  label: Text(t.value),
                  tooltip: realmTemplateHints[t.key],
                  selected: _template == t.key,
                  onSelected: (_) => setState(() => _template = t.key),
                ),
            ],
          ),
          const SizedBox(height: 16),
          if (aiLine.isNotEmpty)
            Row(
              children: [
                const Icon(
                  Icons.auto_awesome_rounded,
                  size: 18,
                  color: FliqColors.magenta,
                ),
                const SizedBox(width: 8),
                Expanded(child: Text(aiLine, key: const Key('realm_ai_line'))),
              ],
            ),
          if (o != null && o.ai && o.freeAiLeft == 0)
            SwitchListTile(
              key: const Key('realm_use_coin'),
              contentPadding: EdgeInsets.zero,
              value: _useCoin,
              title: Text('Use ${o.aiCoinPrice} coin for an AI setup'),
              onChanged: (v) => setState(() => _useCoin = v),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _error!,
                key: const Key('realm_make_error'),
                style: const TextStyle(color: FliqColors.pink),
              ),
            ),
          const SizedBox(height: 16),
          GradientButton(
            key: const Key('realm_make'),
            label: 'Make my world',
            icon: Icons.auto_awesome_rounded,
            loading: _busy,
            onPressed: _busy ? null : _make,
          ),
          const SizedBox(height: 8),
          const Text(
            'Everything is checked for safety. AI-made worlds are labelled, and you can change anything before publishing.',
            style: TextStyle(color: FliqColors.muted, fontSize: 12),
          ),
        ],
      ),
    );
  }
}
