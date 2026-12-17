import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/fliq_api.dart';
import '../../core/models/comment.dart';
import '../../core/models/video.dart';
import '../../core/networking/api_exception.dart';
import 'format.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/safety.dart';
import '../../core/auth/auth_state.dart';

/// Bottom sheet listing a post's comments, with a box to add one.
class CommentsSheet extends StatefulWidget {
  const CommentsSheet({super.key, required this.video, required this.onAdded});
  final FliqVideo video;
  final VoidCallback onAdded;

  @override
  State<CommentsSheet> createState() => _CommentsSheetState();
}

class _CommentsSheetState extends State<CommentsSheet> {
  final _input = TextEditingController();
  List<FliqComment>? _comments;
  String? _error;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    context
        .read<FliqApi>()
        .comments(widget.video.id)
        .then(
          (c) => mounted ? setState(() => _comments = c) : null,
          onError: (Object e) => mounted
              ? setState(
                  () => _error = e is ApiException
                      ? e.message
                      : "Couldn't load comments",
                )
              : null,
        );
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  /// Long-press on someone else's comment: report it or block its author.
  Future<void> _commentSafety(FliqComment c) async {
    final pick = await showModalBottomSheet<String>(
      context: context,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              key: const Key('comment_report'),
              leading: const Icon(Icons.flag_outlined),
              title: const Text('Report comment'),
              onTap: () => Navigator.of(sheet).pop('report'),
            ),
            ListTile(
              key: const Key('comment_block'),
              leading: const Icon(Icons.block, color: Colors.redAccent),
              title: Text(
                'Block @${c.user.username}',
                style: const TextStyle(color: Colors.redAccent),
              ),
              onTap: () => Navigator.of(sheet).pop('block'),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (!mounted) return;
    if (pick == 'report') {
      await showReportSheet(
        context,
        targetType: 'comment',
        targetId: c.id,
        title: 'Report comment',
      );
    } else if (pick == 'block') {
      if (await confirmBlock(context, c.user.username) && mounted) {
        setState(() => _comments?.removeWhere((x) => x.user.id == c.user.id));
      }
    }
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      final c = await context.read<FliqApi>().addComment(widget.video.id, text);
      _input.clear();
      widget.onAdded();
      setState(() => _comments = [c, ...?_comments]);
    } on ApiException catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final comments = _comments;
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.65,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: Text(
                '${formatCount(widget.video.comments)} comments',
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const Divider(height: 1, color: Colors.white12),
            Expanded(
              child: _error != null
                  ? Center(
                      child: Text(
                        _error!,
                        style: const TextStyle(color: Colors.white60),
                      ),
                    )
                  : comments == null
                  ? const Center(
                      child: CircularProgressIndicator(
                        color: Colors.white54,
                        strokeWidth: 2,
                      ),
                    )
                  : comments.isEmpty
                  ? const Center(
                      child: Text(
                        'Be the first to comment',
                        style: TextStyle(color: Colors.white60),
                      ),
                    )
                  : ListView.builder(
                      itemCount: comments.length,
                      itemBuilder: (_, i) {
                        final c = comments[i];
                        return ListTile(
                          key: Key('comment_${c.id}'),
                          onLongPress:
                              context.read<AuthState>().user?.id == c.user.id
                              ? null
                              : () => _commentSafety(c),
                          leading: Avatar(
                            url: c.user.avatarUrl,
                            name: c.user.displayName,
                            size: 36,
                          ),
                          title: Text(
                            '${c.user.username} · ${timeAgo(c.createdAt)}',
                            style: const TextStyle(
                              color: Colors.white54,
                              fontSize: 12,
                            ),
                          ),
                          subtitle: Text(
                            c.text,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 14,
                            ),
                          ),
                        );
                      },
                    ),
            ),
            const Divider(height: 1, color: Colors.white12),
            SafeArea(
              top: false,
              child: Row(
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      child: TextField(
                        key: const Key('comment_input'),
                        controller: _input,
                        style: const TextStyle(color: Colors.white),
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => _send(),
                        decoration: const InputDecoration(
                          hintText: 'Add a comment...',
                          hintStyle: TextStyle(color: Colors.white38),
                          border: InputBorder.none,
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    key: const Key('comment_send'),
                    onPressed: _sending ? null : _send,
                    icon: const Icon(Icons.send, color: FliqColors.magenta),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
