import '../../core/data/realm_api.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/auth/auth_state.dart';
import '../../core/data/fliq_api.dart';
import '../../core/data/portals_api.dart';
import '../../core/models/live.dart';
import '../../core/models/portal.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import 'journey_editor_screen.dart';
import 'journey_screen.dart';
import 'portal_card.dart';
import 'portal_history_screen.dart';
import 'portal_nav.dart';

/// Settings → Portals & journeys: the portals I made (to my videos,
/// profile, groups, LIVEs, events, stories and capsules), my journeys, and
/// where I went.
class MyPortalsScreen extends StatefulWidget {
  const MyPortalsScreen({super.key});

  @override
  State<MyPortalsScreen> createState() => _MyPortalsScreenState();
}

class _MyPortalsScreenState extends State<MyPortalsScreen> {
  late final _api = context.read<FliqApi>();
  MyPortals? _data;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final d = await _api.myPortals();
      if (mounted) setState(() => (_data = d, _error = null));
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _newPortal() async {
    final made = await Navigator.of(context).push<MyPortal>(
      MaterialPageRoute(
        builder: (_) => NewPortalScreen(coming: _data?.coming ?? const []),
      ),
    );
    if (made != null) await _load();
  }

  Future<void> _newJourney() async {
    final portals = _data?.portals ?? const [];
    if (portals.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Make a portal first. A journey connects your portals in order.',
          ),
        ),
      );
      return;
    }
    final saved = await Navigator.of(context).push<MyJourney>(
      MaterialPageRoute(builder: (_) => JourneyEditorScreen(portals: portals)),
    );
    if (saved != null) await _load();
  }

  Future<void> _portalMenu(MyPortal p) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                key: const Key('portal_menu_open'),
                leading: const Icon(Icons.blur_circular_rounded),
                title: const Text('Go through'),
                onTap: () => Navigator.pop(c, 'open'),
              ),
              ListTile(
                key: const Key('portal_menu_share'),
                leading: const Icon(Icons.ios_share_rounded),
                title: const Text('Share link'),
                onTap: () => Navigator.pop(c, 'share'),
              ),
              ListTile(
                key: const Key('portal_menu_copy'),
                leading: const Icon(Icons.link_rounded),
                title: const Text('Copy link'),
                onTap: () => Navigator.pop(c, 'copy'),
              ),
              ListTile(
                key: const Key('portal_menu_edit'),
                leading: const Icon(Icons.tune_rounded),
                title: const Text('Edit who can open it and where it shows'),
                onTap: () => Navigator.pop(c, 'edit'),
              ),
              ListTile(
                key: const Key('portal_menu_toggle'),
                leading: Icon(
                  p.enabled
                      ? Icons.pause_circle_outline
                      : Icons.play_circle_outline,
                ),
                title: Text(p.enabled ? 'Switch off' : 'Switch on'),
                onTap: () => Navigator.pop(c, 'toggle'),
              ),
              ListTile(
                key: const Key('portal_menu_delete'),
                leading: const Icon(
                  Icons.delete_outline,
                  color: FliqColors.danger,
                ),
                title: const Text(
                  'Delete',
                  style: TextStyle(color: FliqColors.danger),
                ),
                onTap: () => Navigator.pop(c, 'delete'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || choice == null) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      switch (choice) {
        case 'open':
          await goThroughPortal(context, p.code, linkKey: _keyOf(p.link));
        case 'share':
          await SharePlus.instance.share(
            ShareParams(text: '${p.title} on FLIQ: ${p.link}'),
          );
        case 'copy':
          await Clipboard.setData(ClipboardData(text: p.link));
          messenger.showSnackBar(const SnackBar(content: Text('Link copied')));
        case 'edit':
          final saved = await Navigator.of(context).push<MyPortal>(
            MaterialPageRoute(builder: (_) => NewPortalScreen(editing: p)),
          );
          if (saved != null) await _load();
        case 'toggle':
          await _api.updatePortal(p.id, {'enabled': !p.enabled});
          await _load();
        case 'delete':
          await _api.deletePortal(p.id);
          await _load();
      }
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _journeyMenu(MyJourney j) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.route_rounded),
                title: const Text('Open'),
                onTap: () => Navigator.pop(c, 'open'),
              ),
              ListTile(
                leading: const Icon(Icons.ios_share_rounded),
                title: const Text('Share link'),
                onTap: () => Navigator.pop(c, 'share'),
              ),
              ListTile(
                key: const Key('journey_menu_edit'),
                leading: const Icon(Icons.edit_outlined),
                title: const Text('Edit steps and who can follow it'),
                onTap: () => Navigator.pop(c, 'edit'),
              ),
              ListTile(
                leading: const Icon(
                  Icons.delete_outline,
                  color: FliqColors.danger,
                ),
                title: const Text(
                  'Delete',
                  style: TextStyle(color: FliqColors.danger),
                ),
                onTap: () => Navigator.pop(c, 'delete'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || choice == null) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      switch (choice) {
        case 'open':
          await Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) =>
                  JourneyScreen(code: j.code, linkKey: _keyOf(j.link)),
            ),
          );
        case 'share':
          await SharePlus.instance.share(
            ShareParams(text: '${j.title} on FLIQ: ${j.link}'),
          );
        case 'edit':
          final saved = await Navigator.of(context).push<MyJourney>(
            MaterialPageRoute(
              builder: (_) => JourneyEditorScreen(
                portals: _data?.portals ?? const [],
                editing: j,
              ),
            ),
          );
          if (saved != null) await _load();
        case 'delete':
          await _api.deleteJourney(j.id);
          await _load();
      }
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Portals & journeys'),
          actions: [
            IconButton(
              key: const Key('portals_history'),
              tooltip: 'Where I went',
              icon: const Icon(Icons.history_rounded),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const PortalHistoryScreen(),
                ),
              ),
            ),
          ],
          bottom: const TabBar(
            tabs: [
              Tab(key: Key('tab_portals'), text: 'Portals'),
              Tab(key: Key('tab_journeys'), text: 'Journeys'),
            ],
          ),
        ),
        floatingActionButton: Builder(
          builder: (c) => FloatingActionButton.extended(
            key: const Key('portals_new'),
            onPressed: () => DefaultTabController.of(c).index == 0
                ? _newPortal()
                : _newJourney(),
            icon: const Icon(Icons.add_rounded),
            label: const Text('New'),
          ),
        ),
        body: _error != null
            ? EmptyState(icon: Icons.blur_off_rounded, title: _error!)
            : d == null
            ? const Center(child: CircularProgressIndicator())
            : TabBarView(
                children: [
                  d.portals.isEmpty
                      ? const EmptyState(
                          icon: Icons.blur_circular_rounded,
                          title: 'No portals yet',
                          message:
                              'A portal is a card and a link that takes people '
                              'straight to one of your videos, your profile, a '
                              'group, a LIVE, an event, a story or a capsule.',
                        )
                      : RefreshIndicator(
                          onRefresh: _load,
                          child: ListView.separated(
                            padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
                            itemCount: d.portals.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 12),
                            itemBuilder: (_, i) => _MineTile(
                              portal: d.portals[i],
                              onTap: () => _portalMenu(d.portals[i]),
                            ),
                          ),
                        ),
                  d.journeys.isEmpty
                      ? const EmptyState(
                          icon: Icons.route_rounded,
                          title: 'No journeys yet',
                          message:
                              'A journey connects your portals in order: watch '
                              'this, then join my group, then come to my LIVE.',
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
                          itemCount: d.journeys.length,
                          separatorBuilder: (_, _) =>
                              const SizedBox(height: 12),
                          itemBuilder: (_, i) {
                            final j = d.journeys[i];
                            return ListTile(
                              key: Key('journey_${j.code}'),
                              tileColor: FliqColors.surface2,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  FliqSizes.radiusLg,
                                ),
                              ),
                              leading: const Icon(
                                Icons.route_rounded,
                                color: FliqColors.magenta,
                              ),
                              title: Text(j.title),
                              subtitle: Text(
                                '${j.steps.length} steps · ${accessLabels[j.access]} · '
                                '${j.starts} started · ${j.finishes} finished'
                                '${j.enabled ? '' : ' · off'}',
                              ),
                              onTap: () => _journeyMenu(j),
                            );
                          },
                        ),
                ],
              ),
      ),
    );
  }
}

