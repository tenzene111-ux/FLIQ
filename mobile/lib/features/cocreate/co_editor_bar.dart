import 'dart:convert';

import 'package:flutter/material.dart';

import '../../core/data/cocreate_api.dart';
import '../../core/models/cocreate.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import 'co_session.dart';

/// The strip on the editor while working on a shared project: whether it's
/// saved, who else is in it right now, and comments.
class CoEditorBar extends StatelessWidget {
  const CoEditorBar({
    super.key,
    required this.session,
    required this.nowSeconds,
  });

  final CoSession session;
  final double Function() nowSeconds;

  @override
  Widget build(BuildContext context) {
    final s = session;
    final (icon, text) = switch (s.state) {
      CoSync.saving => (Icons.cloud_upload_outlined, 'Saving…'),
      CoSync.offline => (Icons.cloud_off, 'Offline, will save'),
      CoSync.conflict => (Icons.call_split, 'Pick a version'),
      CoSync.saved =>
        s.suggestOnly
            ? (Icons.lightbulb_outline, 'Suggesting')
            : (Icons.cloud_done_outlined, 'Saved · v${s.version}'),
    };
    return Material(
      color: Colors.black54,
      shape: const StadiumBorder(),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 4, 4, 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: Colors.white),
            const SizedBox(width: 5),
            Text(
              text,
              key: const Key('co_sync'),
              style: const TextStyle(color: Colors.white, fontSize: 12),
            ),
            if (s.editingNow.isNotEmpty) ...[
              const SizedBox(width: 8),
              for (final u in s.editingNow.take(3))
                Padding(
                  padding: const EdgeInsets.only(right: 2),
                  child: Tooltip(
                    message: '@${u.username} is editing',
                    child: CircleAvatar(
                      key: Key('co_here_${u.id}'),
                      radius: 10,
                      backgroundColor: FliqColors.cyan,
                      backgroundImage: u.avatarUrl == null
                          ? null
                          : NetworkImage(u.avatarUrl!),
                      child: u.avatarUrl == null
                          ? Text(
                              u.displayName.isEmpty
                                  ? '?'
                                  : u.displayName[0].toUpperCase(),
                              style: const TextStyle(
                                fontSize: 10,
                                color: Colors.black,
                              ),
                            )
                          : null,
                    ),
                  ),
                ),
            ],
            IconButton(
              key: const Key('co_comments'),
              visualDensity: VisualDensity.compact,
              iconSize: 18,
              tooltip: 'Comments',
              onPressed: () => showCoComments(context, s, at: nowSeconds()),
              icon: const Icon(Icons.chat_bubble_outline, color: Colors.white),
            ),
          ],
        ),
      ),
    );
  }
}

String clockOf(double seconds) {
  final s = seconds.floor();
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

/// Comments on the project, with a new one tied to [at] seconds.
Future<void> showCoComments(BuildContext context, CoSession s, {double? at}) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: FliqColors.surface,
      builder: (_) => CoCommentsSheet(session: s, at: at),
    );

class CoCommentsSheet extends StatefulWidget {
  const CoCommentsSheet({super.key, required this.session, this.at});
  final CoSession session;
  final double? at;

  @override
  State<CoCommentsSheet> createState() => _CoCommentsSheetState();
}

