import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/auth/auth_state.dart';
import '../../core/auth/fliq_user.dart';
import '../../core/data/dna_api.dart';
import '../../core/data/fliq_api.dart';
import '../../core/models/dna.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import '../feed/format.dart';
import '../feed/video_pager_screen.dart';
import 'video_gift_sheet.dart';

/// FLIQ DNA for one video: where it comes from (family tree), who made it,
/// who shares its gifts, what others may do with it, source links,
/// copyright claims and its locked history.
class LineageScreen extends StatefulWidget {
  const LineageScreen({super.key, required this.videoId});
  final String videoId;

  @override
  State<LineageScreen> createState() => _LineageScreenState();
}

class _LineageScreenState extends State<LineageScreen> {
  VideoDna? _dna;
  String? _error;
  bool _busy = false;

  FliqApi get _api => context.read<FliqApi>();
  String? get _me => context.read<AuthState>().user?.id;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final d = await _api.dna(widget.videoId);
      if (mounted) setState(() => (_dna = d, _error = null));
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _say(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  /// Runs a change, shows [done], and reloads.
  Future<void> _run(Future<void> Function() action, String done) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      if (!mounted) return;
      _say(done);
      await _load();
    } on ApiException catch (e) {
      if (mounted) _say(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openVideo(String id) async {
    try {
      final v = await _api.video(id);
      if (mounted) await openVideoPager(context, [v], 0);
    } on ApiException catch (e) {
      if (mounted) _say(e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _dna;
    return Scaffold(
      backgroundColor: FliqColors.background,
      appBar: AppBar(
        title: const Text('Credits & lineage'),
        actions: [
          if (d != null && !d.isOwner && d.status == 'published')
            IconButton(
              key: const Key('dna_gift'),
              tooltip: 'Send a gift',
              icon: const Icon(Icons.card_giftcard_rounded),
              onPressed: () =>
                  showVideoGiftSheet(context, d.videoId, onSent: _load),
            ),
        ],
      ),
      body: _error != null && d == null
          ? EmptyState(
              icon: Icons.account_tree_outlined,
              title: "Couldn't load this",
              message: _error,
              actionLabel: 'Try again',
              onAction: _load,
            )
          : d == null
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              // One column (not a lazy list): the page is short enough, and
              // every section stays built for the tree's gestures.
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _header(d),
                    _section('Family tree'),
                    _FamilyTree(
                      nodes: d.tree,
                      onOpen: (id) => id == d.videoId ? null : _openVideo(id),
                    ),
                    _section('Made by'),
                    ..._credits(d),
                    if (d.split != null) ...[
                      _section('Gift shares'),
                      ..._split(d),
                    ],
                    _section('Sources'),
                    ..._links(d),
                    _section(d.isOwner ? 'Remix requests' : 'Remix this video'),
                    ..._remix(d),
                    if (d.isOwner) ...[
                      _section('What others may do'),
                      _RightsEditor(
                        rights: d.rights,
                        onSave: (changes) => _run(
                          () => _api.setRights(d.videoId, changes),
                          'Saved',
                        ),
                      ),
                    ],
                    _section('Copyright'),
                    ..._claims(d),
                    _section('History'),
                    ..._history(d),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            key: const Key('dna_copy_credit'),
                            icon: const Icon(Icons.copy_rounded, size: 18),
                            label: const Text('Copy credit'),
                            onPressed: () async {
                              await Clipboard.setData(
                                ClipboardData(text: d.creditText),
                              );
                              if (mounted) _say('Credit copied');
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: OutlinedButton.icon(
                            key: const Key('dna_copy_link'),
                            icon: const Icon(Icons.link_rounded, size: 18),
                            label: const Text('Copy link'),
                            onPressed: () async {
                              await Clipboard.setData(
                                ClipboardData(text: d.link),
                              );
                              if (mounted) _say('Link copied');
                            },
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _section(String title) => Padding(
    padding: const EdgeInsets.only(top: 22, bottom: 8),
    child: Text(
      title,
      style: const TextStyle(
        color: Colors.white,
        fontSize: 16,
        fontWeight: FontWeight.w700,
      ),
    ),
  );

  Widget _header(VideoDna d) {
    final origin = d.parent == null
        ? originLabel(d.originKind)
        : '${originLabel(d.originKind)} of @${d.parent!.user?.username ?? 'a hidden video'}';
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Thumb(url: d.thumbnailUrl, width: 64, height: 86),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                d.caption.isEmpty ? 'Video by @${d.owner.username}' : d.caption,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '@${d.owner.username} · $origin',
                style: const TextStyle(color: FliqColors.muted, fontSize: 13),
              ),
              if (d.root != null)
                Text(
                  'Original by @${d.root!.user?.username ?? 'a hidden video'}',
                  style: const TextStyle(color: FliqColors.muted, fontSize: 13),
                ),
              if (d.status == 'removed')
                const Text(
                  'Taken down after a copyright claim',
                  style: TextStyle(color: FliqColors.danger, fontSize: 13),
                ),
              const SizedBox(height: 6),
              Row(
                key: const Key('dna_verified'),
                children: [
                  Icon(
                    d.verified ? Icons.verified_rounded : Icons.error_outline,
                    size: 16,
                    color: d.verified ? FliqColors.success : FliqColors.danger,
                  ),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      d.verified
                          ? 'History locked and checked (${d.verifiedLines} records)'
                          : "History check failed. Tell FLIQ's team.",
                      style: TextStyle(
                        color: d.verified
                            ? FliqColors.success
                            : FliqColors.danger,
                        fontSize: 12,
                      ),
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

  Widget _person(FliqUser? u, String subtitle, {Widget? trailing, Key? key}) =>
      ListTile(
        key: key,
        contentPadding: EdgeInsets.zero,
        leading: Avatar(
          url: u?.avatarUrl,
          name: u?.displayName ?? '?',
          size: 36,
        ),
        title: Text(
          u == null ? 'Someone' : '@${u.username}',
          style: const TextStyle(color: Colors.white),
        ),
        subtitle: Text(
          subtitle,
          style: const TextStyle(color: FliqColors.muted, fontSize: 12),
        ),
        trailing: trailing,
      );

  List<Widget> _credits(VideoDna d) {
    final rows = <Widget>[
      _person(d.owner, 'Creator'),
      if (d.parent?.user != null)
        _person(d.parent!.user, '${originLabel(d.originKind)} source'),
      if (d.soundTitle != null) _person(d.soundOwner, 'Sound: ${d.soundTitle}'),
    ];
    for (final c in d.credits) {
      final mine = c.user.id == _me;
      final share = c.sharePct == null ? '' : ' · ${c.sharePct}% of gifts';
      final status = switch (c.status) {
        'invited' => ' · waiting for their OK',
        'declined' => ' · declined',
        _ => '',
      };
      Widget? trailing;
      if (mine && c.status == 'invited') {
        trailing = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextButton(
              key: const Key('credit_decline'),
              onPressed: () => _run(
                () => _api.answerCredit(d.videoId, c.user.id, false),
                'Declined',
              ),
              child: const Text('Decline'),
            ),
            FilledButton(
              key: const Key('credit_accept'),
              onPressed: () => _run(
                () => _api.answerCredit(d.videoId, c.user.id, true),
                'Credit accepted',
              ),
              child: const Text('Accept'),
            ),
          ],
        );
      } else if (mine && c.status == 'accepted') {
        trailing = TextButton(
          key: const Key('credit_leave'),
          onPressed: () => _run(
            () => _api.removeCredit(d.videoId, c.user.id),
            'Your credit is off',
          ),
          child: const Text('Take off'),
        );
      } else if (d.isOwner) {
        trailing = PopupMenuButton<String>(
          key: Key('credit_menu_${c.user.username}'),
          onSelected: (a) => a == 'edit'
              ? _editCredit(d, c)
              : _run(
                  () => _api.removeCredit(d.videoId, c.user.id),
                  'Credit taken back',
                ),
          itemBuilder: (_) => [
            const PopupMenuItem(
              value: 'edit',
              child: Text('Change role or share'),
            ),
            if (c.status != 'accepted')
              const PopupMenuItem(value: 'remove', child: Text('Take back')),
          ],
        );
      }
      rows.add(
        _person(
          c.user,
          '${creditRoleLabel(c.role)}$share$status',
          trailing: trailing,
          key: Key('credit_${c.user.username}'),
        ),
      );
    }
    if (d.isOwner) {
      rows.add(
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const Key('dna_credit_add'),
            icon: const Icon(Icons.person_add_alt_1_rounded),
            label: const Text('Credit someone'),
            onPressed: () => _editCredit(d, null),
          ),
        ),
      );
    }
    return rows;
  }

  Future<void> _editCredit(VideoDna d, DnaCredit? existing) async {
    final result = await showModalBottomSheet<(String, String, int)>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _CreditForm(existing: existing),
    );
    if (result == null) return;
    final (username, role, share) = result;
    if (existing == null) {
      await _run(
        () => _api.creditPerson(d.videoId, username, role, share),
        'Sent. They need to accept it.',
      );
    } else {
      await _run(
        () => _api.changeCredit(
          d.videoId,
          existing.user.id,
          role: role,
          sharePct: share,
        ),
        'Changed. They need to accept it again.',
      );
    }
  }

  List<Widget> _split(VideoDna d) => [
    for (final p in d.split!)
      _person(
        p.user,
        '${p.pct}% · ${switch (p.reason) {
          'owner' => 'Creator',
          'original' => "Original video's creator",
          _ => 'Contributor',
        }}',
        key: Key('split_${p.user.username}'),
      ),
    const Text(
      'Gifts sent to this video are split like this automatically. A share only counts once that person accepts it.',
      style: TextStyle(color: FliqColors.muted2, fontSize: 12),
    ),
  ];

  List<Widget> _links(VideoDna d) => [
    if (d.links.isEmpty)
      const Text(
        'No source links.',
        style: TextStyle(color: FliqColors.muted, fontSize: 13),
      ),
    for (final l in d.links)
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.link_rounded, color: FliqColors.cyan),
        title: Text(
          '${l['label']}',
          style: const TextStyle(color: Colors.white),
        ),
        subtitle: Text(
          '${l['url']}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: FliqColors.muted, fontSize: 12),
        ),
        onTap: () => launchUrl(
          Uri.parse('${l['url']}'),
          mode: LaunchMode.externalApplication,
        ),
        trailing: d.isOwner
            ? IconButton(
                icon: const Icon(Icons.close_rounded),
                onPressed: () => _run(
                  () => _api.removeSourceLink(d.videoId, '${l['id']}'),
                  'Link removed',
                ),
              )
            : null,
      ),
    if (d.isOwner)
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          key: const Key('dna_link_add'),
          icon: const Icon(Icons.add_link_rounded),
          label: const Text('Add a source link'),
          onPressed: () async {
            final r = await _twoFields(
              'Add a source link',
              'What it is (e.g. "Beat by Maya")',
              'Link (https://…)',
            );
            if (r == null) return;
            await _run(
              () => _api.addSourceLink(d.videoId, r.$1, r.$2),
              'Link added',
            );
          },
        ),
      ),
  ];

  List<Widget> _remix(VideoDna d) {
    if (d.isOwner) {
      return [
        Text(switch (d.rights.remixPolicy) {
          'approval' => 'People ask you first before they duet, stitch or remix this video.',
          'off' => 'Nobody can duet, stitch or remix this video.',
          _ => 'Anyone can duet, stitch or remix this video (where its switches allow).',
        }, style: const TextStyle(color: FliqColors.muted, fontSize: 13)),
        for (final r in d.incoming)
          _person(
            r.requester,
            'Wants to ${r.kind}${r.note == null ? '' : ': "${r.note}"'}',
            key: Key('request_${r.id}'),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton(
                  key: Key('request_decline_${r.id}'),
                  onPressed: () =>
                      _run(() => _api.decideRemix(r.id, false), 'Declined'),
                  child: const Text('No'),
                ),
                FilledButton(
                  key: Key('request_approve_${r.id}'),
                  onPressed: () async {
                    final share = await _askShare(r.sharePct);
                    if (share == null) return;
                    await _run(
                      () => _api.decideRemix(r.id, true, sharePct: share),
                      'Approved',
                    );
                  },
                  child: const Text('Yes'),
                ),
              ],
            ),
          ),
      ];
    }
    return [
      for (final o in d.remix)
        ListTile(
          key: Key('remix_${o.kind}'),
          contentPadding: EdgeInsets.zero,
          leading: Icon(switch (o.kind) {
            'duet' => Icons.view_column_outlined,
            'stitch' => Icons.content_cut,
            _ => Icons.auto_fix_high_outlined,
          }),
          title: Text(
            originLabel(o.kind),
            style: const TextStyle(color: Colors.white),
          ),
          subtitle: Text(switch (o.state) {
            'yes' => 'Allowed',
            'ask' => 'The creator wants to be asked first',
            'asked' => 'Asked. Waiting for their answer',
            'approved' => 'Approved: you can make it now',
            'declined' => 'They said no',
            _ => 'Not allowed',
          }, style: const TextStyle(color: FliqColors.muted, fontSize: 12)),
          trailing: o.state == 'ask'
              ? FilledButton(
                  key: Key('remix_ask_${o.kind}'),
                  onPressed: () async {
                    final note = await _oneField(
                      'Ask to ${o.kind}',
                      'A note for the creator (optional)',
                    );
                    if (note == null) return;
                    await _run(
                      () => _api.askToRemix(
                        d.videoId,
                        o.kind,
                        note: note.isEmpty ? null : note,
                      ),
                      'Asked. You\'ll get a notification with their answer.',
                    );
                  },
                  child: const Text('Ask'),
                )
              : null,
        ),
      if (d.rights.requireCredit)
        const Text(
          'Remixes always show "Original by" with a link back here.',
          style: TextStyle(color: FliqColors.muted2, fontSize: 12),
        ),
    ];
  }

  List<Widget> _claims(VideoDna d) {
    final rows = <Widget>[];
    for (final c in d.claims) {
      final mine = c.claimant.id == _me;
      rows.add(
        Container(
          key: Key('claim_${c.id}'),
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: FliqColors.surface2,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${mine ? 'Your claim' : '@${c.claimant.username} claims this copies their work'} · ${_claimStatus(c.status)}',
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                c.description,
                style: const TextStyle(color: FliqColors.muted, fontSize: 13),
              ),
              if (c.counterText != null) ...[
                const SizedBox(height: 6),
                Text(
                  'Creator\'s answer: ${c.counterText}',
                  style: const TextStyle(color: FliqColors.muted, fontSize: 13),
                ),
              ],
              if (c.resolution != null)
                Text(
                  "FLIQ's note: ${c.resolution}",
                  style: const TextStyle(
                    color: FliqColors.muted2,
                    fontSize: 12,
                  ),
                ),
              if (d.isOwner && c.status == 'open')
                TextButton(
                  key: const Key('claim_answer'),
                  onPressed: () async {
                    final text = await _oneField(
                      'Answer the claim',
                      'Why is this video yours to post?',
                    );
                    if (text == null || text.isEmpty) return;
                    await _run(
                      () => _api.answerClaim(c.id, text),
                      "Sent. FLIQ's team will decide.",
                    );
                  },
                  child: const Text('Answer it'),
                ),
              if (mine && c.isOpen)
                TextButton(
                  key: const Key('claim_withdraw'),
                  onPressed: () =>
                      _run(() => _api.withdrawClaim(c.id), 'Claim withdrawn'),
                  child: const Text('Withdraw'),
                ),
            ],
          ),
        ),
      );
    }
    final hasOpen = d.claims.any((c) => c.claimant.id == _me && c.isOpen);
    if (!d.isOwner && !hasOpen && d.status == 'published') {
      rows.add(
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const Key('dna_claim_open'),
            icon: const Icon(Icons.copyright_rounded),
            label: const Text('This copies my work'),
            onPressed: () async {
              final sent = await showModalBottomSheet<bool>(
                context: context,
                isScrollControlled: true,
                builder: (_) => _ClaimForm(videoId: d.videoId),
              );
              if (sent == true) {
                _say(
                  "Claim sent. The creator can answer, then FLIQ's team decides.",
                );
                await _load();
              }
            },
          ),
        ),
      );
    }
    if (rows.isEmpty) {
      rows.add(
        const Text(
          'No copyright claims.',
          style: TextStyle(color: FliqColors.muted, fontSize: 13),
        ),
      );
    }
    return rows;
  }

  String _claimStatus(String s) => switch (s) {
    'open' => 'waiting for the creator',
    'countered' => "with FLIQ's team",
    'upheld' => 'upheld',
    'rejected' => 'rejected',
    'withdrawn' => 'withdrawn',
    _ => s,
  };

  List<Widget> _history(VideoDna d) => [
    for (final h in d.history.reversed)
      ListTile(
        key: Key('history_${h.seq}'),
        contentPadding: EdgeInsets.zero,
        dense: true,
        leading: CircleAvatar(
          radius: 14,
          backgroundColor: FliqColors.surface3,
          child: Text(
            '${h.seq}',
            style: const TextStyle(color: Colors.white, fontSize: 11),
          ),
        ),
        title: Text(
          h.text,
          style: const TextStyle(color: Colors.white, fontSize: 13),
        ),
        subtitle: Text(
          '${h.actor == null ? 'FLIQ' : '@${h.actor!.username}'} · ${timeAgo(h.createdAt)} · #${h.hash.length > 8 ? h.hash.substring(0, 8) : h.hash}',
          style: const TextStyle(color: FliqColors.muted2, fontSize: 11),
        ),
      ),
  ];

  Future<String?> _oneField(String title, String hint) {
    final c = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          key: const Key('dna_field_1'),
          controller: c,
          maxLines: 3,
          decoration: InputDecoration(hintText: hint),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('dna_dialog_ok'),
            onPressed: () => Navigator.pop(ctx, c.text.trim()),
            child: const Text('Send'),
          ),
        ],
      ),
    );
  }

  Future<(String, String)?> _twoFields(
    String title,
    String hint1,
    String hint2,
  ) {
    final a = TextEditingController();
    final b = TextEditingController();
    return showDialog<(String, String)>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const Key('dna_field_1'),
              controller: a,
              decoration: InputDecoration(hintText: hint1),
            ),
            TextField(
              key: const Key('dna_field_2'),
              controller: b,
              decoration: InputDecoration(hintText: hint2),
              keyboardType: TextInputType.url,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('dna_dialog_ok'),
            onPressed: () => Navigator.pop(ctx, (a.text.trim(), b.text.trim())),
            child: const Text('Add'),
          ),
        ],
      ),
    );
  }

  Future<int?> _askShare(int suggested) {
    var share = suggested.toDouble();
    return showDialog<int>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: const Text('Approve this remix'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Your share of the gifts their remix gets: ${share.round()}%',
              ),
              Slider(
                key: const Key('approve_share'),
                value: share,
                max: 50,
                divisions: 50,
                onChanged: (v) => set(() => share = v),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const Key('dna_dialog_ok'),
              onPressed: () => Navigator.pop(ctx, share.round()),
              child: const Text('Approve'),
            ),
          ],
        ),
      ),
    );
  }
}

