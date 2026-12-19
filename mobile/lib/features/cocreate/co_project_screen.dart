import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/cocreate_api.dart';
import '../../core/data/fliq_api.dart';
import '../../core/models/cocreate.dart';
import '../../core/models/dna.dart' show creditRoles, creditRoleLabel;
import '../../core/networking/api_exception.dart';
import '../../core/realtime/live_updates.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import '../create/camera_screen.dart';
import '../create/create_tools.dart';
import '../create/draft_json.dart';
import '../create/editor_screen.dart';
import '../dna/lineage_screen.dart';
import 'co_editor_bar.dart';
import 'co_projects_screen.dart' show askText;
import 'co_session.dart';

/// One shared project: open the edit, the people in it (roles and gift
/// shares), comments, suggestions and its version history.
class CoProjectScreen extends StatefulWidget {
  const CoProjectScreen({super.key, required this.projectId});
  final String projectId;

  @override
  State<CoProjectScreen> createState() => _CoProjectScreenState();
}

class _CoProjectScreenState extends State<CoProjectScreen> {
  CoProject? _p;
  String? _error;
  String? _busy;
  List<CoComment> _comments = const [];
  List<CoSuggestion> _suggestions = const [];
  List<CoVersion> _versions = const [];
  StreamSubscription<LiveSignal>? _signals;

  FliqApi get _api => context.read<FliqApi>();
  String get _id => widget.projectId;

  @override
  void initState() {
    super.initState();
    _load();
    _signals = context.read<LiveUpdates?>()?.signals.listen((s) {
      if (s.event == 'project' && s.payload['projectId'] == _id) _load();
    });
  }

