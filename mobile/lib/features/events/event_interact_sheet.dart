import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/eventverse_api.dart';
import '../../core/data/fliq_api.dart';
import '../../core/models/event.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';

/// Polls and questions for an event, live: vote, ask, upvote. The host and
/// moderators also start and close polls and look after questions.
class EventInteractSheet extends StatefulWidget {
  const EventInteractSheet({
    super.key,
    required this.code,
    this.roomId,
    this.refreshEvery = const Duration(seconds: 5),
    this.inSheet = true,
  });

  /// false when shown inside a page (the host's manage screen).
  final bool inSheet;

  final String code;
  final String? roomId;
  final Duration refreshEvery;

  @override
  State<EventInteractSheet> createState() => _EventInteractSheetState();
}

class _EventInteractSheetState extends State<EventInteractSheet> {
  late final FliqApi _api = context.read<FliqApi>();
  final _ask = TextEditingController();
  EventLiveState? _state;
  String? _error;
  bool _anonymous = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(widget.refreshEvery, (_) => _load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _ask.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final s = await _api.eventLive(widget.code, roomId: widget.roomId);
      if (mounted) {
        setState(() {
          _state = s;
          _error = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      // Keep what's on screen; the next refresh tries again.
    }
  }

  Future<void> _do(Future<EventLiveState> Function() action) async {
    try {
      final s = await action();
      if (!mounted) return;
      setState(() => _state = s);
      if (s.sentForReview) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Sent. A moderator will look at it.')),
        );
      }
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  Future<void> _sendQuestion() async {
    final text = _ask.text.trim();
    if (text.isEmpty) return;
    _ask.clear();
    FocusScope.of(context).unfocus();
    await _do(
      () => _api.askEventQuestion(
        widget.code,
        text,
        anonymous: _anonymous,
        roomId: widget.roomId,
      ),
    );
  }

  Future<void> _newPoll() async {
    final result = await showDialog<(String, List<String>)>(
      context: context,
      builder: (_) => const _NewPollDialog(),
    );
    if (result == null) return;
    await _do(
      () => _api.startEventPoll(
        widget.code,
        result.$1,
        result.$2,
        roomId: widget.roomId,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.inSheet) return _content(null);
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.75,
      maxChildSize: 0.95,
      builder: (context, scroll) => _content(scroll),
    );
  }

  Widget _content(ScrollController? scroll) {
    final s = _state;
    return Column(
      children: [
        Expanded(
          child: ListView(
            controller: scroll,
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Polls & questions',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (s?.canManage == true)
                    TextButton.icon(
                      key: const Key('event_new_poll'),
                      onPressed: _newPoll,
                      icon: const Icon(Icons.add),
                      label: const Text('Poll'),
                    ),
                ],
              ),
              if (s == null)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Center(
                    child: _error == null
                        ? const CircularProgressIndicator()
                        : Text(_error!),
                  ),
                )
              else ...[
                for (final p in s.polls) _poll(p, s.canManage),
                const SizedBox(height: 12),
                Text(
                  'Questions (${s.questions.length})',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (s.questions.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      'No questions yet. Ask the first one.',
                      style: TextStyle(color: FliqColors.muted),
                    ),
                  ),
                for (final q in s.questions) _question(q, s.canManage),
              ],
            ],
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              12,
              6,
              12,
              8 + MediaQuery.of(context).viewInsets.bottom,
            ),
            child: Row(
              children: [
                IconButton(
                  key: const Key('event_ask_anon'),
                  tooltip: _anonymous ? 'Asking anonymously' : 'Ask as you',
                  icon: Icon(
                    _anonymous ? Icons.visibility_off : Icons.person_outline,
                  ),
                  onPressed: () => setState(() => _anonymous = !_anonymous),
                ),
                Expanded(
                  child: TextField(
                    key: const Key('event_ask_field'),
                    controller: _ask,
                    maxLength: 300,
                    decoration: InputDecoration(
                      counterText: '',
                      hintText: _anonymous
                          ? 'Ask anonymously…'
                          : 'Ask a question…',
                    ),
                    onSubmitted: (_) => _sendQuestion(),
                  ),
                ),
                IconButton(
                  key: const Key('event_ask_send'),
                  icon: const Icon(Icons.send_rounded),
                  onPressed: _sendQuestion,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _poll(EventPoll p, bool manage) {
    final showResults = p.myVote != null || !p.isOpen || manage;
    return Card(
      key: Key('event_poll_${p.id}'),
      color: FliqColors.surface2,
      margin: const EdgeInsets.symmetric(vertical: 6),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    p.question,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                Text(
                  p.isOpen ? '${p.total} votes' : 'Closed · ${p.total} votes',
                  style: const TextStyle(color: FliqColors.muted, fontSize: 12),
                ),
              ],
            ),
            const SizedBox(height: 8),
            for (var i = 0; i < p.options.length; i++)
              _option(p, i, showResults),
            if (manage)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  key: Key('event_poll_toggle_${p.id}'),
                  onPressed: () => _do(
                    () => _api.setEventPoll(
                      widget.code,
                      p.id,
                      p.isOpen ? 'closed' : 'open',
                    ),
                  ),
                  child: Text(p.isOpen ? 'Close poll' : 'Open again'),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _option(EventPoll p, int i, bool showResults) {
    final count = i < p.counts.length ? p.counts[i] : 0;
    final share = p.total == 0 ? 0.0 : count / p.total;
    final mine = p.myVote == i;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: InkWell(
        key: Key('event_vote_${p.id}_$i'),
        borderRadius: BorderRadius.circular(FliqSizes.radiusSm),
        onTap: p.isOpen
            ? () => _do(() => _api.voteEventPoll(widget.code, p.id, i))
            : null,
        child: Container(
          height: 40,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(FliqSizes.radiusSm),
            border: Border.all(
              color: mine ? FliqColors.magenta : FliqColors.borderStrong,
            ),
          ),
          child: Stack(
            children: [
              if (showResults)
                FractionallySizedBox(
                  widthFactor: share,
                  child: Container(
                    decoration: BoxDecoration(
                      color: FliqColors.purple.withValues(alpha: 0.3),
                      borderRadius: BorderRadius.circular(FliqSizes.radiusSm),
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    Expanded(child: Text(p.options[i])),
                    if (mine) const Icon(Icons.check, size: 16),
                    if (showResults) Text('  ${(share * 100).round()}%'),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _question(EventQuestion q, bool manage) {
    final who = q.user == null
        ? 'Anonymous'
        : '@${q.user!.username}${q.anonymous ? ' (anonymous)' : ''}';
    return ListTile(
      key: Key('event_question_${q.id}'),
      contentPadding: EdgeInsets.zero,
      title: Text(q.text),
      subtitle: Text(
        [
          who,
          if (q.status == 'answered') 'Answered',
          if (q.status == 'pending') 'Waiting for review',
        ].join(' · '),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextButton.icon(
            key: Key('event_upvote_${q.id}'),
            onPressed: q.mine || q.status == 'pending'
                ? null
                : () => _do(() => _api.upvoteEventQuestion(widget.code, q.id)),
            icon: Icon(
              q.upvoted ? Icons.thumb_up : Icons.thumb_up_outlined,
              size: 16,
            ),
            label: Text('${q.upvotes}'),
          ),
          if (manage || q.mine)
            PopupMenuButton<String>(
              key: Key('event_question_menu_${q.id}'),
              onSelected: (status) =>
                  _do(() => _api.setEventQuestion(widget.code, q.id, status)),
              itemBuilder: (_) => [
                if (manage && q.status == 'pending')
                  const PopupMenuItem(value: 'visible', child: Text('Show it')),
                if (manage && q.status != 'answered')
                  const PopupMenuItem(
                    value: 'answered',
                    child: Text('Mark answered'),
                  ),
                PopupMenuItem(
                  value: 'hidden',
                  child: Text(q.mine && !manage ? 'Take it back' : 'Hide'),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _NewPollDialog extends StatefulWidget {
  const _NewPollDialog();

  @override
  State<_NewPollDialog> createState() => _NewPollDialogState();
}

class _NewPollDialogState extends State<_NewPollDialog> {
  final _question = TextEditingController();
  final _options = [TextEditingController(), TextEditingController()];

  @override
  void dispose() {
    _question.dispose();
    for (final o in _options) {
      o.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final options = _options
        .map((c) => c.text.trim())
        .where((t) => t.isNotEmpty)
        .toList();
    final ready = _question.text.trim().isNotEmpty && options.length >= 2;
    return AlertDialog(
      title: const Text('New poll'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const Key('poll_question'),
              controller: _question,
              maxLength: 140,
              decoration: const InputDecoration(labelText: 'Question'),
              onChanged: (_) => setState(() {}),
            ),
            for (var i = 0; i < _options.length; i++)
              TextField(
                key: Key('poll_option_$i'),
                controller: _options[i],
                maxLength: 60,
                decoration: InputDecoration(labelText: 'Answer ${i + 1}'),
                onChanged: (_) => setState(() {}),
              ),
            if (_options.length < 6)
              TextButton.icon(
                key: const Key('poll_add_option'),
                onPressed: () =>
                    setState(() => _options.add(TextEditingController())),
                icon: const Icon(Icons.add),
                label: const Text('Add an answer'),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('poll_start'),
          onPressed: ready
              ? () => Navigator.pop(context, (_question.text.trim(), options))
              : null,
          child: const Text('Start poll'),
        ),
      ],
    );
  }
}
