import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../core/data/fliq_api.dart';
import '../../core/data/posts_api.dart';
import '../../core/models/comment.dart';
import '../../core/models/video.dart';
import '../../core/networking/api_exception.dart';
import 'comment_media.dart';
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
    this.onRemoved,
    this.onReplyWithVideo,
  });
  final FliqVideo video;
  final VoidCallback onAdded;

  /// A comment was deleted (the count on the video goes down).
  final VoidCallback? onRemoved;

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
  final _focus = FocusNode();

  /// The comment being answered (the input says "Reply to @name").
  FliqComment? _replyTo;

  /// A photo or a sticker waiting to be sent (never both).
  XFile? _photo;
  String? _sticker;
  bool _stickersOpen = false;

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
    _focus.dispose();
    super.dispose();
  }

  bool get _myVideo =>
      context.read<AuthState>().user?.username == widget.video.user.username;

  /// Long-press on a comment. The video's creator can pin it or answer it
  /// with a video; anyone can report someone else's comment or block them.
  Future<void> _commentMenu(FliqComment c) async {
    final mine = context.read<AuthState>().user?.username == c.user.username;
    final myVideo = _myVideo;
    final pick = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        // Scrolls on short phones, where the menu doesn't fit.
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                key: const Key('comment_reply'),
                leading: const Icon(Icons.reply_rounded),
                title: const Text('Reply'),
                onTap: () => Navigator.of(sheet).pop('reply'),
              ),
              if (myVideo && c.parentId == null) ...[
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
              if (mine || myVideo)
                ListTile(
                  key: const Key('comment_delete'),
                  leading: const Icon(
                    Icons.delete_outline,
                    color: Colors.redAccent,
                  ),
                  title: const Text(
                    'Delete comment',
                    style: TextStyle(color: Colors.redAccent),
                  ),
                  onTap: () => Navigator.of(sheet).pop('delete'),
                ),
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
      ),
    );
    if (!mounted) return;
    switch (pick) {
      case 'reply':
        _startReply(c);
      case 'delete':
        await _delete(c);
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

  FliqComment? _parentOf(FliqComment c) => c.parentId == null
      ? null
      : _comments?.where((x) => x.id == c.parentId).firstOrNull;

  void _startReply(FliqComment c) {
    setState(() => _replyTo = c);
    _focus.requestFocus();
  }

  Future<void> _delete(FliqComment c) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Delete comment?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(d).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            key: const Key('comment_delete_confirm'),
            onPressed: () => Navigator.of(d).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await context.read<FliqApi>().deleteComment(c.id);
      if (!mounted) return;
      setState(() {
        final parent = _parentOf(c);
        if (parent != null) {
          parent.replies?.removeWhere((x) => x.id == c.id);
          parent.replyCount = (parent.replyCount - 1).clamp(0, 1 << 30);
        } else {
          _comments?.removeWhere((x) => x.id == c.id);
        }
        if (_replyTo?.id == c.id) _replyTo = null;
      });
      widget.onRemoved?.call();
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  Future<void> _loadReplies(FliqComment c) async {
    try {
      final r = await context.read<FliqApi>().comments(
        widget.video.id,
        parentId: c.id,
      );
      if (mounted) setState(() => c.replies = r);
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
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
    final photo = _photo;
    if ((text.isEmpty && photo == null && _sticker == null) || _sending) {
      return;
    }
    setState(() => _sending = true);
    try {
      final to = _replyTo;
      // Replies stay one level deep: answering a reply goes under its parent.
      final top = to == null ? null : (_parentOf(to) ?? to);
      final body = to != null && to.id != top?.id && !text.startsWith('@')
          ? '@${to.user.username} $text'.trim()
          : text;
      final api = context.read<FliqApi>();
      final photoUrl = photo == null
          ? null
          : await api.uploadCommentPhoto(await commentPhotoFile(photo));
      final c = await api.addComment(
        widget.video.id,
        body,
        parentId: top?.id,
        photoUrl: photoUrl,
        sticker: _sticker,
      );
      if (!mounted) return;
      _input.clear();
      widget.onAdded();
      setState(() {
        _replyTo = null;
        _photo = null;
        _sticker = null;
        _stickersOpen = false;
        if (top == null) {
          _comments = [c, ...?_comments];
        } else {
          top.replyCount += 1;
          top.replies = [...?top.replies, c];
        }
      });
    } on ApiException catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _pickPhoto() async {
    final photo = await commentPhotoPickerOf(context)();
    if (photo == null || !mounted) return;
    setState(() {
      _photo = photo;
      _sticker = null;
      _stickersOpen = false;
    });
  }

  void _toggleStickers() {
    setState(() => _stickersOpen = !_stickersOpen);
    if (_stickersOpen) _focus.unfocus();
  }

  /// One comment row; replies are indented. Tap Reply to answer,
  /// long-press for pin / delete / report.
  Widget _tile(FliqComment c, {bool reply = false}) {
    return Padding(
      padding: EdgeInsets.only(left: reply ? 56 : 0),
      child: ListTile(
        key: Key('comment_${c.id}'),
        titleAlignment: ListTileTitleAlignment.top,
        onLongPress: () => _commentMenu(c),
        leading: Avatar(
          url: c.user.avatarUrl,
          name: c.user.displayName,
          size: reply ? 28 : 36,
        ),
        title: Row(
          children: [
            Flexible(
              child: Text(
                '${c.user.username} · ${timeAgo(c.createdAt)}',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white54, fontSize: 12),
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
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (c.text.isNotEmpty)
              Text(
                c.text,
                style: const TextStyle(color: Colors.white, fontSize: 14),
              ),
            CommentMedia(comment: c),
            GestureDetector(
              key: Key('comment_reply_${c.id}'),
              behavior: HitTestBehavior.opaque,
              onTap: () => _startReply(c),
              child: const Padding(
                padding: EdgeInsets.only(top: 4),
                child: Text(
                  'Reply',
                  style: TextStyle(
                    color: Colors.white54,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ],
        ),
        trailing: InkResponse(
          key: Key('comment_like_${c.id}'),
          onTap: () => _toggleLike(c),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                c.isLiked ? Icons.favorite : Icons.favorite_border,
                size: 18,
                color: c.isLiked ? FliqColors.pink : Colors.white54,
              ),
              if (c.likeCount > 0)
                Text(
                  formatCount(c.likeCount),
                  style: const TextStyle(color: Colors.white54, fontSize: 11),
                ),
            ],
          ),
        ),
      ),
    );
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
                  : ListView(
                      children: [
                        for (final c in comments) ...[
                          _tile(c),
                          for (final r in c.replies ?? const <FliqComment>[])
                            _tile(r, reply: true),
                          if (c.replyCount > (c.replies?.length ?? 0))
                            Padding(
                              padding: const EdgeInsets.only(
                                left: 72,
                                bottom: 6,
                              ),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: TextButton(
                                  key: Key('comment_replies_${c.id}'),
                                  onPressed: () => _loadReplies(c),
                                  style: TextButton.styleFrom(
                                    foregroundColor: Colors.white54,
                                    padding: EdgeInsets.zero,
                                    visualDensity: VisualDensity.compact,
                                  ),
                                  child: Text(
                                    c.replies == null
                                        ? 'View ${c.replyCount} '
                                              '${c.replyCount == 1 ? 'reply' : 'replies'}'
                                        : 'View more replies',
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ],
                    ),
            ),
            const Divider(height: 1, color: Colors.white12),
            if (_replyTo != null)
              Container(
                key: const Key('replying_to'),
                color: Colors.white10,
                padding: const EdgeInsets.fromLTRB(14, 6, 4, 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Replying to @${_replyTo!.user.username}',
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                        ),
                      ),
                    ),
                    IconButton(
                      key: const Key('reply_cancel'),
                      visualDensity: VisualDensity.compact,
                      onPressed: () => setState(() => _replyTo = null),
                      icon: const Icon(Icons.close, size: 18),
                    ),
                  ],
                ),
              ),
            if (_photo != null || _sticker != null)
              CommentAttachment(
                photo: _photo,
                sticker: _sticker,
                onRemove: () => setState(() {
                  _photo = null;
                  _sticker = null;
                }),
              ),
            SafeArea(
              top: false,
              bottom: !_stickersOpen,
              child: Row(
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      child: TextField(
                        key: const Key('comment_input'),
                        controller: _input,
                        focusNode: _focus,
                        style: const TextStyle(color: Colors.white),
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => _send(),
                        decoration: InputDecoration(
                          hintText: _replyTo == null
                              ? 'Add a comment...'
                              : 'Add a reply...',
                          hintStyle: const TextStyle(color: Colors.white38),
                          border: InputBorder.none,
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    key: const Key('comment_photo'),
                    tooltip: 'Add a photo',
                    visualDensity: VisualDensity.compact,
                    onPressed: _sending ? null : _pickPhoto,
                    icon: const Icon(Icons.image_outlined),
                  ),
                  IconButton(
                    key: const Key('comment_stickers'),
                    tooltip: 'Stickers',
                    visualDensity: VisualDensity.compact,
                    onPressed: _sending ? null : _toggleStickers,
                    icon: Icon(
                      _stickersOpen
                          ? Icons.keyboard_alt_outlined
                          : Icons.emoji_emotions_outlined,
                    ),
                  ),
                  if (_sending)
                    const Padding(
                      padding: EdgeInsets.all(14),
                      child: SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  else
                    IconButton(
                      key: const Key('comment_send'),
                      onPressed: _send,
                      icon: const Icon(Icons.send, color: FliqColors.magenta),
                    ),
                ],
              ),
            ),
            if (_stickersOpen)
              StickerPanel(
                onPick: (id) => setState(() {
                  _sticker = id;
                  _photo = null;
                  _stickersOpen = false;
                }),
              ),
          ],
        ),
      ),
    );
  }
}
