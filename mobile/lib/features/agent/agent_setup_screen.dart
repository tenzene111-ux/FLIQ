import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/agent_api.dart';
import '../../core/data/fliq_api.dart';
import '../../core/models/agent.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import '../feed/format.dart';
import 'agent_chat_screen.dart';

/// Your AI representative: set it up, approve answers, read its chats, and
/// switch it off. It's off until you turn it on.
class AgentSetupScreen extends StatefulWidget {
  const AgentSetupScreen({super.key});

  @override
  State<AgentSetupScreen> createState() => _AgentSetupScreenState();
}

class _AgentSetupScreenState extends State<AgentSetupScreen> {
  AgentDashboard? _d;
  String? _error;
  bool _busy = false;

  FliqApi get _api => context.read<FliqApi>();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final d = await _api.agentDashboard();
      if (mounted) {
        setState(() {
          _d = d;
          _error = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _say(String t) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  Future<void> _update(Map<String, Object?> changes, {String? done}) async {
    setState(() => _busy = true);
    try {
      final d = await _api.agentUpdate(changes);
      if (!mounted) return;
      setState(() => _d = d);
      if (done != null) _say(done);
    } on ApiException catch (e) {
      _say(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _d;
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Your AI (FLIQ AGENT)'),
          bottom: d == null
              ? null
              : const TabBar(
                  tabs: [
                    Tab(key: Key('agent_tab_setup'), text: 'Setup'),
                    Tab(key: Key('agent_tab_answers'), text: 'Answers'),
                    Tab(key: Key('agent_tab_chats'), text: 'Chats'),
                  ],
                ),
        ),
        body: d == null
            ? (_error != null
                  ? EmptyState(
                      icon: Icons.cloud_off,
                      title: 'Couldn\'t load your AI',
                      message: _error,
                      actionLabel: 'Try again',
                      onAction: _load,
                    )
                  : const SkeletonList())
            : TabBarView(
                children: [
                  _SetupTab(d: d, busy: _busy, update: _update),
                  _AnswersTab(d: d, reload: _load),
                  const _ChatsTab(),
                ],
              ),
      ),
    );
  }
}

class _SetupTab extends StatefulWidget {
  const _SetupTab({required this.d, required this.busy, required this.update});
  final AgentDashboard d;
  final bool busy;
  final Future<void> Function(Map<String, Object?>, {String? done}) update;

  @override
  State<_SetupTab> createState() => _SetupTabState();
}

class _SetupTabState extends State<_SetupTab> {
  late final _name = TextEditingController(text: widget.d.agent.name);
  late final _greeting = TextEditingController(text: widget.d.agent.greeting);
  late final _personality = TextEditingController(
    text: widget.d.agent.personality,
  );
  late final _notes = TextEditingController(text: widget.d.agent.notes);
  final _try = TextEditingController();
  AgentMessage? _tried;
  bool _trying = false;

  @override
  void dispose() {
    for (final c in [_name, _greeting, _personality, _notes, _try]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _saveTexts() async {
    await widget.update({
      'name': _name.text,
      'greeting': _greeting.text,
      'personality': _personality.text,
      'notes': _notes.text,
    }, done: 'Saved');
    if (mounted) _name.text = widget.d.agent.name;
  }

  Future<void> _tryIt() async {
    final q = _try.text.trim();
    if (q.isEmpty) return;
    setState(() => _trying = true);
    try {
      final r = await context.read<FliqApi>().agentTry(q);
      if (mounted) setState(() => _tried = r);
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    } finally {
      if (mounted) setState(() => _trying = false);
    }
  }

  Future<void> _chooseVideos() async {
    final picked = await showModalBottomSheet<List<String>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _VideoPicker(start: widget.d.agent.videoIds),
    );
    if (picked != null) await widget.update({'videoIds': picked});
  }

  @override
  void didUpdateWidget(covariant _SetupTab old) {
    super.didUpdateWidget(old);
    if (old.d.agent.name != widget.d.agent.name) {
      _name.text = widget.d.agent.name;
    }
  }

  Widget _heading(String t) => Padding(
    padding: const EdgeInsets.fromLTRB(0, 20, 0, 6),
    child: Text(
      t,
      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final d = widget.d;
    final a = d.agent;
    final off = widget.busy;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      children: [
        SwitchListTile(
          key: const Key('agent_enabled'),
          contentPadding: EdgeInsets.zero,
          title: Text(
            a.enabled ? '${a.name} is on' : 'Your AI is off',
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          subtitle: Text(
            a.enabled
                ? 'It answers questions on your profile, always labelled as AI.'
                : 'Turn it on to let it answer questions about you on your profile.',
          ),
          value: a.enabled,
          onChanged: off ? null : (v) => widget.update({'enabled': v}),
        ),
        Container(
          key: const Key('agent_stats'),
          margin: const EdgeInsets.only(top: 8),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: FliqColors.surface2,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: FliqColors.border),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _Stat(d.conversations, 'chats'),
              _Stat(d.questionsThisWeek, 'questions\nthis week'),
              _Stat(d.approvedThisWeek, 'your answers\nused'),
            ],
          ),
        ),
        if (!d.aiAvailable)
          const Padding(
            padding: EdgeInsets.only(top: 10),
            child: Text(
              'AI answers are paused on FLIQ right now. Your approved answers still work.',
              style: TextStyle(color: FliqColors.warning, fontSize: 13),
            ),
          ),
        _heading('Who it is'),
        TextField(
          key: const Key('agent_name'),
          controller: _name,
          maxLength: 40,
          decoration: const InputDecoration(
            labelText: 'Name',
            helperText: 'Always ends in "AI"',
          ),
        ),
        TextField(
          key: const Key('agent_greeting'),
          controller: _greeting,
          maxLength: 200,
          decoration: const InputDecoration(labelText: 'Greeting'),
        ),
        TextField(
          key: const Key('agent_personality'),
          controller: _personality,
          maxLength: 500,
          maxLines: 3,
          minLines: 1,
          decoration: const InputDecoration(
            labelText: 'Personality',
            hintText: 'e.g. Cheerful, loves food puns, keeps it short',
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            for (final s in agentStyles)
              ChoiceChip(
                key: Key('agent_style_$s'),
                label: Text(agentStyleLabel[s] ?? s),
                selected: a.style == s,
                onSelected: off ? null : (_) => widget.update({'style': s}),
              ),
          ],
        ),
        _heading('What it knows'),
        const Text(
          'Only what you choose here. It never sees your messages, email, '
          'phone, money or private videos.',
          style: TextStyle(color: FliqColors.muted, fontSize: 13),
        ),
        SwitchListTile(
          key: const Key('agent_know_profile'),
          contentPadding: EdgeInsets.zero,
          title: const Text('My public profile'),
          subtitle: const Text('Name, username, bio and counts'),
          value: a.knowProfile,
          onChanged: off ? null : (v) => widget.update({'knowProfile': v}),
        ),
        SwitchListTile(
          key: const Key('agent_know_videos'),
          contentPadding: EdgeInsets.zero,
          title: const Text('My public videos'),
          subtitle: Text(
            a.videoIds.isEmpty
                ? 'All of them'
                : '${a.videoIds.length} chosen by you',
          ),
          value: a.knowVideos,
          onChanged: off ? null : (v) => widget.update({'knowVideos': v}),
        ),
        if (a.knowVideos)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const Key('agent_choose_videos'),
              onPressed: off ? null : _chooseVideos,
              icon: const Icon(Icons.video_library_outlined, size: 18),
              label: const Text('Choose videos'),
            ),
          ),
        SwitchListTile(
          key: const Key('agent_recommend'),
          contentPadding: EdgeInsets.zero,
          title: const Text('Recommend my videos in answers'),
          value: a.recommend,
          onChanged: off ? null : (v) => widget.update({'recommend': v}),
        ),
        TextField(
          key: const Key('agent_notes'),
          controller: _notes,
          maxLength: 2000,
          maxLines: 5,
          minLines: 2,
          decoration: const InputDecoration(
            labelText: 'Things it may share',
            hintText:
                'e.g. I post cooking videos every Friday. Collabs: message me.',
          ),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton(
            key: const Key('agent_save'),
            onPressed: off ? null : _saveTexts,
            child: const Text('Save'),
          ),
        ),
        _heading('Who can ask'),
        for (final aud in agentAudiences)
          ListTile(
            key: Key('agent_audience_$aud'),
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              a.audience == aud
                  ? Icons.radio_button_checked
                  : Icons.radio_button_unchecked,
              color: a.audience == aud ? FliqColors.magenta : null,
            ),
            title: Text(agentAudienceLabel[aud] ?? aud),
            onTap: off ? null : () => widget.update({'audience': aud}),
          ),
        SwitchListTile(
          key: const Key('agent_offline_only'),
          contentPadding: EdgeInsets.zero,
          title: const Text('Only answer while I\'m offline'),
          subtitle: const Text(
            'When you\'re on FLIQ, people are asked to message you instead',
          ),
          value: a.answerWhen == 'offline',
          onChanged: off
              ? null
              : (v) => widget.update({'answerWhen': v ? 'offline' : 'always'}),
        ),
        Text(
          'Each person gets ${d.freePerDay} free AI answers a day, then '
          '${d.coinPrice} coin each. Your approved answers are always free.',
          style: const TextStyle(color: FliqColors.muted2, fontSize: 12),
        ),
        _heading('Try it'),
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const Key('agent_try_input'),
                controller: _try,
                decoration: const InputDecoration(
                  hintText: 'Ask what a visitor might ask',
                ),
                onSubmitted: (_) => _tryIt(),
              ),
            ),
            IconButton(
              key: const Key('agent_try'),
              onPressed: _trying ? null : _tryIt,
              icon: const Icon(Icons.send),
            ),
          ],
        ),
        if (_tried != null) AgentBubble(message: _tried!),
      ],
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat(this.n, this.label);
  final int n;
  final String label;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Text(
        '$n',
        style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
      ),
      Text(
        label,
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 12, color: FliqColors.muted),
      ),
    ],
  );
}

