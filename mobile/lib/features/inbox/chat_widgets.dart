import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import '../../core/models/inbox.dart';
import '../../core/networking/api_client.dart';
import '../../core/ui/fliq_theme.dart';
import '../future/capsule_screen.dart';
import '../links/open_link.dart';

/// Quick reactions shown above a long-pressed message.
const chatReactions = ['❤️', '😂', '👍', '😮', '😢', '🔥'];

/// Picks a photo or video from the gallery for a chat (tests provide a fake).
typedef PickChatMedia = Future<XFile?> Function();

PickChatMedia chatMediaPickerOf(BuildContext context) {
  try {
    return Provider.of<PickChatMedia>(context, listen: false);
  } on ProviderNotFoundException {
    return () => ImagePicker().pickMedia(imageQuality: 85, maxWidth: 2048);
  }
}

/// A folder for voice messages before they're sent.
Future<String> chatTempPath(String name) async {
  Directory dir;
  try {
    dir = await getTemporaryDirectory();
  } catch (_) {
    dir = Directory.systemTemp;
  }
  return '${dir.path}/$name';
}

String chatContentType(String path) {
  final ext = path.split('.').last.toLowerCase();
  return switch (ext) {
    'png' => 'image/png',
    'webp' => 'image/webp',
    'gif' => 'image/gif',
    'jpg' || 'jpeg' || 'heic' || 'heif' => 'image/jpeg',
    'mp4' => 'video/mp4',
    'mov' => 'video/quicktime',
    'm4v' => 'video/x-m4v',
    'webm' => 'video/webm',
    'm4a' => 'audio/mp4',
    'aac' => 'audio/aac',
    'mp3' => 'audio/mpeg',
    'wav' => 'audio/wav',
    'ogg' || 'oga' || 'opus' => 'audio/ogg',
    'weba' => 'audio/webm',
    'flac' => 'audio/flac',
    'amr' => 'audio/amr',
    '3gp' || '3gpp' => 'audio/3gpp',
    _ => 'application/octet-stream',
  };
}

Future<UploadFile> uploadFileFromPath(String path) async {
  final file = File(path);
  return UploadFile(
    name: path.split('/').last,
    contentType: chatContentType(path),
    length: await file.length(),
    open: file.openRead,
  );
}

String clockTime(DateTime t) {
  final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
  final m = t.minute.toString().padLeft(2, '0');
  return '$h:$m ${t.hour < 12 ? 'AM' : 'PM'}';
}

/// "online", "last seen 5 minutes ago", "last seen yesterday at 9:12 PM".
String lastSeenText(DateTime? at, {required bool online, DateTime? now}) {
  if (online) return 'online';
  if (at == null) return '';
  final n = now ?? DateTime.now();
  final d = n.difference(at);
  if (d.inMinutes < 1) return 'last seen just now';
  if (d.inMinutes < 60) {
    return 'last seen ${d.inMinutes} minute${d.inMinutes == 1 ? '' : 's'} ago';
  }
  final today = DateTime(n.year, n.month, n.day);
  final day = DateTime(at.year, at.month, at.day);
  if (day == today) return 'last seen today at ${clockTime(at)}';
  if (today.difference(day).inDays == 1) {
    return 'last seen yesterday at ${clockTime(at)}';
  }
  return 'last seen ${at.day}/${at.month}/${at.year}';
}

