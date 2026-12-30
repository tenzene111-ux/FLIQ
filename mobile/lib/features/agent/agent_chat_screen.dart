import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/agent_api.dart';
import '../../core/data/fliq_api.dart';
import '../../core/models/agent.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import '../discover/video_list_screen.dart';
import '../feed/format.dart';
import '../inbox/chat_screen.dart';

/// Chat with a creator's AI. Every reply is marked as AI, and the top of the
/// screen says plainly that this isn't the person.
class AgentChatScreen extends StatefulWidget {
  const AgentChatScreen({super.key, required this.card});
  final AgentCard card;

  @override
  State<AgentChatScreen> createState() => _AgentChatScreenState();
}

class _AgentChatScreenState extends State<AgentChatScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  List<AgentMessage>? _messages;
  late int _freeLeft = widget.card.freeLeft;
  bool _sending = false;
  String? _error;

  FliqApi get _api => context.read<FliqApi>();
  AgentCard get c => widget.card;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final m = await _api.agentChat(c.ownerUsername);
      if (mounted) setState(() => _messages = m);
      _toEnd();
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _toEnd() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (_scroll.hasClients) {
      _scroll.jumpTo(_scroll.position.maxScrollExtent);
    }
  });

  void _say(String t) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  Future<void> _ask([String? preset]) async {
    final q = (preset ?? _input.text).trim();
    if (q.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      final (added, free) = await _api.agentAsk(c.ownerUsername, q);
      if (!mounted) return;
      _input.clear();
      setState(() {
        _messages = [...?_messages, ...added];
        _freeLeft = free;
      });
      _toEnd();
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.statusCode == 402) {
        await showDialog<void>(
          context: context,
          builder: (d) => AlertDialog(
            key: const Key('agent_out_of_free'),
            title: const Text('Out of free questions'),
            content: Text(
              '${e.message} You can also message ${c.ownerName} for free.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(d),
                child: const Text('OK'),
              ),
            ],
          ),
        );
      } else {
        _say(e.message);
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _messageThePerson() async {
    try {
      final id = await _api.conversationWith(c.ownerUsername);
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ChatScreen(
            conversationId: id,
            title: c.ownerName,
            username: c.ownerUsername,
            avatarUrl: c.ownerAvatarUrl,
          ),
        ),
      );
    } on ApiException catch (e) {
      _say(e.message);
    }
  }

  Future<void> _clear() async {
    try {
      await _api.agentClearChat(c.ownerUsername);
      if (mounted) setState(() => _messages = []);
    } on ApiException catch (e) {
      _say(e.message);
    }
  }

  void _openVideo(AgentVideo v) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => VideoListScreen(
        title: c.ownerName,
        load: (api) async => [await api.video(v.id)],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final msgs = _messages;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Row(
          children: [
            Avatar(url: c.ownerAvatarUrl, name: c.ownerName, size: 34),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    c.name,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Text(
                    'AI representative',
                    style: TextStyle(fontSize: 12, color: FliqColors.muted),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          PopupMenuButton<String>(
            key: const Key('agent_chat_more'),
            onSelected: (v) => v == 'clear' ? _clear() : _messageThePerson(),
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'message',
                child: Text('Message ${c.ownerName}'),
              ),
              const PopupMenuItem(
                value: 'clear',
                key: Key('agent_chat_clear'),
                child: Text('Delete this chat'),
              ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          Container(
            key: const Key('agent_disclosure'),
            width: double.infinity,
            margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: FliqColors.purple.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: FliqColors.purple.withValues(alpha: 0.35),
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(
                  Icons.auto_awesome,
                  size: 18,
                  color: FliqColors.magenta,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'You\'re talking to an AI, not ${c.ownerName}. It only '
                    'knows what ${c.ownerName} chose to share and can make '
                    'mistakes. ${c.ownerName} can read this chat.',
                    style: const TextStyle(fontSize: 13, height: 1.35),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: msgs == null
                ? (_error != null
                      ? EmptyState(
                          icon: Icons.cloud_off,
                          title: 'Couldn\'t load the chat',
                          message: _error,
                          actionLabel: 'Try again',
                          onAction: _load,
                        )
                      : const Center(child: CircularProgressIndicator()))
                : ListView(
                    controller: _scroll,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    children: [
                      if (c.greeting.isNotEmpty)
                        _Bubble(
                          message: AgentMessage(
                            id: 'greeting',
                            role: 'agent',
                            text: c.greeting,
                            kind: 'notice',
                            label: 'AI · greeting',
                            videos: const [],
                            paid: false,
                            createdAt: DateTime.now(),
                          ),
                          onVideo: _openVideo,
                        ),
                      if (msgs.isEmpty) ...[
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final q in const [
                              'What kind of videos do you post?',
                              'Which video should I watch first?',
                              'When do you post?',
                            ])
                              ActionChip(
                                key: Key('agent_suggest_$q'),
                                label: Text(q),
                                onPressed: c.canAsk ? () => _ask(q) : null,
                              ),
                          ],
                        ),
                      ],
                      for (final m in msgs)
                        _Bubble(message: m, onVideo: _openVideo),
                      const SizedBox(height: 12),
                    ],
                  ),
          ),
          SafeArea(
            top: false,
            child: !c.canAsk
                ? Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      c.reason ?? 'You can\'t ask this AI.',
                      key: const Key('agent_cant_ask'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: FliqColors.muted),
                    ),
                  )
                : Padding(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _freeLeft > 0
                              ? '$_freeLeft free AI answers left today'
                              : 'Free answers used today · ${c.coinPrice} coin each',
                          key: const Key('agent_free_left'),
                          style: const TextStyle(
                            fontSize: 12,
                            color: FliqColors.muted2,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                key: const Key('agent_input'),
                                controller: _input,
                                maxLength: 500,
                                minLines: 1,
                                maxLines: 4,
                                textInputAction: TextInputAction.send,
                                onSubmitted: (_) => _ask(),
                                decoration: InputDecoration(
                                  hintText: 'Ask ${c.name}…',
                                  counterText: '',
                                  isDense: true,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            IconButton.filled(
                              key: const Key('agent_send'),
                              onPressed: _sending ? null : _ask,
                              icon: _sending
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.arrow_upward),
                            ),
                          ],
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

/// One message. AI replies always show their label.
class AgentBubble extends StatelessWidget {
  const AgentBubble({super.key, required this.message, this.onVideo});
  final AgentMessage message;
  final void Function(AgentVideo)? onVideo;

  @override
  Widget build(BuildContext context) =>
      _Bubble(message: message, onVideo: onVideo);
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.message, this.onVideo});
  final AgentMessage message;
  final void Function(AgentVideo)? onVideo;

  @override
  Widget build(BuildContext context) {
    final m = message;
    final ai = m.fromAI;
    return Align(
      alignment: ai ? Alignment.centerLeft : Alignment.centerRight,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.8,
        ),
        child: Container(
          key: Key('agent_msg_${m.id}'),
          margin: const EdgeInsets.symmetric(vertical: 5),
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          decoration: BoxDecoration(
            color: ai ? FliqColors.surface3 : null,
            gradient: ai ? null : FliqColors.brandGradient,
            borderRadius: BorderRadius.circular(16),
            border: ai
                ? Border.all(color: FliqColors.purple.withValues(alpha: 0.35))
                : null,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (ai)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.auto_awesome,
                        size: 13,
                        color: FliqColors.magenta,
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          m.label ?? 'AI-generated',
                          key: Key('agent_label_${m.id}'),
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: FliqColors.magenta,
                          ),
                        ),
                      ),
                      if (m.paid) ...[
                        const SizedBox(width: 6),
                        const Text(
                          '· 1 coin',
                          style: TextStyle(
                            fontSize: 11,
                            color: FliqColors.muted2,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              Text(m.text, style: const TextStyle(height: 1.35)),
              for (final v in m.videos)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: InkWell(
                    key: Key('agent_video_${v.id}'),
                    onTap: onVideo == null ? null : () => onVideo!(v),
                    borderRadius: BorderRadius.circular(10),
                    child: Row(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: Image.network(
                            v.thumbnailUrl,
                            width: 40,
                            height: 54,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => Container(
                              width: 40,
                              height: 54,
                              color: FliqColors.surface2,
                              child: const Icon(
                                Icons.play_arrow,
                                color: FliqColors.muted,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            v.caption.isEmpty ? 'Watch video' : v.caption,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const Icon(Icons.chevron_right, size: 18),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