  @override
  void dispose() {
    _signals?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final p = await _api.coProject(_id);
      final active = !p.me.invited;
      final more = active
          ? await Future.wait([
              _api.coComments(_id),
              _api.coSuggestions(_id),
              _api.coVersions(_id),
            ])
          : null;
      if (!mounted) return;
      setState(() {
        _p = p;
        _error = null;
        if (more != null) {
          _comments = more[0] as List<CoComment>;
          _suggestions = more[1] as List<CoSuggestion>;
          _versions = more[2] as List<CoVersion>;
        }
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _say(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  /// Runs [action], shows its error, then reloads.
  Future<void> _do(Future<void> Function() action, {String? done}) async {
    try {
      await action();
      if (done != null && mounted) _say(done);
    } on ApiException catch (e) {
      if (mounted) _say(e.message);
    }
    await _load();
  }

  // ---- The edit ----

  Future<void> _openEdit() async {
    final api = _api;
    final tools = mediaToolsOf(context);
    final live = context.read<LiveUpdates?>();
    final nav = Navigator.of(context);
    try {
      final fresh = await api.coProject(_id);
      final session = CoSession(
        api: api,
        project: fresh,
        media: CoMedia(upload: api.uploadCoMedia, tools: tools),
        live: live,
      );
      if (!fresh.hasEdit) {
        if (!fresh.me.canEdit) {
          _say('Nothing to see yet. You\'ll be told when the edit starts.');
          return;
        }
        await nav.push<String>(
          MaterialPageRoute(builder: (_) => CameraScreen(coSession: session)),
        );
      } else {
        setState(() => _busy = 'Getting the clips');
        final local = await session.localDraft();
        if (!mounted) return;
        setState(() => _busy = null);
        await nav.push<String>(
          MaterialPageRoute(
            builder: (_) =>
                EditorScreen(draft: draftFromJson(local), session: session),
          ),
        );
      }
    } on ApiException catch (e) {
      if (mounted) _say(e.message);
    } catch (_) {
      if (mounted) _say("Couldn't get the project's clips. Try again.");
    } finally {
      if (mounted) setState(() => _busy = null);
    }
    await _load();
  }

  Future<void> _openVideo(String id) async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => LineageScreen(videoId: id)));
  }

  // ---- Menu ----

  Future<void> _menu(String action) async {
    final p = _p!;
    switch (action) {
      case 'rename':
        final t = await askText(
          context,
          title: 'Rename project',
          hint: 'Project name',
          action: 'Save',
          key: 'co_rename',
          initial: p.title,
        );
        if (t != null && t.isNotEmpty) {
          await _do(() => _api.renameCoProject(_id, t));
        }
      case 'delete':
        if (await _confirm('Delete this project for everyone?', 'Delete')) {
          if (!mounted) return;
          final nav = Navigator.of(context);
          await _do(() => _api.deleteCoProject(_id));
          nav.pop();
        }
      case 'leave':
        if (await _confirm('Leave this project?', 'Leave')) {
          if (!mounted) return;
          final nav = Navigator.of(context);
          await _do(() => _api.leaveCoProject(_id));
          nav.pop();
        }
    }
  }

  Future<bool> _confirm(String q, String yes) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(q),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const Key('co_confirm'),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(yes),
            ),
          ],
        ),
      ) ??
      false;

  @override
  Widget build(BuildContext context) {
    final p = _p;
    if (p == null) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(
          child: _error == null
              ? const CircularProgressIndicator()
              : Text(_error!),
        ),
      );
    }
    if (p.me.invited) return _invite(p);
    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          title: Text(p.title, key: const Key('co_title')),
          actions: [
            PopupMenuButton<String>(
              key: const Key('co_menu'),
              onSelected: _menu,
              itemBuilder: (_) => [
                if (p.me.isOwner) ...[
                  const PopupMenuItem(value: 'rename', child: Text('Rename')),
                  const PopupMenuItem(
                    value: 'delete',
                    child: Text('Delete project'),
                  ),
                ] else
                  const PopupMenuItem(
                    value: 'leave',
                    child: Text('Leave project'),
                  ),
              ],
            ),
          ],
          bottom: TabBar(
            isScrollable: true,
            tabs: [
              const Tab(key: Key('co_tab_people'), text: 'People'),
              Tab(
                key: const Key('co_tab_comments'),
                text: p.openComments > 0
                    ? 'Comments (${p.openComments})'
                    : 'Comments',
              ),
              Tab(
                key: const Key('co_tab_suggestions'),
                text: p.pendingSuggestions > 0
                    ? 'Suggestions (${p.pendingSuggestions})'
                    : 'Suggestions',
              ),
              const Tab(key: Key('co_tab_history'), text: 'History'),
            ],
          ),
        ),
        body: Column(
          children: [
            _header(p),
            Expanded(
              child: TabBarView(
                children: [
                  _people(p),
                  _commentsTab(p),
                  _suggestionsTab(p),
                  _historyTab(p),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _invite(CoProject p) => Scaffold(
    appBar: AppBar(title: Text(p.title)),
    body: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Icon(
            Icons.group_add_outlined,
            size: 56,
            color: FliqColors.pink,
          ),
          const SizedBox(height: 16),
          Text(
            '@${p.owner?.username ?? ''} invited you to make "${p.title}" together, '
            'as ${coPermissionLabel(p.me.permission).toLowerCase()} '
            '(${creditRoleLabel(p.me.creditRole).toLowerCase()}).',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 16),
          ),
          const SizedBox(height: 6),
          Text(
            coPermissionHelp[p.me.permission] ?? '',
            textAlign: TextAlign.center,
            style: const TextStyle(color: FliqColors.muted),
          ),
          const SizedBox(height: 24),
          GradientButton(
            key: const Key('co_join'),
            label: 'Join',
            onPressed: () =>
                _do(() => _api.joinCoProject(_id), done: 'You joined.'),
          ),
          const SizedBox(height: 8),
          TextButton(
            key: const Key('co_decline'),
            onPressed: () async {
              final nav = Navigator.of(context);
              await _do(() => _api.joinCoProject(_id, accept: false));
              nav.pop();
            },
            child: const Text('No thanks'),
          ),
        ],
      ),
    ),
  );

  Widget _header(CoProject p) {
    final here = p.editingNow;
    final String label;
    if (p.published) {
      label = 'Watch the video';
    } else if (!p.hasEdit) {
      label = p.me.canEdit ? 'Start the edit' : 'Waiting for the edit';
    } else {
      label = p.me.canEdit
          ? 'Open the edit'
          : p.me.canComment
          ? 'Open to suggest changes'
          : 'Watch the edit';
    }
    final shareAsk = p.me.shareStatus == 'proposed';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            [
              if (p.published) 'Posted' else 'Version ${p.version}',
              if (here.isNotEmpty)
                '${here.map((m) => '@${m.user.username}').join(', ')} editing now',
            ].join(' · '),
            key: const Key('co_status'),
            style: const TextStyle(color: FliqColors.muted),
          ),
          const SizedBox(height: 8),
          if (shareAsk)
            Card(
              color: FliqColors.surface3,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '@${p.owner?.username ?? ''} offered you '
                        '${p.me.sharePct}% of the gifts this video gets.',
                      ),
                    ),
                    TextButton(
                      key: const Key('co_share_no'),
                      onPressed: () =>
                          _do(() => _api.answerCoShare(_id, false)),
                      child: const Text('No'),
                    ),
                    FilledButton(
                      key: const Key('co_share_yes'),
                      onPressed: () => _do(
                        () => _api.answerCoShare(_id, true),
                        done: 'Share agreed.',
                      ),
                      child: const Text('Agree'),
                    ),
                  ],
                ),
              ),
            ),
          GradientButton(
            key: const Key('co_open'),
            label: _busy ?? label,
            loading: _busy != null,
            onPressed: _busy != null
                ? null
                : p.published && p.videoId != null
                ? () => _openVideo(p.videoId!)
                : (!p.hasEdit && !p.me.canEdit)
                ? null
                : _openEdit,
          ),
          if (p.me.isOwner && !p.published && p.hasEdit)
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text(
                'When it\'s ready, open the edit and tap Next to post it. '
                'Everyone here gets credited.',
                textAlign: TextAlign.center,
                style: TextStyle(color: FliqColors.muted, fontSize: 12),
              ),
            ),
        ],
      ),
    );
  }

  // ---- People ----

  Widget _people(CoProject p) => ListView(
    padding: const EdgeInsets.only(bottom: 24),
    children: [
      if (p.me.isOwner && !p.published)
        ListTile(
          key: const Key('co_invite'),
          leading: const Icon(Icons.person_add_alt_1, color: FliqColors.pink),
          title: const Text('Invite someone'),
          subtitle: Text('Up to 10 people, you included'),
          onTap: () => _invitePerson(),
        ),
      for (final m in p.members)
        ListTile(
          key: Key('co_member_${m.user.id}'),
          leading: CircleAvatar(
            backgroundColor: m.editingNow
                ? FliqColors.cyan
                : FliqColors.surface3,
            backgroundImage: m.user.avatarUrl == null
                ? null
                : NetworkImage(m.user.avatarUrl!),
            child: m.user.avatarUrl == null
                ? Text(
                    m.user.displayName.isEmpty
                        ? '?'
                        : m.user.displayName[0].toUpperCase(),
                  )
                : null,
          ),
          title: Text('@${m.user.username}'),
          subtitle: Text(
            [
              coPermissionLabel(m.permission),
              creditRoleLabel(m.creditRole),
              if (m.invited) 'invited',
              if (m.isOwner)
                'keeps ${p.ownerSharePct}%'
              else if (m.shareStatus == 'accepted')
                '${m.sharePct}% agreed'
              else if (m.shareStatus == 'proposed')
                '${m.sharePct}% offered'
              else if (m.shareStatus == 'declined')
                'share declined',
            ].join(' · '),
          ),
          trailing: p.me.isOwner && !m.isOwner && !p.published
              ? PopupMenuButton<String>(
                  key: Key('co_member_menu_${m.user.id}'),
                  onSelected: (a) => _memberAction(m, a),
                  itemBuilder: (_) => [
                    for (final e in coPermissionHelp.keys)
                      if (e != m.permission)
                        PopupMenuItem(
                          value: 'perm:$e',
                          child: Text(
                            'Make ${coPermissionLabel(e).toLowerCase()}',
                          ),
                        ),
                    const PopupMenuItem(
                      value: 'role',
                      child: Text('Change credit'),
                    ),
                    const PopupMenuItem(
                      value: 'share',
                      child: Text('Offer a gift share'),
                    ),
                    const PopupMenuItem(
                      value: 'remove',
                      child: Text('Take off project'),
                    ),
                  ],
                )
              : null,
        ),
    ],
  );

  Future<void> _invitePerson() async {
    final r = await showModalBottomSheet<(String, String, String)>(
      context: context,
      isScrollControlled: true,
      backgroundColor: FliqColors.surface,
      builder: (_) => const _InviteSheet(),
    );
    if (r == null) return;
    await _do(
      () =>
          _api.inviteToCoProject(_id, r.$1, permission: r.$2, creditRole: r.$3),
      done: 'Invite sent to @${r.$1.replaceFirst('@', '')}.',
    );
  }

  Future<void> _memberAction(CoMember m, String a) async {
    if (a.startsWith('perm:')) {
      await _do(
        () => _api.changeCoMember(_id, m.user.id, permission: a.substring(5)),
      );
    } else if (a == 'role') {
      final role = await showDialog<String>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: const Text('Credit as'),
          children: [
            for (final e in creditRoles.entries)
              SimpleDialogOption(
                key: Key('co_role_${e.key}'),
                onPressed: () => Navigator.of(ctx).pop(e.key),
                child: Text(e.value),
              ),
          ],
        ),
      );
      if (role != null) {
        await _do(() => _api.changeCoMember(_id, m.user.id, creditRole: role));
      }
    } else if (a == 'share') {
      final t = await askText(
        context,
        title: 'Share of the gifts for @${m.user.username}',
        hint: '0 to 90 (%)',
        action: 'Offer',
        key: 'co_share_pct',
        initial: m.sharePct == 0 ? '' : '${m.sharePct}',
        maxLength: 2,
      );
      final pct = int.tryParse(t ?? '');
      if (pct != null) await _do(() => _api.offerCoShare(_id, m.user.id, pct));
    } else if (a == 'remove') {
      if (await _confirm(
        'Take @${m.user.username} off this project?',
        'Take off',
      )) {
        await _do(() => _api.removeCoMember(_id, m.user.id));
      }
    }
  }

  // ---- Comments ----

  Widget _commentsTab(CoProject p) => ListView(
    padding: const EdgeInsets.only(bottom: 24),
    children: [
      if (p.me.canComment)
        ListTile(
          key: const Key('co_comment_new'),
          leading: const Icon(Icons.add_comment_outlined),
          title: const Text('Add a comment'),
          onTap: () async {
            final t = await askText(
              context,
              title: 'Comment',
              hint: 'What do you think?',
              action: 'Post',
              key: 'co_comment_input',
              maxLength: 1000,
            );
            if (t != null && t.isNotEmpty) {
              await _do(() => _api.addCoComment(_id, t));
            }
          },
        ),
      if (_comments.isEmpty)
        const Padding(
          padding: EdgeInsets.all(24),
          child: Text('No comments yet.', textAlign: TextAlign.center),
        ),
      for (final c in _comments)
        CoCommentTile(
          comment: c,
          trailing: (p.me.canEdit || c.mine)
              ? IconButton(
                  key: Key('co_resolve_${c.id}'),
                  tooltip: c.resolved ? 'Open again' : 'Mark done',
                  icon: Icon(
                    c.resolved ? Icons.undo : Icons.check_circle_outline,
                  ),
                  onPressed: () =>
                      _do(() => _api.resolveCoComment(_id, c.id, !c.resolved)),
                )
              : null,
        ),
    ],
  );

  // ---- Suggestions ----

  Future<void> _take(CoSuggestion s) async {
    try {
      await _api.acceptCoSuggestion(_id, s.id);
      if (mounted) _say('Suggestion taken.');
    } on CoConflictException catch (c) {
      if (!mounted) return;
      final which = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('It clashes with a newer change'),
          content: Text(
            'Both changed ${c.reply.conflicts.map((x) => x.label).join(', ')}. '
            'Which should win there?',
          ),
          actions: [
            TextButton(
              key: const Key('co_prefer_current'),
              onPressed: () => Navigator.of(ctx).pop('current'),
              child: const Text('Keep current'),
            ),
            FilledButton(
              key: const Key('co_prefer_suggestion'),
              onPressed: () => Navigator.of(ctx).pop('suggestion'),
              child: const Text('Use suggestion'),
            ),
          ],
        ),
      );
      if (which != null) {
        await _do(
          () => _api.acceptCoSuggestion(_id, s.id, prefer: which),
          done: 'Suggestion taken.',
        );
        return;
      }
    } on ApiException catch (e) {
      if (mounted) _say(e.message);
    }
    await _load();
  }

  Widget _suggestionsTab(CoProject p) => ListView(
    padding: const EdgeInsets.only(bottom: 24),
    children: [
      if (p.me.canComment && !p.me.canEdit)
        const Padding(
          padding: EdgeInsets.all(16),
          child: Text(
            'Open the edit, make your changes, then tap Suggest. The editors '
            'can take them or pass.',
            style: TextStyle(color: FliqColors.muted),
          ),
        ),
      if (_suggestions.isEmpty)
        const Padding(
          padding: EdgeInsets.all(24),
          child: Text('No suggestions yet.', textAlign: TextAlign.center),
        ),
      for (final s in _suggestions)
        ListTile(
          key: Key('co_suggestion_${s.id}'),
          title: Text(s.summary),
          subtitle: Text(
            [
              '@${s.author?.username ?? ''}',
              if (s.note.isNotEmpty) '"${s.note}"',
              switch (s.status) {
                'accepted' => 'taken by @${s.decidedBy?.username ?? ''}',
                'declined' => 'passed',
                'withdrawn' => 'taken back',
                _ => 'waiting',
              },
            ].join(' · '),
          ),
          trailing: !s.pending || p.published
              ? null
              : p.me.canEdit
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextButton(
                      key: Key('co_pass_${s.id}'),
                      onPressed: () =>
                          _do(() => _api.declineCoSuggestion(_id, s.id)),
                      child: const Text('Pass'),
                    ),
                    FilledButton(
                      key: Key('co_take_${s.id}'),
                      onPressed: () => _take(s),
                      child: const Text('Take'),
                    ),
                  ],
                )
              : s.mine
              ? TextButton(
                  key: Key('co_withdraw_${s.id}'),
                  onPressed: () =>
                      _do(() => _api.withdrawCoSuggestion(_id, s.id)),
                  child: const Text('Take back'),
                )
              : null,
        ),
    ],
  );

  // ---- History ----

  Widget _historyTab(CoProject p) => ListView(
    padding: const EdgeInsets.only(bottom: 24),
    children: [
      for (final v in _versions)
        ListTile(
          key: Key('co_version_${v.version}'),
          leading: CircleAvatar(
            backgroundColor: v.current ? FliqColors.pink : FliqColors.surface3,
            child: Text('${v.version}', style: const TextStyle(fontSize: 12)),
          ),
          title: Text(v.summary),
          subtitle: Text(
            [
              if (v.author != null) '@${v.author!.username}',
              _ago(v.createdAt),
              if (v.current) 'current',
            ].join(' · '),
          ),
          trailing: p.me.canEdit && !v.current && !p.published && v.version > 0
              ? TextButton(
                  key: Key('co_restore_${v.version}'),
                  onPressed: () async {
                    if (await _confirm(
                      'Go back to version ${v.version}? It\'s saved as a new version, so nothing is lost.',
                      'Restore',
                    )) {
                      await _do(
                        () => _api.restoreCoVersion(_id, v.version),
                        done: 'Version ${v.version} restored.',
                      );
                    }
                  },
                  child: const Text('Restore'),
                )
              : null,
        ),
    ],
  );

  static String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return 'just now';
    if (d.inHours < 1) return '${d.inMinutes} min ago';
    if (d.inDays < 1) return '${d.inHours} h ago';
    return '${d.inDays} d ago';
  }
}