/// "Today", "Yesterday" or a date, shown between days in a chat.
String dayLabel(DateTime t, {DateTime? now}) {
  final n = now ?? DateTime.now();
  final today = DateTime(n.year, n.month, n.day);
  final day = DateTime(t.year, t.month, t.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Yesterday';
  const months = [
    'January', 'February', 'March', 'April', 'May', 'June', 'July', //
    'August', 'September', 'October', 'November', 'December',
  ];
  return '${months[t.month - 1]} ${t.day}${t.year == n.year ? '' : ', ${t.year}'}';
}

/// One chat bubble: reply preview, photo / video / voice message or text,
/// the time with ✓ / ✓✓ on your own messages, and reactions under it.
class ChatBubble extends StatelessWidget {
  const ChatBubble({
    super.key,
    required this.message,
    required this.mine,
    required this.myId,
    this.seen = false,
    this.onReaction,
    this.onOpenMedia,
    this.onReplyTap,
    this.showSender = false,
  });

  final ChatMessage message;

  /// Group chats show who wrote each message from someone else.
  final bool showSender;
  final bool mine;
  final String? myId;

  /// The other person has read it (✓✓ in colour).
  final bool seen;
  final ValueChanged<String>? onReaction;
  final VoidCallback? onOpenMedia;
  final VoidCallback? onReplyTap;

  @override
  Widget build(BuildContext context) {
    final m = message;
    final maxWidth = MediaQuery.sizeOf(context).width * 0.76;
    if (m.type == 'capsule' && !m.isDeleted) {
      return CapsuleMessageCard(message: m, mine: mine, maxWidth: maxWidth);
    }
    final photo = m.isMedia && (m.type == 'image' || m.type == 'gif');
    final video = m.isMedia && m.type == 'video';
    final voice = m.isMedia && m.type == 'audio';
    final caption = (m.text?.trim().isNotEmpty ?? false) && !m.isDeleted;

    final meta = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (m.editedAt != null)
          const Text(
            'edited  ',
            style: TextStyle(fontSize: 11, color: Colors.white60),
          ),
        Text(
          clockTime(m.createdAt),
          style: const TextStyle(fontSize: 11, color: Colors.white70),
        ),
        if (mine && !m.isDeleted) ...[
          const SizedBox(width: 3),
          Icon(
            m.pending
                ? Icons.schedule_rounded
                : seen
                ? Icons.done_all_rounded
                : Icons.done_rounded,
            key: Key(
              m.pending
                  ? 'tick_pending'
                  : seen
                  ? 'tick_seen'
                  : 'tick_sent',
            ),
            size: 15,
            color: seen ? FliqColors.cyan : Colors.white70,
          ),
        ],
      ],
    );

    final children = <Widget>[
      if (showSender && !mine)
        Padding(
          padding: const EdgeInsets.only(bottom: 2),
          child: Text(
            m.sender.displayName,
            key: const Key('bubble_sender'),
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: senderColor(m.sender.id),
            ),
          ),
        ),
      if (m.forwardedFrom != null && !m.isDeleted)
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Row(
            key: const Key('forwarded_label'),
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.shortcut_rounded,
                size: 14,
                color: Colors.white70,
              ),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  'Forwarded from ${m.forwardedFrom}',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    fontStyle: FontStyle.italic,
                    color: Colors.white70,
                  ),
                ),
              ),
            ],
          ),
        ),
      if (m.replyToText != null)
        GestureDetector(
          onTap: onReplyTap,
          child: Container(
            margin: const EdgeInsets.only(bottom: 6),
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.22),
              borderRadius: BorderRadius.circular(8),
              border: const Border(
                left: BorderSide(color: Colors.white, width: 3),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (m.replyToName != null)
                  Text(
                    m.replyToName!,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                Text(
                  m.replyToText!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, color: Colors.white70),
                ),
              ],
            ),
          ),
        ),
      if (photo)
        GestureDetector(
          onTap: onOpenMedia,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 320),
              child: Image.network(
                m.mediaUrl!,
                key: const Key('chat_photo'),
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const SizedBox(
                  width: 200,
                  height: 140,
                  child: Center(child: Icon(Icons.image_not_supported)),
                ),
              ),
            ),
          ),
        ),
      if (video)
        GestureDetector(
          key: const Key('chat_video'),
          onTap: onOpenMedia,
          child: Container(
            width: 210,
            height: 150,
            decoration: BoxDecoration(
              color: Colors.black45,
              borderRadius: BorderRadius.circular(12),
            ),
            alignment: Alignment.center,
            child: const Icon(
              Icons.play_circle_fill_rounded,
              size: 54,
              color: Colors.white,
            ),
          ),
        ),
      if (voice) VoiceNotePlayer(url: m.mediaUrl!),
      if (!m.isMedia || caption)
        Padding(
          padding: EdgeInsets.only(top: m.isMedia ? 6 : 0),
          child: Text(
            m.isMedia ? m.text!.trim() : m.displayText,
            style: TextStyle(
              fontSize: 15,
              height: 1.3,
              fontStyle: m.isDeleted ? FontStyle.italic : null,
              color: m.isDeleted ? Colors.white60 : Colors.white,
            ),
          ),
        ),
      if (!m.isDeleted && _portalUri(m.text) != null)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: ActionChip(
            key: Key('msg_portal_${m.id}'),
            avatar: Icon(
              switch (_portalUri(m.text)!.pathSegments.first) {
                'e' => Icons.event_rounded,
                'o' => Icons.handshake_outlined,
                _ => Icons.blur_circular_rounded,
              },
              size: 16,
            ),
            label: Text(switch (_portalUri(m.text)!.pathSegments.first) {
              'j' => 'Open journey',
              'e' => 'Open event',
              'o' => 'Open listing',
              _ => 'Open portal',
            }),
            visualDensity: VisualDensity.compact,
            onPressed: () => openFliqLink(context, _portalUri(m.text)!),
          ),
        ),
    ];

    final bubble = Container(
      constraints: BoxConstraints(maxWidth: maxWidth),
      padding: EdgeInsets.fromLTRB(
        photo || video ? 4 : 12,
        photo || video ? 4 : 8,
        photo || video ? 4 : 10,
        6,
      ),
      decoration: BoxDecoration(
        gradient: mine
            ? const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF7C3AED), Color(0xFFC026D3)],
              )
            : null,
        color: mine ? null : const Color(0xFF1E1E28),
        borderRadius: BorderRadius.only(
          topLeft: const Radius.circular(18),
          topRight: const Radius.circular(18),
          bottomLeft: Radius.circular(mine ? 18 : 6),
          bottomRight: Radius.circular(mine ? 6 : 18),
        ),
        border: mine ? null : Border.all(color: const Color(0x14FFFFFF)),
      ),
      child: Opacity(
        opacity: m.pending ? 0.7 : 1,
        child: IntrinsicWidth(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              ...children,
              Padding(
                padding: const EdgeInsets.only(top: 3, right: 2),
                child: Align(alignment: Alignment.centerRight, child: meta),
              ),
            ],
          ),
        ),
      ),
    );

    final groups = m.reactionGroups;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Column(
          crossAxisAlignment: mine
              ? CrossAxisAlignment.end
              : CrossAxisAlignment.start,
          children: [
            bubble,
            if (groups.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Wrap(
                  spacing: 4,
                  children: [
                    for (final e in groups.entries)
                      GestureDetector(
                        key: Key('reaction_${e.key}'),
                        onTap: () => onReaction?.call(e.key),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: e.value.contains(myId)
                                ? FliqColors.purple.withValues(alpha: 0.45)
                                : const Color(0xFF26262F),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: const Color(0x22FFFFFF)),
                          ),
                          child: Text(
                            e.value.length > 1
                                ? '${e.key} ${e.value.length}'
                                : e.key,
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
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

/// "A time capsule opened": a FLIQ FUTURE capsule delivered into the chat.
class CapsuleMessageCard extends StatelessWidget {
  const CapsuleMessageCard({
    super.key,
    required this.message,
    required this.mine,
    required this.maxWidth,
  });

  final ChatMessage message;
  final bool mine;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final id = message.capsuleId;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        key: Key('capsule_message_${message.id}'),
        constraints: BoxConstraints(maxWidth: maxWidth),
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          gradient: FliqColors.brandGradient,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.lock_open_rounded, color: Colors.white, size: 18),
                SizedBox(width: 6),
                Text(
                  'A time capsule opened',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              message.text ?? '',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            if (id != null)
              FilledButton.tonal(
                key: Key('capsule_message_open_${message.id}'),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => CapsuleScreen(capsuleId: id),
                  ),
                ),
                child: Text(mine ? 'See it' : 'Open it'),
              )
            else
              const Text(
                'This capsule was deleted.',
                style: TextStyle(color: Colors.white70),
              ),
          ],
        ),
      ),
    );
  }
}

