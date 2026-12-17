import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/auth/auth_state.dart';
import '../../core/config/app_config.dart';
import '../../core/data/fliq_api.dart';
import '../../core/models/inbox.dart';
import '../../core/models/video.dart';
import '../../core/ui/fliq_theme.dart';
import 'format.dart';

/// The public web link of a post.
String videoLink(String videoId) =>
    Uri.parse(AppConfig.siteUrl).resolve('/video/$videoId').toString();

/// Opens another app by link (WhatsApp, Messenger). Returns false when the
/// app isn't installed. Tests replace it.
Future<bool> Function(Uri) openShareApp = (uri) async {
  try {
    return await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {
    return false;
  }
};

/// The phone's own share menu ("More"). Tests replace it.
Future<void> Function(String text) systemShare = (text) async {
  await SharePlus.instance.share(ShareParams(text: text));
};

/// TikTok-style share panel: send to FLIQ chats, then apps and actions.
Future<void> showVideoShareSheet(
  BuildContext context, {
  required FliqVideo video,
  required VoidCallback onRepost,
  VoidCallback? onSaveVideo,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF121218),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    builder: (_) => _ShareSheet(
      video: video,
      onRepost: onRepost,
      onSaveVideo: onSaveVideo,
      api: context.read<FliqApi>(),
      myId: context.read<AuthState>().user?.id,
    ),
  );
}

class _ShareSheet extends StatefulWidget {
  const _ShareSheet({
    required this.video,
    required this.onRepost,
    required this.onSaveVideo,
    required this.api,
    required this.myId,
  });

  final FliqVideo video;
  final VoidCallback onRepost;
  final VoidCallback? onSaveVideo;
  final FliqApi api;
  final String? myId;

  @override
  State<_ShareSheet> createState() => _ShareSheetState();
}

class _ShareSheetState extends State<_ShareSheet> {
  List<ConversationSummary>? _chats;
  final Set<String> _sent = {};
  final Set<String> _sending = {};

  FliqVideo get v => widget.video;
  String get _link => videoLink(v.id);
  String get _text =>
      '${v.caption.isEmpty ? 'Watch this on FLIQ' : v.caption}\n$_link';

  @override
  void initState() {
    super.initState();
    widget.api
        .conversations(myId: widget.myId)
        .then((all) {
          if (!mounted) return;
          setState(
            () => _chats = all
                .where((c) => !c.isGroup && !c.isChannel && c.user != null)
                .take(15)
                .toList(),
          );
        })
        .catchError((Object _) {
          if (mounted) setState(() => _chats = const []);
        });
  }

  void _record(String target) =>
      widget.api.recordShare(v.id, target: target).catchError((Object _) {});