class _Thumb extends StatelessWidget {
  const _Thumb({
    required this.url,
    required this.width,
    required this.height,
    this.hidden = false,
  });
  final String? url;
  final double width;
  final double height;
  final bool hidden;

  @override
  Widget build(BuildContext context) {
    final placeholder = Container(
      color: FliqColors.surface3,
      child: Icon(
        hidden ? Icons.lock_outline : Icons.movie_outlined,
        color: FliqColors.muted2,
        size: 20,
      ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        width: width,
        height: height,
        child: url == null
            ? placeholder
            : Image.network(
                url!,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => placeholder,
              ),
      ),
    );
  }
}

/// The family tree as boxes in rows (one row per generation), joined by
/// lines. Drag and pinch to look around; tap a box to watch that video.
class _FamilyTree extends StatelessWidget {
  const _FamilyTree({required this.nodes, required this.onOpen});
  final List<TreeNode> nodes;
  final void Function(String id) onOpen;

  static const _w = 84.0;
  static const _h = 140.0;
  static const _gapX = 16.0;
  static const _gapY = 36.0;

  @override
  Widget build(BuildContext context) {
    if (nodes.isEmpty) return const SizedBox.shrink();
    final byDepth = <int, List<TreeNode>>{};
    for (final n in nodes) {
      byDepth.putIfAbsent(n.depth, () => []).add(n);
    }
    final depths = byDepth.keys.toList()..sort();
    final widest = byDepth.values.fold<int>(
      1,
      (a, l) => l.length > a ? l.length : a,
    );
    final width = widest * (_w + _gapX) + _gapX;
    final pos = <String, Offset>{};
    for (var row = 0; row < depths.length; row++) {
      final list = byDepth[depths[row]]!;
      final rowWidth = list.length * (_w + _gapX) - _gapX;
      final left = (width - rowWidth) / 2;
      for (var i = 0; i < list.length; i++) {
        pos[list[i].id] = Offset(
          left + i * (_w + _gapX),
          _gapY / 2 + row * (_h + _gapY),
        );
      }
    }
    final height = depths.length * (_h + _gapY);
    final lines = <(Offset, Offset)>[
      for (final n in nodes)
        if (n.parentId != null && pos[n.parentId] != null && pos[n.id] != null)
          (
            pos[n.parentId]! + const Offset(_w / 2, _h),
            pos[n.id]! + const Offset(_w / 2, 0),
          ),
    ];
    final contentW = width < 320 ? 320.0 : width;
    final boxH = height.clamp(_h + _gapY, 420).toDouble();
    return Container(
      key: const Key('dna_tree'),
      height: boxH,
      decoration: BoxDecoration(
        color: FliqColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: FliqColors.border),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        // Starts zoomed out so the whole tree fits; pinch to zoom in.
        child: LayoutBuilder(
          builder: (context, box) {
            final scale = [
              1.0,
              boxH / height,
              box.maxWidth / contentW,
            ].reduce((a, b) => a < b ? a : b);
            final start = Matrix4.diagonal3Values(scale, scale, 1)
              ..setEntry(0, 3, (box.maxWidth - contentW * scale) / 2);
            return InteractiveViewer(
              transformationController: TransformationController(start),
              constrained: false,
              minScale: 0.2,
              maxScale: 2.5,
              boundaryMargin: const EdgeInsets.all(80),
              child: SizedBox(
                width: width < 320 ? 320 : width,
                height: height,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: CustomPaint(
                        painter: _TreeLines(
                          lines,
                          (width < 320 ? (320 - width) / 2 : 0),
                        ),
                      ),
                    ),
                    for (final n in nodes)
                      if (pos[n.id] != null)
                        Positioned(
                          left:
                              pos[n.id]!.dx +
                              (width < 320 ? (320 - width) / 2 : 0),
                          top: pos[n.id]!.dy,
                          child: _TreeBox(
                            node: n,
                            onTap: n.hidden || n.removed
                                ? null
                                : () => onOpen(n.id),
                          ),
                        ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _TreeLines extends CustomPainter {
  _TreeLines(this.lines, this.shift);
  final List<(Offset, Offset)> lines;
  final double shift;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = FliqColors.purple.withValues(alpha: 0.7)
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    for (final (a0, b0) in lines) {
      final a = a0.translate(shift, 0);
      final b = b0.translate(shift, 0);
      final mid = (a.dy + b.dy) / 2;
      canvas.drawPath(
        Path()
          ..moveTo(a.dx, a.dy)
          ..cubicTo(a.dx, mid, b.dx, mid, b.dx, b.dy),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_TreeLines old) => old.lines != lines;
}

class _TreeBox extends StatelessWidget {
  const _TreeBox({required this.node, this.onTap});
  final TreeNode node;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
    key: Key('tree_node_${node.id}'),
    onTap: onTap,
    child: Container(
      width: _FamilyTree._w,
      height: _FamilyTree._h,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: FliqColors.surface2,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: node.isCurrent ? FliqColors.magenta : FliqColors.borderStrong,
          width: node.isCurrent ? 2 : 1,
        ),
      ),
      child: Column(
        children: [
          _Thumb(
            url: node.thumbnailUrl,
            width: 72,
            height: 80,
            hidden: node.hidden || node.removed,
          ),
          const SizedBox(height: 4),
          Text(
            node.removed
                ? 'Taken down'
                : node.hidden
                ? 'Private'
                : originLabel(node.kind),
            style: const TextStyle(
              color: FliqColors.cyan,
              fontSize: 10,
              fontWeight: FontWeight.w600,
            ),
          ),
          Text(
            node.user == null ? '' : '@${node.user!.username}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white, fontSize: 10),
          ),
        ],
      ),
    ),
  );
}

/// Credit someone: who, their role and their share of the video's gifts.
class _CreditForm extends StatefulWidget {
  const _CreditForm({this.existing});
  final DnaCredit? existing;

  @override
  State<_CreditForm> createState() => _CreditFormState();
}

class _CreditFormState extends State<_CreditForm> {
  final _name = TextEditingController();
  late String _role = widget.existing?.role ?? 'co_creator';
  late double _share = (widget.existing?.sharePct ?? 0).toDouble();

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
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.existing == null
              ? 'Credit someone'
              : 'Change @${widget.existing!.user.username}\'s credit',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 17,
            fontWeight: FontWeight.w700,
          ),
        ),
        if (widget.existing == null)
          TextField(
            key: const Key('credit_username'),
            controller: _name,
            decoration: const InputDecoration(
              hintText: 'Their username',
              prefixText: '@',
            ),
          ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            for (final r in creditRoles.entries)
              ChoiceChip(
                key: Key('credit_role_${r.key}'),
                label: Text(r.value),
                selected: _role == r.key,
                onSelected: (_) => setState(() => _role = r.key),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          'Share of this video\'s gifts: ${_share.round()}%',
          style: const TextStyle(color: Colors.white),
        ),
        Slider(
          key: const Key('credit_share'),
          value: _share,
          max: 90,
          divisions: 90,
          onChanged: (v) => setState(() => _share = v),
        ),
        const Text(
          "They get a notification and must accept. Once they do, you can't take the credit or share back without them.",
          style: TextStyle(color: FliqColors.muted2, fontSize: 12),
        ),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            key: const Key('credit_send'),
            onPressed: () {
              final name =
                  widget.existing?.user.username ??
                  _name.text.trim().replaceFirst('@', '');
              if (name.isEmpty) return;
              Navigator.pop(context, (name, _role, _share.round()));
            },
            child: Text(
              widget.existing == null ? 'Send credit' : 'Send change',
            ),
          ),
        ),
      ],
    ),
  );
}