/// Plays a voice message (only loads it when you press play).
class VoiceNotePlayer extends StatefulWidget {
  const VoiceNotePlayer({super.key, required this.url});
  final String url;

  @override
  State<VoiceNotePlayer> createState() => _VoiceNotePlayerState();
}

class _VoiceNotePlayerState extends State<VoiceNotePlayer> {
  VideoPlayerController? _player;
  bool _loading = false;

  @override
  void dispose() {
    _player?.dispose();
    super.dispose();
  }

  Future<void> _toggle() async {
    var p = _player;
    if (p == null) {
      setState(() => _loading = true);
      p = VideoPlayerController.networkUrl(Uri.parse(widget.url));
      try {
        await p.initialize();
      } catch (_) {
        await p.dispose();
        if (mounted) setState(() => _loading = false);
        return;
      }
      p.addListener(() {
        if (mounted) setState(() {});
      });
      if (!mounted) return p.dispose();
      setState(() {
        _player = p;
        _loading = false;
      });
    }
    final v = p.value;
    if (v.isPlaying) {
      await p.pause();
    } else {
      if (v.position >= v.duration) await p.seekTo(Duration.zero);
      await p.play();
    }
  }

  String _fmt(Duration d) =>
      '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final v = _player?.value;
    final playing = v?.isPlaying ?? false;
    final total = v?.duration ?? Duration.zero;
    final pos = v?.position ?? Duration.zero;
    final progress = total.inMilliseconds == 0
        ? 0.0
        : (pos.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0);
    return SizedBox(
      width: 210,
      child: Row(
        children: [
          GestureDetector(
            key: const Key('voice_play'),
            onTap: _toggle,
            child: Container(
              width: 38,
              height: 38,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white,
              ),
              alignment: Alignment.center,
              child: _loading
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: FliqColors.purple,
                      ),
                    )
                  : Icon(
                      playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                      color: FliqColors.purple,
                    ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // A simple waveform look that fills as it plays.
                SizedBox(
                  height: 22,
                  child: Builder(
                    builder: (context) {
                      const bars = 22;
                      return Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          for (var i = 0; i < bars; i++)
                            Container(
                              width: 3,
                              height: 6.0 + ((i * 7) % 13) + (i.isEven ? 3 : 0),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(2),
                                color: i / bars <= progress && progress > 0
                                    ? Colors.white
                                    : Colors.white38,
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ),
                Text(
                  v == null
                      ? 'Voice message'
                      : _fmt(playing || pos > Duration.zero ? pos : total),
                  style: const TextStyle(fontSize: 11, color: Colors.white70),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A steady colour per person for names in group chats.
Color senderColor(String id) {
  const colors = [
    Color(0xFFFF8FB1),
    Color(0xFF7DD3FC),
    Color(0xFFA78BFA),
    Color(0xFFFCD34D),
    Color(0xFF6EE7B7),
    Color(0xFFFDA4AF),
  ];
  return colors[id.codeUnits.fold<int>(0, (a, b) => a + b) % colors.length];
}

/// What to do with a long-pressed message.
enum MessageAction {
  reply,
  copy,
  translate,
  forward,
  pin,
  unpin,
  edit,
  delete,
  report,
}

/// The long-press menu: a row of reactions, then the actions that fit.
/// Returns a reaction emoji (String) or a [MessageAction].
Future<Object?> showMessageMenu(
  BuildContext context, {
  required ChatMessage message,
  required bool mine,
  bool canPin = false,
  bool isPinned = false,
}) {
  final canEdit =
      mine &&
      message.type == 'text' &&
      !message.isDeleted &&
      message.sharedCaption == null &&
      DateTime.now().difference(message.createdAt).inHours < 48;
  final hasText = !message.isDeleted && (message.text?.isNotEmpty ?? false);
  return showModalBottomSheet<Object>(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF15151D),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (sheet) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!message.isDeleted)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 16, 12, 6),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    for (final e in chatReactions)
                      GestureDetector(
                        key: Key('react_$e'),
                        onTap: () => Navigator.of(sheet).pop(e),
                        child: Container(
                          width: 46,
                          height: 46,
                          alignment: Alignment.center,
                          decoration: const BoxDecoration(
                            shape: BoxShape.circle,
                            color: Color(0xFF23232D),
                          ),
                          child: Text(e, style: const TextStyle(fontSize: 24)),
                        ),
                      ),
                  ],
                ),
              ),
            if (!message.isDeleted)
              ListTile(
                key: const Key('msg_reply'),
                leading: const Icon(Icons.reply_rounded),
                title: const Text('Reply'),
                onTap: () => Navigator.of(sheet).pop(MessageAction.reply),
              ),
            if (hasText)
              ListTile(
                key: const Key('msg_copy'),
                leading: const Icon(Icons.copy_rounded),
                title: const Text('Copy'),
                onTap: () => Navigator.of(sheet).pop(MessageAction.copy),
              ),
            if (hasText || (!message.isDeleted && message.type == 'audio'))
              ListTile(
                key: const Key('msg_translate'),
                leading: const Icon(Icons.translate_rounded),
                title: Text(
                  message.type == 'audio'
                      ? 'Write out and translate'
                      : 'Translate',
                ),
                onTap: () => Navigator.of(sheet).pop(MessageAction.translate),
              ),
            if (!message.isDeleted)
              ListTile(
                key: const Key('msg_forward'),
                leading: const Icon(Icons.shortcut_rounded),
                title: const Text('Forward'),
                onTap: () => Navigator.of(sheet).pop(MessageAction.forward),
              ),
            if (canPin && !message.isDeleted)
              ListTile(
                key: const Key('msg_pin'),
                leading: Icon(
                  isPinned ? Icons.push_pin_outlined : Icons.push_pin_rounded,
                ),
                title: Text(isPinned ? 'Unpin' : 'Pin'),
                onTap: () => Navigator.of(sheet)
                    .pop(isPinned ? MessageAction.unpin : MessageAction.pin),
              ),
            if (canEdit)
              ListTile(
                key: const Key('msg_edit'),
                leading: const Icon(Icons.edit_outlined),
                title: const Text('Edit'),
                onTap: () => Navigator.of(sheet).pop(MessageAction.edit),
              ),
            if (mine && !message.isDeleted)
              ListTile(
                key: const Key('msg_delete'),
                leading: const Icon(
                  Icons.delete_outline_rounded,
                  color: Colors.redAccent,
                ),
                title: const Text(
                  'Delete for everyone',
                  style: TextStyle(color: Colors.redAccent),
                ),
                onTap: () => Navigator.of(sheet).pop(MessageAction.delete),
              ),
            if (!mine && !message.isDeleted)
              ListTile(
                key: const Key('msg_report'),
                leading: const Icon(Icons.flag_outlined),
                title: const Text('Report'),
                onTap: () => Navigator.of(sheet).pop(MessageAction.report),
              ),
            const SizedBox(height: 6),
          ],
        ),
      ),
    ),
  );
}