String? _keyOf(String link) => Uri.tryParse(link)?.queryParameters['k'];

class _MineTile extends StatelessWidget {
  const _MineTile({required this.portal, required this.onTap});
  final MyPortal portal;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = portal;
    final card = PortalCardData(
      code: p.code,
      kind: p.kind,
      title: p.title,
      note: p.note,
      url: p.link,
      canOpen: p.problem == null,
      action: 'open',
      reason: p.problem,
      target: p.target,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PortalCard(
          portal: card,
          onTap: onTap,
          trailing: const Icon(
            Icons.more_vert_rounded,
            color: FliqColors.muted,
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(left: 6, top: 4),
          child: Text(
            [
              accessLabels[p.access] ?? p.access,
              '${p.opens} ${p.opens == 1 ? 'open' : 'opens'}',
              if (p.onProfile) 'on your profile',
              if (p.onVideoId != null) 'on a video',
              if (!p.enabled) 'switched off',
            ].join(' · '),
            style: const TextStyle(color: FliqColors.muted2, fontSize: 12),
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Making or editing a portal
// ---------------------------------------------------------------------------

typedef _Pick = ({String id, String title, String subtitle, String? imageUrl});

/// Make a portal: pick a kind, pick what it leads to, then say who can open
/// it and where it shows. With [kind] and [targetId] it starts at the last
/// step (e.g. "Make a portal" on a video). With [editing] it changes one.
class NewPortalScreen extends StatefulWidget {
  const NewPortalScreen({
    super.key,
    this.kind,
    this.targetId,
    this.targetTitle,
    this.editing,
    this.coming = const [],
  });

  final String? kind;
  final String? targetId;
  final String? targetTitle;
  final MyPortal? editing;
  final List<ComingKind> coming;

  @override
  State<NewPortalScreen> createState() => _NewPortalScreenState();
}

class _NewPortalScreenState extends State<NewPortalScreen> {
  late final _api = context.read<FliqApi>();
  late final String? _me = context.read<AuthState>().user?.username;
  late String? _kind = widget.editing?.kind ?? widget.kind;
  late String? _targetId = widget.editing?.targetId ?? widget.targetId;
  late final _title = TextEditingController(
    text: widget.editing?.title ?? widget.targetTitle ?? '',
  );
  late final _note = TextEditingController(text: widget.editing?.note ?? '');
  late final _invited = TextEditingController(
    text: widget.editing?.invited.map((u) => '@$u').join(', ') ?? '',
  );
  late String _access = widget.editing?.access ?? 'everyone';
  late bool _onProfile = widget.editing?.onProfile ?? false;
  late String? _onVideoId = widget.editing?.onVideoId;
  String? _onVideoTitle;
  List<_Pick>? _picks;
  String? _pickError;
  bool _saving = false;
  final _username = TextEditingController();

  bool get _editing => widget.editing != null;

  @override
  void initState() {
    super.initState();
    if (_kind != null && _targetId == null) _loadPicks();
  }

  @override
  void dispose() {
    _title.dispose();
    _note.dispose();
    _invited.dispose();
    _username.dispose();
    super.dispose();
  }

  Future<void> _loadPicks() async {
    setState(() => (_picks = null, _pickError = null));
    try {
      final me = _me ?? '';
      final List<_Pick> picks = switch (_kind) {
        'video' || 'interactive' => [
          for (final v in await _api.profileVideos(me))
            (
              id: v.id,
              title: v.caption.isEmpty ? 'Video' : v.caption,
              subtitle: _kind == 'interactive'
                  ? 'Pick one of your interactive stories'
                  : 'Your video',
              imageUrl: v.thumbnailUrl,
            ),
        ],
        'chat' => [
          for (final c in await _api.conversations())
            if (c.isGroup && !c.isChannel)
              (
                id: c.id,
                title: c.title,
                subtitle: 'Group chat (you need to run it)',
                imageUrl: c.avatarUrl,
              ),
        ],
        'community' => [
          for (final c in await _api.conversations())
            if (c.isChannel)
              (
                id: c.id,
                title: c.title,
                subtitle: 'Community',
                imageUrl: c.avatarUrl,
              ),
        ],
        'live' => [
          for (final r in await _api.liveRooms())
            (
              id: r.id,
              title: r.title,
              subtitle: 'LIVE now · @${r.host.username}',
              imageUrl: r.host.avatarUrl,
            ),
        ],
        'event' => [
          for (final r in await _scheduled())
            (
              id: r.id,
              title: r.title,
              subtitle: 'Scheduled · @${r.host.username}',
              imageUrl: r.host.avatarUrl,
            ),
        ],
        'world' => [
          for (final r in await _api.realmMine())
            if (r.status == 'published' && r.isOwner)
              (
                id: r.code,
                title: r.title,
                subtitle: 'Your world',
                imageUrl: null,
              ),
        ],
        'capsule' => [
          for (final c in await _api.capsules('mine'))
            (
              id: c.id,
              title: c.title,
              subtitle: 'Your time capsule',
              imageUrl: null,
            ),
        ],
        _ => const [],
      };
      if (mounted) setState(() => _picks = picks);
    } on ApiException catch (e) {
      if (mounted) setState(() => _pickError = e.message);
    }
  }

  Future<List<LiveRoom>> _scheduled() async {
    final data = await _api.client.get('/live', query: {'status': 'scheduled'});
    return [
      for (final s in (data['streams'] as List?) ?? const [])
        if (s is Map) LiveRoom.fromJson(s.cast<String, dynamic>()),
    ];
  }

  Future<void> _pickProfile(String username) async {
    final name = username.trim().replaceFirst('@', '');
    if (name.isEmpty) return;
    try {
      final p = await _api.profile(name);
      setState(() {
        _targetId = p.user.id;
        if (_title.text.isEmpty) _title.text = p.user.displayName;
      });
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  Future<void> _pickVideoToShowOn() async {
    final me = _me;
    if (me == null) return;
    final videos = await _api.profileVideos(me);
    if (!mounted) return;
    final picked = await showModalBottomSheet<(String, String)?>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: const Text("Don't show it on a video"),
              onTap: () => Navigator.pop(c, ('', '')),
            ),
            for (final v in videos)
              ListTile(
                key: Key('show_on_${v.id}'),
                leading: v.thumbnailUrl != null
                    ? Image.network(
                        v.thumbnailUrl!,
                        width: 40,
                        height: 56,
                        fit: BoxFit.cover,
                      )
                    : const Icon(Icons.play_circle_outline),
                title: Text(
                  v.caption.isEmpty ? 'Video' : v.caption,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () => Navigator.pop(c, (v.id, v.caption)),
              ),
          ],
        ),
      ),
    );
    if (picked == null) return;
    setState(() {
      _onVideoId = picked.$1.isEmpty ? null : picked.$1;
      _onVideoTitle = picked.$2.isEmpty ? 'a video' : picked.$2;
    });
  }

  List<String> get _invitedNames => [
    for (final n in _invited.text.split(RegExp(r'[\s,]+')))
      if (n.replaceFirst('@', '').trim().isNotEmpty)
        n.replaceFirst('@', '').trim(),
  ];

  Future<void> _save() async {
    if (_access == 'invited' && _invitedNames.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Add at least one @username to invite.')),
      );
      return;
    }
    setState(() => _saving = true);
    final body = <String, Object?>{
      if (_title.text.trim().isNotEmpty) 'title': _title.text.trim(),
      'note': _note.text.trim().isEmpty ? null : _note.text.trim(),
      'access': _access,
      'invited': _access == 'invited' ? _invitedNames : <String>[],
      'onProfile': _onProfile,
      'onVideoId': _onVideoId,
    };
    try {
      final saved = _editing
          ? await _api.updatePortal(widget.editing!.id, body)
          : await _api.createPortal({
              'kind': _kind,
              'targetId': _targetId,
              ...body,
            });
      if (mounted) Navigator.of(context).pop(saved);
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
    if (mounted) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    final Widget body;
    final String title;
    if (_kind == null) {
      title = 'New portal';
      body = _kinds();
    } else if (_targetId == null) {
      title = 'Where does it lead?';
      body = _targets();
    } else {
      title = _editing ? 'Edit portal' : 'New portal';
      body = _settings();
    }
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: body,
    );
  }

  Widget _kinds() {
    const order = [
      'video',
      'profile',
      'chat',
      'community',
      'live',
      'event',
      'interactive',
      'capsule',
      'world',
    ];
    final coming = widget.coming;
    return GridView.count(
      padding: const EdgeInsets.all(FliqSizes.pad),
      crossAxisCount: 2,
      mainAxisSpacing: 12,
      crossAxisSpacing: 12,
      childAspectRatio: 1.6,
      children: [
        for (final k in order)
          _KindTile(
            kind: k,
            onTap: () {
              setState(() => _kind = k);
              if (k == 'profile') return;
              _loadPicks();
            },
          ),
        for (final c in coming)
          _KindTile(kind: c.kind, comingWith: c.arrivesWith, onTap: null),
      ],
    );
  }

  Widget _targets() {
    if (_kind == 'profile') {
      return ListView(
        padding: const EdgeInsets.all(FliqSizes.pad),
        children: [
          ListTile(
            key: const Key('pick_my_profile'),
            leading: const Icon(Icons.person_rounded),
            title: const Text('My profile'),
            onTap: () => _pickProfile(_me ?? ''),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('pick_username'),
            controller: _username,
            decoration: const InputDecoration(
              labelText: "Someone else's profile",
              hintText: '@username',
            ),
            onSubmitted: _pickProfile,
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: () => _pickProfile(_username.text),
            child: const Text('Use this profile'),
          ),
        ],
      );
    }
    final picks = _picks;
    if (_pickError != null) {
      return EmptyState(icon: Icons.error_outline, title: _pickError!);
    }
    if (picks == null) return const Center(child: CircularProgressIndicator());
    if (picks.isEmpty) {
      return EmptyState(
        icon: PortalKind.of(_kind!).icon,
        title: switch (_kind) {
          'chat' => 'No group chats you run',
          'community' => 'No communities yet',
          'live' => 'Nobody is LIVE right now',
          'event' => 'No scheduled LIVEs',
          'capsule' => 'No time capsules yet',
          'world' => 'No published worlds yet',
          _ => 'Nothing to pick yet',
        },
        message: _kind == 'event'
            ? 'Schedule a LIVE with a start time and it shows here.'
            : null,
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.all(FliqSizes.pad),
      itemCount: picks.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (_, i) => ListTile(
        key: Key('pick_${picks[i].id}'),
        tileColor: FliqColors.surface2,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(FliqSizes.radius),
        ),
        leading: picks[i].imageUrl != null
            ? ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.network(
                  picks[i].imageUrl!,
                  width: 44,
                  height: 44,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => Icon(PortalKind.of(_kind!).icon),
                ),
              )
            : Icon(PortalKind.of(_kind!).icon),
        title: Text(
          picks[i].title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(picks[i].subtitle),
        onTap: () => setState(() {
          _targetId = picks[i].id;
          if (_title.text.isEmpty) _title.text = picks[i].title;
        }),
      ),
    );
  }

  Widget _settings() {
    final kind = PortalKind.of(_kind!);
    return ListView(
      padding: const EdgeInsets.all(FliqSizes.pad),
      children: [
        Row(
          children: [
            Icon(kind.icon, color: kind.color),
            const SizedBox(width: 8),
            Text(
              'Portal to ${RegExp(r'^[aeiou]').hasMatch(kind.label.toLowerCase()) ? 'an' : 'a'} ${kind.label.toLowerCase()}',
              style: const TextStyle(color: FliqColors.muted),
            ),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('portal_title'),
          controller: _title,
          maxLength: 80,
          decoration: const InputDecoration(labelText: 'Title on the card'),
        ),
        TextField(
          key: const Key('portal_note'),
          controller: _note,
          maxLength: 160,
          decoration: const InputDecoration(
            labelText: 'A line for people opening it (optional)',
            hintText: 'Watch this before Friday’s LIVE',
          ),
        ),
        const SizedBox(height: 8),
        const Text(
          'Who can open it',
          style: TextStyle(fontWeight: FontWeight.w600),
        ),
        RadioGroup<String>(
          groupValue: _access,
          onChanged: (v) => setState(() => _access = v ?? _access),
          child: Column(
            children: [
              for (final e in accessLabels.entries)
                RadioListTile<String>(
                  key: Key('access_${e.key}'),
                  value: e.key,
                  title: Text(e.value),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                ),
            ],
          ),
        ),
        if (_access == 'invited')
          TextField(
            key: const Key('portal_invited'),
            controller: _invited,
            decoration: const InputDecoration(
              labelText: 'Invite',
              hintText: '@maya, @noah',
              helperText:
                  "They'll get a notification. Nobody else can see it exists.",
            ),
          ),
        if (_access == 'link')
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text(
              'Only people with the full link can open it. You can make a new link later to stop the old one.',
              style: TextStyle(color: FliqColors.muted, fontSize: 12),
            ),
          ),
        const SizedBox(height: 8),
        const Text(
          'It never opens more than what it leads to allows: a followers-only video stays followers-only.',
          style: TextStyle(color: FliqColors.muted2, fontSize: 12),
        ),
        const Divider(height: 28),
        SwitchListTile(
          key: const Key('portal_on_profile'),
          contentPadding: EdgeInsets.zero,
          title: const Text('Show on my profile'),
          value: _onProfile,
          onChanged: (v) => setState(() => _onProfile = v),
        ),
        ListTile(
          key: const Key('portal_on_video'),
          contentPadding: EdgeInsets.zero,
          title: const Text('Show as a card on one of my videos'),
          subtitle: Text(
            _onVideoId == null
                ? 'Off'
                : 'On ${_onVideoTitle == null || _onVideoTitle!.isEmpty ? 'a video' : '“$_onVideoTitle”'}',
          ),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: _pickVideoToShowOn,
        ),
        const SizedBox(height: 20),
        GradientButton(
          key: const Key('portal_save'),
          label: _editing ? 'Save' : 'Make portal',
          loading: _saving,
          onPressed: _save,
        ),
      ],
    );
  }
}

class _KindTile extends StatelessWidget {
  const _KindTile({required this.kind, required this.onTap, this.comingWith});
  final String kind;
  final VoidCallback? onTap;
  final String? comingWith;

  @override
  Widget build(BuildContext context) {
    final k = PortalKind.of(kind);
    return Opacity(
      opacity: onTap == null ? 0.45 : 1,
      child: Material(
        color: FliqColors.surface2,
        borderRadius: BorderRadius.circular(FliqSizes.radiusLg),
        child: InkWell(
          key: Key('kind_$kind'),
          borderRadius: BorderRadius.circular(FliqSizes.radiusLg),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Icon(k.icon, color: k.color),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      k.label,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    if (comingWith != null)
                      Text(
                        'Arrives with $comingWith',
                        style: const TextStyle(
                          color: FliqColors.muted,
                          fontSize: 11,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
