import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/fliq_api.dart';
import '../../core/models/choice.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';

/// The creator's numbers for a FLIQ CHOICE story: how many people started
/// and finished it, which endings they reached, how each choice was picked,
/// and where people stopped watching.
class ChoiceAnalyticsScreen extends StatefulWidget {
  const ChoiceAnalyticsScreen({super.key, required this.story});

  final ChoiceStory story;

  @override
  State<ChoiceAnalyticsScreen> createState() => _ChoiceAnalyticsScreenState();
}

class _ChoiceAnalyticsScreenState extends State<ChoiceAnalyticsScreen> {
  StoryAnalytics? _stats;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final stats = await context.read<FliqApi>().storyAnalytics(
        widget.story.rootId,
      );
      if (mounted) setState(() => _stats = stats);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  String _clipName(String id) {
    final story = widget.story;
    if (id == story.rootId) return 'Start';
    final via = story.choices.where((c) => c.to == id).firstOrNull;
    return via == null ? 'A clip' : 'After “${via.label}”';
  }

  @override
  Widget build(BuildContext context) {
    final s = _stats;
    return Scaffold(
      appBar: AppBar(title: const Text('Story numbers')),
      body: s == null
          ? Center(
              child: _error == null
                  ? const CircularProgressIndicator()
                  : Text(_error!),
            )
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Row(
                    children: [
                      _tile('Started', '${s.started}', key: 'stat_started'),
                      _tile('Finished', '${s.finished}', key: 'stat_finished'),
                      _tile(
                        'Finish rate',
                        '${s.completionRate}%',
                        key: 'stat_rate',
                      ),
                      _tile('Replays', '${s.replays}', key: 'stat_replays'),
                    ],
                  ),
                  const SizedBox(height: 20),
                  _heading('Endings reached'),
                  for (final e in s.endings)
                    _bar(
                      key: 'ending_${e.videoId}',
                      label: (e.title?.isNotEmpty ?? false)
                          ? e.title!
                          : _clipName(e.videoId),
                      count: e.reached,
                      total: s.finished,
                    ),
                  if (s.endings.isEmpty) _muted('No endings yet.'),
                  const SizedBox(height: 20),
                  _heading('How people chose'),
                  for (final from in {for (final c in s.choices) c.from}) ...[
                    Padding(
                      padding: const EdgeInsets.only(top: 8, bottom: 4),
                      child: Text(
                        _clipName(from),
                        style: const TextStyle(color: FliqColors.muted),
                      ),
                    ),
                    for (final c in s.choices.where((c) => c.from == from))
                      _bar(
                        key: 'picks_${c.id}',
                        label: c.label,
                        count: c.picks,
                        total: s.choices
                            .where((x) => x.from == from)
                            .fold<int>(0, (a, x) => a + x.picks),
                      ),
                  ],
                  const SizedBox(height: 20),
                  _heading('Where people stopped'),
                  if (s.stoppedAt.isEmpty)
                    _muted('Nobody has stopped part-way yet.'),
                  for (final e in s.stoppedAt.entries)
                    _bar(
                      key: 'stopped_${e.key}',
                      label: _clipName(e.key),
                      count: e.value,
                      total: s.started,
                    ),
                ],
              ),
            ),
    );
  }

  Widget _tile(String label, String value, {required String key}) => Expanded(
    child: Container(
      margin: const EdgeInsets.symmetric(horizontal: 3),
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        color: FliqColors.surface2,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        children: [
          Text(
            value,
            key: Key(key),
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
          ),
          Text(
            label,
            style: const TextStyle(color: FliqColors.muted, fontSize: 12),
          ),
        ],
      ),
    ),
  );

  Widget _heading(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Text(
      text,
      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
    ),
  );

  Widget _muted(String text) =>
      Text(text, style: const TextStyle(color: FliqColors.muted));

  Widget _bar({
    required String key,
    required String label,
    required int count,
    required int total,
  }) {
    final share = total > 0 ? count / total : 0.0;
    return Padding(
      key: Key(key),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(label)),
              Text('$count · ${(share * 100).round()}%'),
            ],
          ),
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(value: share, minHeight: 6),
          ),
        ],
      ),
    );
  }
}