Future<void> copyMessage(BuildContext context, ChatMessage m) async {
  await Clipboard.setData(ClipboardData(text: m.text ?? ''));
  if (context.mounted) {
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Copied')));
  }
}

/// A photo full screen (pinch to zoom), or a video that plays.
class ChatMediaScreen extends StatefulWidget {
  const ChatMediaScreen({super.key, required this.message});
  final ChatMessage message;

  @override
  State<ChatMediaScreen> createState() => _ChatMediaScreenState();
}

class _ChatMediaScreenState extends State<ChatMediaScreen> {
  VideoPlayerController? _video;

  @override
  void initState() {
    super.initState();
    if (widget.message.type == 'video') {
      final v = VideoPlayerController.networkUrl(
        Uri.parse(widget.message.mediaUrl!),
      );
      _video = v;
      v
          .initialize()
          .then((_) {
            if (mounted) {
              setState(() {});
              v.play();
            }
          })
          .catchError((Object _) {});
    }
  }

  @override
  void dispose() {
    _video?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final v = _video;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(backgroundColor: Colors.black),
      body: Center(
        child: v == null
            ? InteractiveViewer(child: Image.network(widget.message.mediaUrl!))
            : v.value.isInitialized
            ? GestureDetector(
                onTap: () =>
                    setState(() => v.value.isPlaying ? v.pause() : v.play()),
                child: AspectRatio(
                  aspectRatio: v.value.aspectRatio,
                  child: VideoPlayer(v),
                ),
              )
            : const CircularProgressIndicator(),
      ),
    );
  }
}

final _portalLink = RegExp(
  r'https://(?:www\.)?fliqapp\.app/[pjeo]/[A-Za-z0-9]{4,20}(?:\?[A-Za-z0-9=&_.-]*)?',
);

/// A FLIQ PORTALS link (portal or journey) in a message, if there is one.
Uri? _portalUri(String? text) {
  final m = _portalLink.firstMatch(text ?? '');
  return m == null ? null : Uri.tryParse(m.group(0)!);
}
