import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/data/fliq_api.dart';
import '../../core/data/proof_api.dart';
import '../../core/models/proof.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import '../feed/format.dart';
import 'proof_widgets.dart';

/// FLIQ PROOF: your credentials, requests to vouch, who you've worked with,
/// and the links you've shared. You decide who sees each one.
class ProofScreen extends StatefulWidget {
  const ProofScreen({super.key, this.initialTab = 0});
  final int initialTab;

  @override
  State<ProofScreen> createState() => _ProofScreenState();
}

class _ProofScreenState extends State<ProofScreen> {
  ProofOverview? _data;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  FliqApi get _api => context.read<FliqApi>();

  Future<void> _load() async {
    try {
      final d = await _api.proofOverview();
      if (mounted) {
        setState(() {
          _data = d;
          _error = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _say(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _run(Future<void> Function() job, String done) async {
    try {
      await job();
      _say(done);
      await _load();
    } on ApiException catch (e) {
      _say(e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    final asks = d?.askedOfMe.length ?? 0;
    return DefaultTabController(
      length: 4,
      initialIndex: widget.initialTab,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Credentials'),
          actions: [
            IconButton(
              key: const Key('proof_privacy'),
              tooltip: 'Privacy',
              icon: const Icon(Icons.lock_outline),
              onPressed: d == null ? null : () => _privacy(d.settings),
            ),
          ],
          bottom: TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              const Tab(text: 'Mine'),
              Tab(text: asks > 0 ? 'Requests · $asks' : 'Requests'),
              const Tab(text: 'Worked with'),
              const Tab(text: 'Links'),
            ],
          ),
        ),
        floatingActionButton: d == null
            ? null
            : FloatingActionButton.extended(
                key: const Key('proof_add_skill'),
                onPressed: () => _addSkill(d),
                icon: const Icon(Icons.add),
                label: const Text('Add a skill'),
              ),
        body: _error != null
            ? EmptyState(
                icon: Icons.error_outline,
                title: "Couldn't load your credentials",
                message: _error,
                actionLabel: 'Try again',
                onAction: _load,
              )
            : d == null
            ? const SkeletonList()
            : TabBarView(
                children: [_mine(d), _requests(d), _workedWith(d), _links(d)],
              ),
      ),
    );
  }

  // ---- Mine ----------------------------------------------------------------

  Widget _mine(ProofOverview d) {
    if (d.credentials.isEmpty) {
      return RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          children: const [
            SizedBox(height: 100),
            EmptyState(
              icon: Icons.workspace_premium_outlined,
              title: 'No credentials yet',
              message:
                  'Post videos, finish projects with others, or add a skill '
                  'for people you worked with to vouch for.',
            ),
          ],
        ),
      );
    }
    final groups = {
      'skill': 'Skills',
      'project': 'Projects',
      'achievement': 'Achievements',
    };
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
        children: [
          const Text(
            'Each credential is a fact anyone can check with its code. '
            'There are no scores.',
            style: TextStyle(color: FliqColors.muted, fontSize: 12),
          ),
          for (final g in groups.entries)
            if (d.credentials.any((c) => c.kind == g.key)) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(0, 18, 0, 8),
                child: Text(
                  g.value.toUpperCase(),
                  style: const TextStyle(
                    color: FliqColors.muted,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.4,
                  ),
                ),
              ),
              for (final c in d.credentials.where((c) => c.kind == g.key))
                CredentialCard(
                  credential: c,
                  showVisibility: true,
                  onTap: () => _details(c),
                ),
            ],
        ],
      ),
    );
  }

  Future<void> _details(Credential c) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: FliqColors.surface,
      builder: (sheet) => _CredentialSheet(
        credential: c,
        onVisibility: (v) => _run(
          () => _api.setCredentialVisibility(c.id, v),
          'Now visible to: ${proofVisibilityLabel[v]}',
        ),
        onDelete: () =>
            _run(() => _api.deleteCredential(c.id), 'Skill removed'),
      ),
    );
  }

  // ---- Add a skill --------------------------------------------------------

  Future<void> _addSkill(ProofOverview d) async {
    final result = await showModalBottomSheet<(String, String, List<String>)>(
      context: context,
      isScrollControlled: true,
      backgroundColor: FliqColors.surface,
      builder: (_) => _AddSkillSheet(overview: d),
    );
    if (result == null) return;
    await _run(
      () =>
          _api.askForSkill(title: result.$1, detail: result.$2, ask: result.$3),
      'Asked ${result.$3.length} ${result.$3.length == 1 ? 'person' : 'people'} to vouch',
    );
  }

  // ---- Requests ---------------------------------------------------------------

  Widget _requests(ProofOverview d) {
    if (d.askedOfMe.isEmpty) {
      return const EmptyState(
        icon: Icons.how_to_reg_outlined,
        title: 'No requests',
        message:
            'When someone you made something with asks you to vouch for a '
            'skill, it shows here.',
      );
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        for (final r in d.askedOfMe)
          Container(
            key: Key('vouch_request_${r.credentialId}'),
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: FliqColors.surface2,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: FliqColors.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Avatar(
                      url: r.holder.avatarUrl,
                      name: r.holder.displayName,
                      size: 32,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        '@${r.holder.username} asks you to vouch',
                        style: const TextStyle(color: FliqColors.muted),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  r.title,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (r.detail != null)
                  Text(
                    r.detail!,
                    style: const TextStyle(
                      color: FliqColors.muted,
                      fontSize: 12,
                    ),
                  ),
                const SizedBox(height: 6),
                const Text(
                  'Only vouch if you have seen them do it.',
                  style: TextStyle(color: FliqColors.muted2, fontSize: 11),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        key: Key('decline_${r.credentialId}'),
                        onPressed: () => _run(
                          () => _api.declineVouch(r.credentialId),
                          'Declined',
                        ),
                        child: const Text('Not this time'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton(
                        key: Key('vouch_${r.credentialId}'),
                        onPressed: () => _vouch(r),
                        child: const Text('Vouch'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
      ],
    );
  }

  Future<void> _vouch(VouchRequest r) async {
    final note = TextEditingController();
    final go = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text('Vouch for "${r.title}"?'),
        content: TextField(
          key: const Key('vouch_note'),
          controller: note,
          maxLength: 300,
          decoration: const InputDecoration(
            hintText: 'What did you see them do? (optional)',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            key: const Key('vouch_confirm'),
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Vouch'),
          ),
        ],
      ),
    );
    if (go != true) return;
    try {
      final status = await _api.vouchFor(
        r.credentialId,
        note: note.text.trim(),
      );
      _say(switch (status) {
        'active' => 'Thanks! Their skill is now verified.',
        'flagged' => 'Thanks. The FLIQ team will check it before it counts.',
        _ => 'Thanks for vouching.',
      });
      await _load();
    } on ApiException catch (e) {
      _say(e.message);
    }
  }

  // ---- Worked with ----------------------------------------------------------------

  Widget _workedWith(ProofOverview d) {
    if (d.collaborators.isEmpty) {
      return const EmptyState(
        icon: Icons.groups_2_outlined,
        title: 'No collaborations yet',
        message:
            'People you make a CO-CREATE project with, or credit on a video, '
            'show here. Only they can vouch for your skills.',
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
      children: [
        Text(
          'Who can see this: ${proofVisibilityLabel[d.settings.collabVisibility]}',
          style: const TextStyle(color: FliqColors.muted, fontSize: 12),
        ),
        const SizedBox(height: 8),
        for (final p in d.collaborators) CollaboratorTile(person: p),
      ],
    );
  }

  // ---- Links ----------------------------------------------------------------------

  Widget _links(ProofOverview d) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
      children: [
        const Text(
          'A link shows only what you pick, to anyone you send it to. '
          'Turn it off any time.',
          style: TextStyle(color: FliqColors.muted, fontSize: 12),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          key: const Key('proof_new_link'),
          onPressed: () => _newLink(d),
          icon: const Icon(Icons.link_rounded),
          label: const Text('New share link'),
        ),
        const SizedBox(height: 12),
        for (final s in d.shares)
          ListTile(
            key: Key('share_${s.id}'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.link_rounded, color: FliqColors.cyan),
            title: Text(s.label ?? 'Share link'),
            subtitle: Text(
              [
                '${s.credentialIds.length} credential${s.credentialIds.length == 1 ? '' : 's'}',
                if (s.includeCollabs) 'collaborations',
                '${s.views} view${s.views == 1 ? '' : 's'}',
                s.expired
                    ? 'expired'
                    : s.expiresAt == null
                    ? 'no end date'
                    : 'until ${proofDay(s.expiresAt!)}',
              ].join(' · '),
              style: const TextStyle(color: FliqColors.muted2, fontSize: 12),
            ),
            trailing: PopupMenuButton<String>(
              onSelected: (v) {
                if (v == 'copy') {
                  copyText(context, proofShareUrl(s.token), 'Link copied');
                } else if (v == 'send') {
                  SharePlus.instance.share(
                    ShareParams(text: proofShareUrl(s.token)),
                  );
                } else {
                  _run(() => _api.stopProofShare(s.id), 'Link turned off');
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'copy', child: Text('Copy link')),
                PopupMenuItem(value: 'send', child: Text('Send')),
                PopupMenuItem(value: 'stop', child: Text('Turn off')),
              ],
            ),
          ),
      ],
    );
  }

  Future<void> _newLink(ProofOverview d) async {
    final active = d.credentials.where((c) => c.isActive).toList();
    final made = await showModalBottomSheet<ProofShareLink>(
      context: context,
      isScrollControlled: true,
      backgroundColor: FliqColors.surface,
      builder: (_) => _ShareSheet(credentials: active, api: _api),
    );
    if (made == null) return;
    await _load();
    if (mounted) {
      await SharePlus.instance.share(
        ShareParams(text: proofShareUrl(made.token)),
      );
    }
  }

  // ---- Privacy --------------------------------------------------------------------

  Future<void> _privacy(ProofSettings s) async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: FliqColors.surface,
      builder: (_) => _PrivacySheet(
        settings: s,
        onSave: (show, collabs) => _run(
          () => _api.saveProofSettings(
            showOnProfile: show,
            collabVisibility: collabs,
          ),
          'Privacy saved',
        ),
      ),
    );
  }
}