class _VideoPicker extends StatefulWidget {
  const _VideoPicker({required this.start});
  final List<String> start;

  @override
  State<_VideoPicker> createState() => _VideoPickerState();
}

class _VideoPickerState extends State<_VideoPicker> {
  late final Set<String> _on = {...widget.start};
  List<AgentVideo>? _videos;

  @override
  void initState() {
    super.initState();
    context.read<FliqApi>().agentVideos().then(
      (r) {
        if (mounted) setState(() => _videos = r.$2);
      },
      onError: (Object _) {
        if (mounted) setState(() => _videos = const []);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final v = _videos;
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.75,
        child: Column(
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                'Pick the videos your AI may talk about. Pick none to use all '
                'your public videos.',
                style: TextStyle(color: FliqColors.muted),
              ),
            ),
            Expanded(
              child: v == null
                  ? const Center(child: CircularProgressIndicator())
                  : v.isEmpty
                  ? const Center(child: Text('No public videos yet.'))
                  : ListView(
                      children: [
                        for (final x in v)
                          CheckboxListTile(
                            key: Key('agent_pick_${x.id}'),
                            value: _on.contains(x.id),
                            title: Text(
                              x.caption.isEmpty ? 'Video' : x.caption,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            onChanged: (c) => setState(() {
                              if (c == true && _on.length < 40) {
                                _on.add(x.id);
                              } else {
                                _on.remove(x.id);
                              }
                            }),
                          ),
                      ],
                    ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  key: const Key('agent_pick_save'),
                  onPressed: () => Navigator.pop(context, [..._on]),
                  child: Text(
                    _on.isEmpty
                        ? 'Use all my public videos'
                        : 'Use ${_on.length} videos',
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AnswersTab extends StatelessWidget {
  const _AnswersTab({required this.d, required this.reload});
  final AgentDashboard d;
  final Future<void> Function() reload;

  Future<void> _edit(BuildContext context, [AgentAnswer? a]) async {
    final api = context.read<FliqApi>();
    final messenger = ScaffoldMessenger.of(context);
    final q = TextEditingController(text: a?.question);
    final ans = TextEditingController(text: a?.answer);
    final save = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(a == null ? 'Approved answer' : 'Edit answer'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const Key('agent_answer_q'),
              controller: q,
              maxLength: 200,
              decoration: const InputDecoration(
                labelText: 'When someone asks',
                hintText: 'e.g. When do you post?',
              ),
            ),
            TextField(
              key: const Key('agent_answer_a'),
              controller: ans,
              maxLength: 1000,
              maxLines: 4,
              minLines: 2,
              decoration: const InputDecoration(
                labelText: 'Reply with exactly',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            key: const Key('agent_answer_save'),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (save != true) return;
    try {
      if (a == null) {
        await api.agentAddAnswer(q.text.trim(), ans.text.trim());
      } else {
        await api.agentEditAnswer(
          a.id,
          question: q.text.trim(),
          answer: ans.text.trim(),
        );
      }
      await reload();
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final api = context.read<FliqApi>();
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('agent_add_answer'),
        onPressed: () => _edit(context),
        icon: const Icon(Icons.add),
        label: const Text('Add answer'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
        children: [
          const Text(
            'Routine questions you answer once. When someone asks something '
            'close, your AI sends your words exactly, marked as approved by '
            'you. These are free and work even when AI answers are paused.',
            style: TextStyle(color: FliqColors.muted, fontSize: 13),
          ),
          const SizedBox(height: 8),
          if (d.answers.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 32),
              child: Center(child: Text('No approved answers yet.')),
            ),
          for (final a in d.answers)
            Card(
              key: Key('agent_answer_${a.id}'),
              child: ListTile(
                title: Text(a.question),
                subtitle: Text(
                  '${a.answer}\nUsed ${a.uses} times',
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                ),
                isThreeLine: true,
                onTap: () => _edit(context, a),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Switch(
                      key: Key('agent_answer_on_${a.id}'),
                      value: a.enabled,
                      onChanged: (v) async {
                        await api.agentEditAnswer(a.id, enabled: v);
                        await reload();
                      },
                    ),
                    IconButton(
                      key: Key('agent_answer_delete_${a.id}'),
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () async {
                        await api.agentDeleteAnswer(a.id);
                        await reload();
                      },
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

class _ChatsTab extends StatefulWidget {
  const _ChatsTab();

  @override
  State<_ChatsTab> createState() => _ChatsTabState();
}

class _ChatsTabState extends State<_ChatsTab> {
  List<AgentConversation>? _list;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final l = await context.read<FliqApi>().agentConversations();
      if (mounted) setState(() => _list = l);
    } on ApiException {
      if (mounted) setState(() => _list = const []);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = _list;
    if (l == null) return const SkeletonList();
    if (l.isEmpty) {
      return const EmptyState(
        icon: Icons.forum_outlined,
        title: 'No questions yet',
        message: 'When people ask your AI something, you\'ll see it here.',
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        children: [
          for (final c in l)
            ListTile(
              key: Key('agent_conv_${c.id}'),
              leading: Avatar(
                url: c.visitorAvatarUrl,
                name: c.visitorName,
                size: 44,
              ),
              title: Text(c.visitorName),
              subtitle: Text(
                c.lastText,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: Text(
                c.blocked ? 'Blocked' : timeAgo(c.updatedAt),
                style: const TextStyle(fontSize: 12, color: FliqColors.muted2),
              ),
              onTap: () async {
                await Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => _ConversationScreen(conversation: c),
                  ),
                );
                _load();
              },
            ),
        ],
      ),
    );
  }
}

class _ConversationScreen extends StatefulWidget {
  const _ConversationScreen({required this.conversation});
  final AgentConversation conversation;

  @override
  State<_ConversationScreen> createState() => _ConversationScreenState();
}

class _ConversationScreenState extends State<_ConversationScreen> {
  List<AgentMessage>? _m;
  late bool _blocked = widget.conversation.blocked;

  @override
  void initState() {
    super.initState();
    context.read<FliqApi>().agentConversation(widget.conversation.id).then((m) {
      if (mounted) setState(() => _m = m);
    }, onError: (Object _) {});
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.conversation;
    final api = context.read<FliqApi>();
    return Scaffold(
      appBar: AppBar(
        title: Text(c.visitorName),
        actions: [
          PopupMenuButton<String>(
            key: const Key('agent_conv_more'),
            onSelected: (v) async {
              final nav = Navigator.of(context);
              if (v == 'block') {
                await api.agentBlock(c.visitorId, !_blocked);
                if (mounted) setState(() => _blocked = !_blocked);
              } else {
                await api.agentDeleteConversation(c.id);
                nav.pop();
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'block',
                key: const Key('agent_conv_block'),
                child: Text(
                  _blocked
                      ? 'Let them ask my AI again'
                      : 'Stop them asking my AI',
                ),
              ),
              const PopupMenuItem(
                value: 'delete',
                key: Key('agent_conv_delete'),
                child: Text('Delete conversation'),
              ),
            ],
          ),
        ],
      ),
      body: _m == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [for (final m in _m!) AgentBubble(message: m)],
            ),
    );
  }
}
