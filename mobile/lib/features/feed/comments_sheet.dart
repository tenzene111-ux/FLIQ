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
  const CommentsSheet({
    super.key,
    required this.video,
    required this.onAdded,
    this.onReplyWithVideo,
  });
  final FliqVideo video;
  final VoidCallback onAdded;

  /// The creator answers [comment] with a new video (the sheet closes first).
  final void Function(FliqComment comment)? onReplyWithVideo;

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

  bool get _myVideo =>
      context.read<AuthState>().user?.username == widget.video.user.username;

  /// Long-press on a comment. The video's creator can pin it or answer it
  /// with a video; anyone can report someone else's comment or block them.
  Future<void> _commentMenu(FliqComment c) async {
    final mine = context.read<AuthState>().user?.username == c.user.username;
    final myVideo = _myVideo;
    if (mine && !myVideo) return;
    final pick = await showModalBottomSheet<String>(
      context: context,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (myVideo) ...[
              ListTile(
                key: const Key('comment_pin'),
                leading: const Icon(Icons.push_pin_outlined),
                title: Text(c.isPinned ? 'Unpin comment' : 'Pin comment'),
                onTap: () => Navigator.of(sheet).pop('pin'),
              ),
              if (!mine && widget.onReplyWithVideo != null)
                ListTile(
                  key: const Key('comment_reply_video'),
                  leading: const Icon(Icons.videocam_outlined),
                  title: const Text('Reply with video'),
                  onTap: () => Navigator.of(sheet).pop('video'),
                ),
            ],
            if (!mine) ...[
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
            ],
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (!mounted) return;
    switch (pick) {
      case 'pin':
        await _togglePin(c);
      case 'video':
        Navigator.of(context).pop();
        widget.onReplyWithVideo?.call(c);
      case 'report':
        await showReportSheet(
          context,
          targetType: 'comment',
          targetId: c.id,
          title: 'Report comment',
        );
      case 'block':
        if (await confirmBlock(context, c.user.username) && mounted) {
          setState(() => _comments?.removeWhere((x) => x.user.id == c.user.id));
        }
    }
  }

  Future<void> _togglePin(FliqComment c) async {
    try {
      final pinned = await context.read<FliqApi>().toggleCommentPin(c.id);
      if (!mounted) return;
      setState(() {
        final list = _comments;
        if (list == null) return;
        for (final x in list) {
          x.isPinned = false;
        }
        c.isPinned = pinned;
        // A pinned comment goes to the top, like on the website.
        if (pinned) {
          list
            ..remove(c)
            ..insert(0, c);
        }
      });
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  Future<void> _toggleLike(FliqComment c) async {
    final like = !c.isLiked;
    setState(() {
      c.isLiked = like;
      c.likeCount = (c.likeCount + (like ? 1 : -1)).clamp(0, 1 << 30);
    });
    try {
      await context.read<FliqApi>().setCommentLiked(c.id, like);
    } on ApiException {
      if (mounted) {
        setState(() {
          c.isLiked = !like;
          c.likeCount = (c.likeCount + (like ? -1 : 1)).clamp(0, 1 << 30);
        });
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
                          onLongPress: () => _commentMenu(c),
                          leading: Avatar(
                            url: c.user.avatarUrl,
                            name: c.user.displayName,
                            size: 36,
                          ),
                          title: Row(
                            children: [
                              Flexible(
                                child: Text(
                                  '${c.user.username} · ${timeAgo(c.createdAt)}',
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white54,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                              if (c.isPinned) ...[
                                const SizedBox(width: 6),
                                Text(
                                  'Pinned',
                                  key: Key('comment_pinned_${c.id}'),
                                  style: const TextStyle(
                                    color: FliqColors.magenta,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ],
                          ),
                          subtitle: Text(
                            c.text,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 14,
                            ),
                          ),
                          trailing: InkResponse(
                            key: Key('comment_like_${c.id}'),
                            onTap: () => _toggleLike(c),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  c.isLiked
                                      ? Icons.favorite
                                      : Icons.favorite_border,
                                  size: 18,
                                  color: c.isLiked
                                      ? FliqColors.pink
                                      : Colors.white54,
                                ),
                                if (c.likeCount > 0)
                                  Text(
                                    formatCount(c.likeCount),
                                    style: const TextStyle(
                                      color: Colors.white54,
                                      fontSize: 11,
                                    ),
                                  ),
                              ],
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
