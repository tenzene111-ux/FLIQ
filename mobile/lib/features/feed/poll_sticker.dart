import 'package:flutter/material.dart';

import '../../core/models/video.dart';

/// The poll or question card shown over a video. [onVote] is null in the
/// editor preview; [onAnswer] opens the comments for a question.
class PollSticker extends StatelessWidget {
  const PollSticker({
    super.key,
    required this.poll,
    this.onVote,
    this.onAnswer,
  });

  final VideoPoll poll;
  final void Function(int option)? onVote;
  final VoidCallback? onAnswer;

  @override
  Widget build(BuildContext context) {
    final voted = poll.myVote != null;
    final total = poll.total;
    return Container(
      key: const Key('poll_sticker'),
      width: 250,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.94),
        borderRadius: BorderRadius.circular(16),
        boxShadow: const [BoxShadow(blurRadius: 12, color: Colors.black26)],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            poll.question,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.black,
              fontWeight: FontWeight.w800,
              fontSize: 15,
            ),
          ),
          const SizedBox(height: 10),
          if (poll.isQuestion)
            GestureDetector(
              key: const Key('poll_answer'),
              onTap: onAnswer,
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 10),
                decoration: BoxDecoration(
                  color: const Color(0xFFEDEDF2),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Text(
                  'Tap to answer',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.black54),
                ),
              ),
            )
          else
            for (var i = 0; i < poll.options.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: _Option(
                  key: Key('poll_option_$i'),
                  label: poll.options[i],
                  share: voted && total > 0 ? poll.counts[i] / total : null,
                  picked: poll.myVote == i,
                  onTap: voted || onVote == null ? null : () => onVote!(i),
                ),
              ),
          if (!poll.isQuestion && voted)
            Text(
              '$total ${total == 1 ? 'vote' : 'votes'}',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.black45, fontSize: 11),
            ),
        ],
      ),
    );
  }
}

class _Option extends StatelessWidget {
  const _Option({
    super.key,
    required this.label,
    required this.share,
    required this.picked,
    required this.onTap,
  });

  final String label;

  /// 0..1 once results show.
  final double? share;
  final bool picked;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    const pink = Color(0xFFEC4899);
    return GestureDetector(
      onTap: onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Stack(
          children: [
            Positioned.fill(child: Container(color: const Color(0xFFEDEDF2))),
            if (share != null)
              Positioned.fill(
                child: FractionallySizedBox(
                  alignment: Alignment.centerLeft,
                  widthFactor: share!.clamp(0, 1),
                  child: Container(
                    color: picked
                        ? pink.withValues(alpha: 0.45)
                        : Colors.black12,
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      label,
                      style: TextStyle(
                        color: Colors.black,
                        fontWeight: picked ? FontWeight.w800 : FontWeight.w600,
                      ),
                    ),
                  ),
                  if (share != null)
                    Text(
                      '${(share! * 100).round()}%',
                      style: const TextStyle(
                        color: Colors.black87,
                        fontWeight: FontWeight.w700,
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

/// Lets the creator write a poll (2-4 options) or a question.
/// Returns the new sticker, or null if closed. [onRemove] clears it.
Future<VideoPoll?> showPollEditor(BuildContext context, {VideoPoll? current}) =>
    showModalBottomSheet<VideoPoll>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _PollEditor(current: current),
    );

class _PollEditor extends StatefulWidget {
  const _PollEditor({this.current});
  final VideoPoll? current;

  @override
  State<_PollEditor> createState() => _PollEditorState();
}

class _PollEditorState extends State<_PollEditor> {
  late String _kind = widget.current?.kind ?? 'poll';
  late final _question = TextEditingController(
    text: widget.current?.question ?? '',
  );
  late final List<TextEditingController> _options = [
    for (final o
        in (widget.current?.options.isNotEmpty ?? false)
            ? widget.current!.options
            : ['Yes', 'No'])
      TextEditingController(text: o),
  ];
  String? _error;

  @override
  void dispose() {
    _question.dispose();
    for (final c in _options) {
      c.dispose();
    }
    super.dispose();
  }

  void _done() {
    final q = _question.text.trim();
    final options = [
      for (final c in _options)
        if (c.text.trim().isNotEmpty) c.text.trim(),
    ];
    if (q.isEmpty) {
      setState(() => _error = 'Write a question first');
      return;
    }
    if (_kind == 'poll' && options.length < 2) {
      setState(() => _error = 'A poll needs at least 2 options');
      return;
    }
    Navigator.of(context).pop(
      VideoPoll(
        kind: _kind,
        question: q.length > 100 ? q.substring(0, 100) : q,
        options: _kind == 'poll'
            ? [for (final o in options) o.length > 40 ? o.substring(0, 40) : o]
            : const [],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(
      16,
      16,
      16,
      16 + MediaQuery.of(context).viewInsets.bottom,
    ),
    child: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'poll', label: Text('Poll')),
              ButtonSegment(value: 'question', label: Text('Question')),
            ],
            selected: {_kind},
            onSelectionChanged: (s) => setState(() => _kind = s.first),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('poll_question'),
            controller: _question,
            maxLength: 100,
            decoration: InputDecoration(
              labelText: _kind == 'poll' ? 'Ask a question' : 'Ask viewers',
            ),
          ),
          if (_kind == 'poll') ...[
            for (var i = 0; i < _options.length; i++)
              TextField(
                key: Key('poll_option_input_$i'),
                controller: _options[i],
                maxLength: 40,
                decoration: InputDecoration(labelText: 'Option ${i + 1}'),
              ),
            if (_options.length < 4)
              TextButton.icon(
                key: const Key('poll_add_option'),
                onPressed: () =>
                    setState(() => _options.add(TextEditingController())),
                icon: const Icon(Icons.add),
                label: const Text('Add option'),
              ),
          ],
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                _error!,
                style: const TextStyle(color: Colors.redAccent),
              ),
            ),
          const SizedBox(height: 12),
          FilledButton(
            key: const Key('poll_done'),
            onPressed: _done,
            child: const Text('Add to video'),
          ),
        ],
      ),
    ),
  );
}
