import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/agent_api.dart';
import '../../core/data/fliq_api.dart';
import '../../core/models/agent.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import 'agent_chat_screen.dart';
import 'agent_setup_screen.dart';

/// On someone's profile: "Ask (their AI)" when they switched their AI on.
/// On your own: a way into your AI's setup.
class ProfileAgentButton extends StatefulWidget {
  const ProfileAgentButton({
    super.key,
    required this.username,
    this.isMe = false,
  });
  final String username;
  final bool isMe;

  @override
  State<ProfileAgentButton> createState() => _ProfileAgentButtonState();
}

class _ProfileAgentButtonState extends State<ProfileAgentButton> {
  AgentCard? _card;

  @override
  void initState() {
    super.initState();
    if (!widget.isMe) _load();
  }

  Future<void> _load() async {
    try {
      final c = await context.read<FliqApi>().agentCard(widget.username);
      if (mounted) setState(() => _card = c);
    } on ApiException {
      // Leave it out rather than show an error on a profile.
    }
  }

  @override
  Widget build(BuildContext context) {
    // Your own AI lives behind the ✨ button at the top of your profile.
    if (widget.isMe) return const SizedBox.shrink();
    final c = _card;
    if (c == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: InkWell(
        key: const Key('profile_agent'),
        borderRadius: BorderRadius.circular(14),
        onTap: () async {
          await Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => AgentChatScreen(card: c)),
          );
          _load();
        },
        child: Ink(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: FliqColors.purple.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: FliqColors.purple.withValues(alpha: 0.35),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.auto_awesome,
                size: 18,
                color: FliqColors.magenta,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Ask ${c.name}',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    Text(
                      'AI replies, not ${c.ownerName}',
                      style: const TextStyle(
                        fontSize: 12,
                        color: FliqColors.muted,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              const Icon(Icons.chevron_right, size: 18),
            ],
          ),
        ),
      ),
    );
  }
}

/// The ✨ button at the top of your own profile: your AI's setup.
class AgentHeaderButton extends StatelessWidget {
  const AgentHeaderButton({super.key});

  @override
  Widget build(BuildContext context) => IconButton(
    key: const Key('profile_agent_setup'),
    tooltip: 'Your AI',
    icon: const Icon(Icons.auto_awesome_outlined, size: 24),
    onPressed: () => Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => const AgentSetupScreen())),
  );
}