/// "This copies my work": what was copied, where the original is, and a
/// promise that it's really yours.
class _ClaimForm extends StatefulWidget {
  const _ClaimForm({required this.videoId});
  final String videoId;

  @override
  State<_ClaimForm> createState() => _ClaimFormState();
}

class _ClaimFormState extends State<_ClaimForm> {
  final _what = TextEditingController();
  final _where = TextEditingController();
  bool _confirm = false;
  bool _sending = false;
  String? _error;

  Future<void> _send() async {
    final link = _where.text.trim();
    // A FLIQ link to one of your own videos counts as the original itself.
    final fliqId = RegExp(r'/video/([A-Za-z0-9_-]+)')
        .firstMatch(link)
        ?.group(1);
    setState(() => (_sending = true, _error = null));
    try {
      await context.read<FliqApi>().openCopyrightClaim(
        widget.videoId,
        description: _what.text.trim(),
        originalVideoId: fliqId,
        originalUrl: fliqId == null && link.isNotEmpty ? link : null,
      );
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted) setState(() => (_error = e.message, _sending = false));
    }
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
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'This copies my work',
          style: TextStyle(
            color: Colors.white,
            fontSize: 17,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 6),
        const Text(
          "The creator can answer, then FLIQ's team decides. If it's upheld, the video is taken down.",
          style: TextStyle(color: FliqColors.muted, fontSize: 13),
        ),
        TextField(
          key: const Key('claim_what'),
          controller: _what,
          maxLines: 3,
          decoration: const InputDecoration(hintText: 'What was copied?'),
        ),
        TextField(
          key: const Key('claim_where'),
          controller: _where,
          decoration: const InputDecoration(
            hintText: 'Link to your original (FLIQ or elsewhere)',
          ),
        ),
        CheckboxListTile(
          key: const Key('claim_confirm'),
          contentPadding: EdgeInsets.zero,
          value: _confirm,
          onChanged: (v) => setState(() => _confirm = v ?? false),
          title: const Text(
            'This is my own work, and what I wrote is true.',
            style: TextStyle(fontSize: 13),
          ),
        ),
        if (_error != null)
          Text(
            _error!,
            style: const TextStyle(color: FliqColors.danger, fontSize: 13),
          ),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            key: const Key('claim_send'),
            onPressed: _confirm && !_sending ? _send : null,
            child: const Text('Send claim'),
          ),
        ),
      ],
    ),
  );
}