  void _toast(String text) {
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _sendTo(ConversationSummary c) async {
    final username = c.user!.username;
    if (_sent.contains(username) || _sending.contains(username)) return;
    setState(() => _sending.add(username));
    try {
      final n = await widget.api.sendVideoToFriends(v.id, [username]);
      if (!mounted) return;
      setState(() {
        _sending.remove(username);
        if (n > 0) _sent.add(username);
      });
      if (n == 0) _toast("Couldn't send to @$username");
    } catch (_) {
      if (!mounted) return;
      setState(() => _sending.remove(username));
      _toast("Couldn't send to @$username");
    }
  }

  Future<void> _copyLink() async {
    await Clipboard.setData(ClipboardData(text: _link));
    _record('link');
    if (!mounted) return;
    Navigator.of(context).pop();
    _toast('Link copied');
  }

  Future<void> _openApp(Uri app, Uri? web) async {
    _record('external');
    Navigator.of(context).pop();
    if (await openShareApp(app)) return;
    if (web != null && await openShareApp(web)) return;
    await systemShare(_text);
  }

  Future<void> _more() async {
    _record('external');
    Navigator.of(context).pop();
    await systemShare(_text);
  }

  void _showQr() {
    final link = _link;
    Navigator.of(context).pop();
    _record('link');
    showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Scan to watch'),
        content: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
          ),
          child: SizedBox(
            width: 220,
            height: 220,
            child: QrImageView(
              key: const Key('share_qr_code'),
              data: link,
              backgroundColor: Colors.white,
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = Uri.encodeComponent(_text);
    final link = Uri.encodeComponent(_link);
    return SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 10),
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Text(
                'Send to',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
              ),
            ),
            SizedBox(height: 96, child: _friends()),
            const Divider(height: 20, color: Colors.white12),
            SizedBox(
              height: 92,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                children: [
                  _Target(
                    key: const Key('share_copy'),
                    icon: Icons.link_rounded,
                    color: FliqColors.purple,
                    label: 'Copy link',
                    onTap: _copyLink,
                  ),
                  _Target(
                    key: const Key('share_whatsapp'),
                    icon: Icons.chat_rounded,
                    color: const Color(0xFF25D366),
                    label: 'WhatsApp',
                    onTap: () => _openApp(
                      Uri.parse('whatsapp://send?text=$text'),
                      Uri.parse('https://wa.me/?text=$text'),
                    ),
                  ),
                  _Target(
                    key: const Key('share_messenger'),
                    icon: Icons.forum_rounded,
                    color: const Color(0xFF0A7CFF),
                    label: 'Messenger',
                    onTap: () => _openApp(
                      Uri.parse('fb-messenger://share/?link=$link'),
                      null,
                    ),
                  ),
                  _Target(
                    key: const Key('share_qr'),
                    icon: Icons.qr_code_2_rounded,
                    color: Colors.white24,
                    label: 'QR code',
                    onTap: _showQr,
                  ),
                  _Target(
                    key: const Key('share_more'),
                    icon: Icons.more_horiz_rounded,
                    color: Colors.white24,
                    label: 'More',
                    onTap: _more,
                  ),
                ],
              ),
            ),
            SizedBox(
              height: 92,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                children: [
                  _Target(
                    key: const Key('share_repost'),
                    icon: Icons.repeat_rounded,
                    color: v.isReposted ? FliqColors.cyan : Colors.white12,
                    label: v.isReposted ? 'Remove repost' : 'Repost',
                    onTap: () {
                      Navigator.of(context).pop();
                      widget.onRepost();
                    },
                  ),
                  if (widget.onSaveVideo != null)
                    _Target(
                      key: const Key('share_save_video'),
                      icon: Icons.download_rounded,
                      color: Colors.white12,
                      label: 'Save video',
                      onTap: () {
                        Navigator.of(context).pop();
                        widget.onSaveVideo!();
                      },
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Widget _friends() {
    final chats = _chats;
    if (chats == null) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (chats.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(horizontal: 16),
        child: Text(
          'Start a chat in Inbox, and your friends will show up here.',
          style: TextStyle(color: Colors.white60),
        ),
      );
    }
    return ListView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      children: [
        for (final c in chats)
          _FriendButton(
            key: Key('share_friend_${c.user!.username}'),
            chat: c,
            sent: _sent.contains(c.user!.username),
            sending: _sending.contains(c.user!.username),
            onTap: () => _sendTo(c),
          ),
      ],
    );
  }
}

class _FriendButton extends StatelessWidget {
  const _FriendButton({
    super.key,
    required this.chat,
    required this.sent,
    required this.sending,
    required this.onTap,
  });

  final ConversationSummary chat;
  final bool sent;
  final bool sending;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final u = chat.user!;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: SizedBox(
        width: 74,
        child: Column(
          children: [
            Stack(
              children: [
                Avatar(url: u.avatarUrl, name: u.displayName, size: 52),
                if (sent || sending)
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: Container(
                      width: 20,
                      height: 20,
                      decoration: const BoxDecoration(
                        color: FliqColors.pink,
                        shape: BoxShape.circle,
                      ),
                      child: sending
                          ? const Padding(
                              padding: EdgeInsets.all(4),
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(
                              Icons.check,
                              size: 14,
                              color: Colors.white,
                            ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              sent ? 'Sent' : u.displayName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}

class _Target extends StatelessWidget {
  const _Target({
    super.key,
    required this.icon,
    required this.color,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(12),
    child: SizedBox(
      width: 74,
      child: Column(
        children: [
          const SizedBox(height: 4),
          CircleAvatar(
            radius: 25,
            backgroundColor: color,
            child: Icon(icon, color: Colors.white),
          ),
          const SizedBox(height: 6),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12),
          ),
        ],
      ),
    ),
  );
}