class _InviteSheet extends StatefulWidget {
  const _InviteSheet();
  @override
  State<_InviteSheet> createState() => _InviteSheetState();
}

class _InviteSheetState extends State<_InviteSheet> {
  final _name = TextEditingController();
  String _perm = 'editor';
  String _role = 'co_creator';

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(
      16,
      16,
      16,
      16 + MediaQuery.of(context).viewInsets.bottom,
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Invite someone',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('co_invite_username'),
          controller: _name,
          decoration: const InputDecoration(
            labelText: 'Username',
            prefixText: '@',
          ),
        ),
        const SizedBox(height: 12),
        const Text('They can'),
        for (final e in coPermissionHelp.entries)
          ListTile(
            key: Key('co_invite_perm_${e.key}'),
            contentPadding: EdgeInsets.zero,
            dense: true,
            leading: Icon(
              _perm == e.key
                  ? Icons.radio_button_checked
                  : Icons.radio_button_unchecked,
              color: _perm == e.key ? FliqColors.pink : null,
            ),
            title: Text(coPermissionLabel(e.key)),
            subtitle: Text(e.value),
            onTap: () => setState(() => _perm = e.key),
          ),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          key: const Key('co_invite_role'),
          initialValue: _role,
          decoration: const InputDecoration(labelText: 'Credit them as'),
          items: [
            for (final e in creditRoles.entries)
              DropdownMenuItem(value: e.key, child: Text(e.value)),
          ],
          onChanged: (v) => setState(() => _role = v ?? _role),
        ),
        const SizedBox(height: 16),
        GradientButton(
          key: const Key('co_invite_send'),
          label: 'Send invite',
          onPressed: () {
            final name = _name.text.trim().replaceFirst('@', '');
            if (name.isEmpty) return;
            Navigator.of(context).pop((name, _perm, _role));
          },
        ),
      ],
    ),
  );
}