/// The owner's rights: who may remix and which reuse switches are on.
class _RightsEditor extends StatefulWidget {
  const _RightsEditor({required this.rights, required this.onSave});
  final DnaRights rights;
  final Future<void> Function(Map<String, dynamic> changes) onSave;

  @override
  State<_RightsEditor> createState() => _RightsEditorState();
}

class _RightsEditorState extends State<_RightsEditor> {
  late String _policy = widget.rights.remixPolicy;
  late bool _credit = widget.rights.requireCredit;
  late double _share = widget.rights.remixSharePct.toDouble();
  late bool _duet = widget.rights.allowDuet;
  late bool _stitch = widget.rights.allowStitch;
  late bool _reuse = widget.rights.allowReuse;
  late bool _sound = widget.rights.allowSoundReuse;
  late bool _download = widget.rights.allowDownload;

  Widget _switch(
    String key,
    String label,
    bool value,
    ValueChanged<bool> set,
  ) => SwitchListTile(
    key: Key('right_$key'),
    contentPadding: EdgeInsets.zero,
    dense: true,
    title: Text(label, style: const TextStyle(color: Colors.white)),
    value: value,
    onChanged: (v) => setState(() => set(v)),
  );

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SegmentedButton<String>(
        segments: const [
          ButtonSegment(
            value: 'open',
            label: Text('Anyone', key: Key('policy_open')),
          ),
          ButtonSegment(
            value: 'approval',
            label: Text('Ask me', key: Key('policy_approval')),
          ),
          ButtonSegment(
            value: 'off',
            label: Text('Nobody', key: Key('policy_off')),
          ),
        ],
        selected: {_policy},
        onSelectionChanged: (s) => setState(() => _policy = s.first),
      ),
      if (_policy == 'approval') ...[
        const SizedBox(height: 8),
        Text(
          'Share you usually ask for: ${_share.round()}% of a remix\'s gifts',
          style: const TextStyle(color: Colors.white, fontSize: 13),
        ),
        Slider(
          key: const Key('right_share'),
          value: _share,
          max: 50,
          divisions: 50,
          onChanged: (v) => setState(() => _share = v),
        ),
      ],
      _switch('duet', 'Duets', _duet, (v) => _duet = v),
      _switch('stitch', 'Stitches', _stitch, (v) => _stitch = v),
      _switch('reuse', 'Remixes of the footage', _reuse, (v) => _reuse = v),
      _switch('sound', 'Use of its sound', _sound, (v) => _sound = v),
      _switch('download', 'Saving to phones', _download, (v) => _download = v),
      _switch('credit', 'Remixes must credit me', _credit, (v) => _credit = v),
      Align(
        alignment: Alignment.centerRight,
        child: FilledButton(
          key: const Key('dna_rights_save'),
          onPressed: () => widget.onSave({
            'remixPolicy': _policy,
            'requireCredit': _credit,
            'remixSharePct': _share.round(),
            'allowDuet': _duet,
            'allowStitch': _stitch,
            'allowReuse': _reuse,
            'allowSoundReuse': _sound,
            'allowDownload': _download,
          }),
          child: const Text('Save'),
        ),
      ),
    ],
  );
}
