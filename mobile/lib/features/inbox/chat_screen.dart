import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/auth/auth_state.dart';
import '../../core/data/fliq_api.dart';
import '../../core/models/inbox.dart';
import '../../core/networking/api_exception.dart';
import '../../core/realtime/live_updates.dart';
import '../feed/format.dart';
import '../profile/profile_screen.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/safety.dart';

/// One conversation. New messages appear the moment they're sent when live
/// updates work; otherwise the screen checks every few seconds.
class ChatScreen extends StatefulWidget {
  const ChatScreen({
    super.key,
    required this.conversationId,
    required this.title,
    this.username,
    this.avatarUrl,
  });

  final String conversationId;
  final String title;

  /// The other person in a one-to-one chat (opens their profile).
  final String? username;
  final String? avatarUrl;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _input = TextEditingController();
  List<ChatMessage> _messages = [];
  bool _loading = true;
  bool _sending = false;
  String? _error;
  StreamSubscription<LiveSignal>? _sub;
  Timer? _timer;
  DateTime _lastLoad = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void initState() {
    super.initState();
    _load();
    final live = context.read<LiveUpdates?>();
    _sub = live?.signals.listen((s) {
      if (s.event == 'message' && s.conversationId == widget.conversationId) {
        _load();
      }
    });
    // Backup check: every 5 s without live updates, every 30 s with them.
    _timer = Timer.periodic(const Duration(seconds: 5), (_) {
      final wait = (live?.live ?? false) ? 30 : 5;
      if (DateTime.now().difference(_lastLoad).inSeconds >= wait - 1) _load();
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    _timer?.cancel();
    _input.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    _lastLoad = DateTime.now();
    final api = context.read<FliqApi>();
    try {
      final messages = await api.messages(widget.conversationId);
      if (!mounted) return;
      final hadNew =
          messages.isNotEmpty &&
          (_messages.isEmpty || messages.last.id != _messages.last.id);
      setState(() {
        _messages = messages;
        _loading = false;
        _error = null;
      });
      if (hadNew) {
        await api.markConversationRead(widget.conversationId);
        if (mounted) context.read<LiveUpdates?>()?.refreshCounts();
      }
    } on ApiException catch (e) {
      if (mounted && _loading) {
        setState(() {
          _loading = false;
          _error = e.message;
        });
      }
    }
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      final message = await context.read<FliqApi>().sendMessage(
        widget.conversationId,
        text,
      );
      if (!mounted) return;
      _input.clear();
      setState(() {
        if (!_messages.any((m) => m.id == message.id)) _messages.add(message);
      });
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// Report or block the other person in a one-to-one chat.
  Future<void> _openSafety(String? myId) async {
    final username = widget.username!;
    String? otherId;
    for (final m in _messages) {
      if (m.sender.id != myId) {
        otherId = m.sender.id;
        break;
      }
    }
    if (otherId == null) {
      // No message from them yet: blocking is all that makes sense.
      if (await confirmBlock(context, username) && mounted) {
        Navigator.of(context).pop();
      }
      return;
    }
    await showUserSafetySheet(
      context,
      userId: otherId,
      username: username,
      onBlocked: () {
        if (mounted) Navigator.of(context).pop();
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final myId = context.select<AuthState, String?>((a) => a.user?.id);
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.black,
        titleSpacing: 0,
        title: InkWell(
          onTap: widget.username == null
              ? null
              : () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => ProfileScreen(username: widget.username!),
                  ),
                ),
          child: Row(
            children: [
              Avatar(url: widget.avatarUrl, name: widget.title, size: 32),
              const SizedBox(width: 10),
              Flexible(
                child: Text(widget.title, overflow: TextOverflow.ellipsis),
              ),
            ],
          ),
        ),
        actions: [
          if (widget.username != null)
            IconButton(
              key: const Key('chat_more'),
              tooltip: 'More',
              icon: const Icon(Icons.more_vert),
              onPressed: () => _openSafety(myId),
            ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                ? Center(child: Text(_error!))
                : _messages.isEmpty
                ? const Center(
                    child: Text(
                      'Say hi 👋',
                      style: TextStyle(color: Colors.white54),
                    ),
                  )
                : ListView.builder(
                    key: const Key('chat_list'),
                    reverse: true,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    itemCount: _messages.length,
                    itemBuilder: (_, i) {
                      final m = _messages[_messages.length - 1 - i];
                      final mine = m.sender.id == myId;
                      return GestureDetector(
                        key: Key('bubble_${m.id}'),
                        onLongPress: mine || m.isDeleted
                            ? null
                            : () => showReportSheet(
                                context,
                                targetType: 'message',
                                targetId: m.id,
                                title: 'Report message',
                              ),
                        child: _Bubble(message: m, mine: mine),
                      );
                    },
                  ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 6, 8),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('chat_input'),
                      controller: _input,
                      minLines: 1,
                      maxLines: 4,
                      maxLength: 2000,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(
                        hintText: 'Send a message...',
                        counterText: '',
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.all(Radius.circular(22)),
                        ),
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 10,
                        ),
                      ),
                      onSubmitted: (_) => _send(),
                    ),
                  ),
                  IconButton(
                    key: const Key('chat_send'),
                    onPressed: _sending ? null : _send,
                    icon: const Icon(Icons.send, color: FliqColors.magenta),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.message, required this.mine});
  final ChatMessage message;
  final bool mine;

  @override
  Widget build(BuildContext context) {
    final showImage =
        !message.isDeleted &&
        message.mediaUrl != null &&
        (message.type == 'image' || message.type == 'gif');
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 3),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.75,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: mine ? FliqColors.magenta : const Color(0xFF2A2A2A),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (message.replyToText != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  '↩ ${message.replyToText}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
              ),
            if (showImage)
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Image.network(
                  message.mediaUrl!,
                  errorBuilder: (_, _, _) => const Text('Photo'),
                ),
              )
            else
              Text(
                message.displayText,
                style: TextStyle(
                  fontStyle: message.isDeleted ? FontStyle.italic : null,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