class _CredentialSheet extends StatefulWidget {
  const _CredentialSheet({
    required this.credential,
    required this.onVisibility,
    required this.onDelete,
  });
  final Credential credential;
  final Future<void> Function(String) onVisibility;
  final Future<void> Function() onDelete;

  @override
  State<_CredentialSheet> createState() => _CredentialSheetState();
}

class _CredentialSheetState extends State<_CredentialSheet> {
  late String _visibility = widget.credential.visibility ?? 'private';

  @override
  Widget build(BuildContext context) {
    final c = widget.credential;
    final waiting = c.asked.where((a) => a.status == 'waiting').toList();
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(proofKindIcon(c.kind), color: FliqColors.cyan),
                const SizedBox(width: 8),
                Text(
                  (proofKindLabel[c.kind] ?? c.kind).toUpperCase(),
                  style: const TextStyle(
                    color: FliqColors.cyan,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.4,
                  ),
                ),
                const Spacer(),
                ProofStatusChip(credential: c),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              c.title,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
            ),
            if (c.detail != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  c.detail!,
                  style: const TextStyle(color: FliqColors.muted),
                ),
              ),
            const SizedBox(height: 8),
            Text(
              [
                proofIssuerLabel[c.issuer] ?? c.issuer,
                if (c.issuedAt != null) 'issued ${proofDay(c.issuedAt!)}',
                if (c.expiresAt != null) 'expires ${proofDay(c.expiresAt!)}',
              ].join(' · '),
              style: const TextStyle(color: FliqColors.muted2, fontSize: 12),
            ),
            if (c.revokedReason != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'Revoked: ${c.revokedReason}',
                  style: const TextStyle(
                    color: FliqColors.danger,
                    fontSize: 12,
                  ),
                ),
              ),
            if (c.vouchedBy.isNotEmpty) ...[
              const SizedBox(height: 14),
              const Text(
                'Vouched for by',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              for (final v in c.vouchedBy)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  leading: Avatar(
                    url: v.user.avatarUrl,
                    name: v.user.displayName,
                    size: 30,
                  ),
                  title: Text('@${v.user.username}'),
                  subtitle: v.note == null ? null : Text('"${v.note}"'),
                ),
            ],
            if (c.isSkill && waiting.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'Waiting for ${waiting.map((a) => '@${a.user?.username ?? '?'}').join(', ')}',
                  style: const TextStyle(color: FliqColors.muted, fontSize: 12),
                ),
              ),
            const SizedBox(height: 16),
            const Text(
              'Who can see it',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            SegmentedButton<String>(
              key: const Key('credential_visibility'),
              segments: [
                for (final v in proofVisibility)
                  ButtonSegment(
                    value: v,
                    label: Text(proofVisibilityLabel[v]!),
                  ),
              ],
              selected: {_visibility},
              onSelectionChanged: (s) {
                setState(() => _visibility = s.first);
                widget.onVisibility(s.first);
              },
            ),
            if (c.isActive) ...[
              const SizedBox(height: 16),
              Text(
                'Check code: ${c.code}',
                style: const TextStyle(
                  color: FliqColors.muted,
                  fontSize: 12,
                  letterSpacing: 1,
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      key: const Key('credential_copy'),
                      onPressed: () => copyText(
                        context,
                        proofCheckUrl(c.code),
                        'Check link copied',
                      ),
                      icon: const Icon(Icons.copy_rounded, size: 18),
                      label: const Text('Copy check link'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      key: const Key('credential_share'),
                      onPressed: () => shareCredential(context, c),
                      icon: const Icon(Icons.ios_share_rounded, size: 18),
                      label: const Text('Send'),
                    ),
                  ),
                ],
              ),
            ],
            if (c.isSkill) ...[
              const SizedBox(height: 12),
              TextButton.icon(
                key: const Key('credential_delete'),
                onPressed: () async {
                  Navigator.of(context).pop();
                  await widget.onDelete();
                },
                icon: const Icon(
                  Icons.delete_outline,
                  color: FliqColors.danger,
                ),
                label: const Text(
                  'Remove this skill',
                  style: TextStyle(color: FliqColors.danger),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _AddSkillSheet extends StatefulWidget {
  const _AddSkillSheet({required this.overview});
  final ProofOverview overview;

  @override
  State<_AddSkillSheet> createState() => _AddSkillSheetState();
}

class _AddSkillSheetState extends State<_AddSkillSheet> {
  final _title = TextEditingController();
  final _detail = TextEditingController();
  final _picked = <String>{};

  @override
  Widget build(BuildContext context) {
    final people = widget.overview.collaborators;
    final ready = _title.text.trim().length >= 2 && _picked.isNotEmpty;
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Add a skill',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 4),
              Text(
                'It becomes verified when ${widget.overview.vouchesNeeded} '
                'people you have made something with vouch for it.',
                style: const TextStyle(color: FliqColors.muted, fontSize: 12),
              ),
              const SizedBox(height: 14),
              TextField(
                key: const Key('skill_title'),
                controller: _title,
                maxLength: 60,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Skill',
                  hintText: 'e.g. Video editing',
                ),
              ),
              TextField(
                key: const Key('skill_detail'),
                controller: _detail,
                maxLength: 500,
                decoration: const InputDecoration(
                  labelText: 'Details (optional)',
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Who to ask (up to 5)',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              if (people.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    'Only people you have worked with can vouch. Make a '
                    'CO-CREATE project together, or credit each other on a '
                    'video, first.',
                    style: TextStyle(color: FliqColors.muted),
                  ),
                ),
              for (final p in people)
                CheckboxListTile(
                  key: Key('ask_${p.user.username}'),
                  contentPadding: EdgeInsets.zero,
                  value: _picked.contains(p.user.username),
                  onChanged: (on) => setState(() {
                    if (on == true && _picked.length < 5) {
                      _picked.add(p.user.username);
                    } else {
                      _picked.remove(p.user.username);
                    }
                  }),
                  secondary: Avatar(
                    url: p.user.avatarUrl,
                    name: p.user.displayName,
                    size: 34,
                  ),
                  title: Text('@${p.user.username}'),
                  subtitle: Text(
                    p.summary,
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  key: const Key('skill_send'),
                  onPressed: ready
                      ? () => Navigator.of(context).pop((
                          _title.text.trim(),
                          _detail.text.trim(),
                          _picked.toList(),
                        ))
                      : null,
                  child: const Text('Ask them to vouch'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ShareSheet extends StatefulWidget {
  const _ShareSheet({required this.credentials, required this.api});
  final List<Credential> credentials;
  final FliqApi api;

  @override
  State<_ShareSheet> createState() => _ShareSheetState();
}

class _ShareSheetState extends State<_ShareSheet> {
  final _picked = <String>{};
  final _label = TextEditingController();
  bool _collabs = false;
  int? _days = 30;
  bool _busy = false;

  Future<void> _make() async {
    setState(() => _busy = true);
    try {
      final s = await widget.api.makeProofShare(
        credentialIds: _picked.toList(),
        includeCollabs: _collabs,
        label: _label.text.trim(),
        expiresInDays: _days,
      );
      if (mounted) Navigator.of(context).pop(s);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final ready = (_picked.isNotEmpty || _collabs) && !_busy;
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'New share link',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 10),
              TextField(
                key: const Key('share_label'),
                controller: _label,
                maxLength: 60,
                decoration: const InputDecoration(
                  labelText: 'Name (only you see it)',
                  hintText: 'e.g. For the studio job',
                ),
              ),
              if (widget.credentials.isEmpty)
                const Text(
                  'You have no verified credentials to share yet.',
                  style: TextStyle(color: FliqColors.muted),
                ),
              for (final c in widget.credentials)
                CheckboxListTile(
                  key: Key('pick_${c.id}'),
                  contentPadding: EdgeInsets.zero,
                  value: _picked.contains(c.id),
                  onChanged: (on) => setState(
                    () => on == true ? _picked.add(c.id) : _picked.remove(c.id),
                  ),
                  title: Text(c.title),
                  subtitle: Text(proofKindLabel[c.kind] ?? c.kind),
                ),
              SwitchListTile(
                key: const Key('share_collabs'),
                contentPadding: EdgeInsets.zero,
                value: _collabs,
                onChanged: (v) => setState(() => _collabs = v),
                title: const Text('Include who I have worked with'),
              ),
              const SizedBox(height: 4),
              const Text('Link works for'),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                children: [
                  for (final o in [
                    (7, '7 days'),
                    (30, '30 days'),
                    (90, '90 days'),
                    (null, 'No end date'),
                  ])
                    ChoiceChip(
                      label: Text(o.$2),
                      selected: _days == o.$1,
                      onSelected: (_) => setState(() => _days = o.$1),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  key: const Key('share_make'),
                  onPressed: ready ? _make : null,
                  child: const Text('Make link'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PrivacySheet extends StatefulWidget {
  const _PrivacySheet({required this.settings, required this.onSave});
  final ProofSettings settings;
  final Future<void> Function(bool, String) onSave;

  @override
  State<_PrivacySheet> createState() => _PrivacySheetState();
}

class _PrivacySheetState extends State<_PrivacySheet> {
  late bool _show = widget.settings.showOnProfile;
  late String _collabs = widget.settings.collabVisibility;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Privacy',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
            ),
            SwitchListTile(
              key: const Key('privacy_show'),
              contentPadding: EdgeInsets.zero,
              value: _show,
              onChanged: (v) => setState(() => _show = v),
              title: const Text('Show credentials on my profile'),
              subtitle: const Text(
                'Only the ones you set to Everyone or Followers',
              ),
            ),
            const SizedBox(height: 8),
            const Text('Who can see who I have worked with'),
            const SizedBox(height: 8),
            SegmentedButton<String>(
              key: const Key('privacy_collabs'),
              segments: [
                for (final v in proofVisibility)
                  ButtonSegment(
                    value: v,
                    label: Text(proofVisibilityLabel[v]!),
                  ),
              ],
              selected: {_collabs},
              onSelectionChanged: (s) => setState(() => _collabs = s.first),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                key: const Key('privacy_save'),
                onPressed: () {
                  Navigator.of(context).pop();
                  widget.onSave(_show, _collabs);
                },
                child: const Text('Save'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