class _CoCommentsSheetState extends State<CoCommentsSheet> {
  final _text = TextEditingController();
  List<CoComment>? _comments;
  bool _atMoment = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final c = await widget.session.api.coComments(widget.session.id);
      if (mounted) setState(() => _comments = c);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _send() async {
    final text = _text.text.trim();
    if (text.isEmpty) return;
    try {
      await widget.session.comment(
        text,
        atSecond: _atMoment ? widget.at : null,
      );
      _text.clear();
      await _load();
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final can = widget.session.project.me.canComment;
    final at = widget.at;
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.6,
        child: Column(
          children: [
            const Padding(
              padding: EdgeInsets.all(14),
              child: Text(
                'Comments',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
              ),
            ),
            Expanded(
              child: _comments == null
                  ? Center(
                      child: _error == null
                          ? const CircularProgressIndicator()
                          : Text(_error!),
                    )
                  : _comments!.isEmpty
                  ? const Center(child: Text('No comments yet.'))
                  : ListView(
                      children: [
                        for (final c in _comments!) CoCommentTile(comment: c),
                      ],
                    ),
            ),
            if (can)
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 8, 8),
                  child: Row(
                    children: [
                      if (at != null)
                        FilterChip(
                          key: const Key('co_comment_at'),
                          label: Text(clockOf(at)),
                          selected: _atMoment,
                          onSelected: (v) => setState(() => _atMoment = v),
                        ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: TextField(
                          key: const Key('co_comment_text'),
                          controller: _text,
                          maxLength: 1000,
                          decoration: const InputDecoration(
                            hintText: 'Add a comment',
                            counterText: '',
                          ),
                          onSubmitted: (_) => _send(),
                        ),
                      ),
                      IconButton(
                        key: const Key('co_comment_send'),
                        onPressed: _send,
                        icon: const Icon(Icons.send_rounded),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class CoCommentTile extends StatelessWidget {
  const CoCommentTile({super.key, required this.comment, this.trailing});
  final CoComment comment;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final c = comment;
    return ListTile(
      key: Key('co_comment_${c.id}'),
      title: Text(
        c.text,
        style: TextStyle(
          decoration: c.resolved ? TextDecoration.lineThrough : null,
          color: c.resolved ? Colors.white54 : null,
        ),
      ),
      subtitle: Text(
        [
          '@${c.author?.username ?? 'someone'}',
          if (c.atSecond != null) 'at ${clockOf(c.atSecond!)}',
          'v${c.version}',
          if (c.resolved) 'done',
        ].join(' · '),
      ),
      trailing: trailing,
    );
  }
}

/// Short words for one side of a conflict.
String conflictSide(CoConflict c, Object? v) {
  if (v == null) return 'Removed';
  if (v is Map && v['text'] is String) return '"${v['text']}"';
  if (v is Map && v['emoji'] is String) return '${v['emoji']} sticker';
  if (v is String || v is num || v is bool) return '$v';
  final text = jsonEncode(v);
  return text.length > 60 ? 'A different version' : text;
}

/// Asks, for each part two people changed, which version to keep.
/// Returns path → true for "mine", or null if closed (theirs are kept).
Future<Map<String, bool>?> showCoConflicts(
  BuildContext context,
  List<CoConflict> conflicts,
) => showModalBottomSheet<Map<String, bool>>(
  context: context,
  isDismissible: false,
  isScrollControlled: true,
  backgroundColor: FliqColors.surface,
  builder: (_) => CoConflictSheet(conflicts: conflicts),
);

class CoConflictSheet extends StatefulWidget {
  const CoConflictSheet({super.key, required this.conflicts});
  final List<CoConflict> conflicts;

  @override
  State<CoConflictSheet> createState() => _CoConflictSheetState();
}

class _CoConflictSheetState extends State<CoConflictSheet> {
  final _picks = <String, bool>{};

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Someone changed the same thing',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            const Text(
              'Pick which version to keep. Everything else from both of you is already kept.',
              style: TextStyle(color: Colors.white70),
            ),
            const SizedBox(height: 12),
            for (final c in widget.conflicts) ...[
              Text(
                c.label[0].toUpperCase() + c.label.substring(1),
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: _Side(
                      key: Key('conflict_mine_${c.path}'),
                      title: 'Yours',
                      value: conflictSide(c, c.mine),
                      selected: _picks[c.path] == true,
                      onTap: () => setState(() => _picks[c.path] = true),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _Side(
                      key: Key('conflict_theirs_${c.path}'),
                      title: 'Theirs',
                      value: conflictSide(c, c.theirs),
                      selected: _picks[c.path] == false,
                      onTap: () => setState(() => _picks[c.path] = false),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
            ],
            FilledButton(
              key: const Key('conflict_done'),
              onPressed: _picks.length == widget.conflicts.length
                  ? () => Navigator.of(context).pop(Map.of(_picks))
                  : null,
              child: const Text('Keep these'),
            ),
          ],
        ),
      ),
    );
  }
}

class _Side extends StatelessWidget {
  const _Side({
    super.key,
    required this.title,
    required this.value,
    required this.selected,
    required this.onTap,
  });
  final String title;
  final String value;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(12),
    child: Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: selected ? FliqColors.pink : Colors.white24,
          width: selected ? 2 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(color: Colors.white70)),
          const SizedBox(height: 4),
          Text(value, maxLines: 3, overflow: TextOverflow.ellipsis),
        ],
      ),
    ),
  );
}

/// A note to go with a suggestion (null if cancelled).
Future<String?> askSuggestionNote(BuildContext context) {
  final text = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Suggest these changes'),
      content: TextField(
        key: const Key('suggest_note'),
        controller: text,
        maxLength: 300,
        decoration: const InputDecoration(
          hintText: 'What did you change? (optional)',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('suggest_send'),
          onPressed: () => Navigator.of(ctx).pop(text.text.trim()),
          child: const Text('Send'),
        ),
      ],
    ),
  );
}
