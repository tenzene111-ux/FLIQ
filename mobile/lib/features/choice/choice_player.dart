import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import '../../core/data/fliq_api.dart';
import '../../core/models/choice.dart';
import '../../core/models/video.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../feed/video_preloader.dart';

/// FLIQ CHOICE playback: plays a branching story clip by clip. Each clip's
/// choices appear on the video at its set time (or when it ends), optionally
/// with a countdown; tapping one shows how everyone picked, then the chosen
/// clip plays. Progress is saved, so the viewer can carry on later, and
/// reaching a clip with no choices shows its ending.
class ChoicePlayerScreen extends StatefulWidget {
  const ChoicePlayerScreen({
    super.key,
    required this.videoId,
    this.story,
    this.startAt,
  });

  /// Any clip in the story.
  final String videoId;

  /// The story, when the caller already has it.
  final ChoiceStory? story;

  /// The clip to start with (e.g. the one picked in the feed). Without it,
  /// the viewer is offered to carry on where they left off.
  final String? startAt;

  @override
  State<ChoicePlayerScreen> createState() => _ChoicePlayerScreenState();
}

class _ChoicePlayerScreenState extends State<ChoicePlayerScreen> {
  ChoiceStory? _story;
  String? _error;
  bool _askResume = false;

  String? _current;
  VideoPlayerController? _player;
  final Map<String, Future<VideoPlayerController?>> _warm = {};
  bool _showChoices = false;
  bool _ended = false;
  bool _atEnding = false;
  int? _secondsLeft;
  Timer? _countdown;
  String? _pickedId;
  Map<String, int>? _results;
  final List<String> _path = [];

  FliqApi get _api => context.read<FliqApi>();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _countdown?.cancel();
    _player?.removeListener(_onTick);
    _player?.dispose();
    for (final f in _warm.values) {
      f.then((p) => p?.dispose());
    }
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final story = widget.story ?? await _api.choiceStory(widget.videoId);
      if (!mounted) return;
      if (story == null) {
        setState(() => _error = "This story isn't available.");
        return;
      }
      setState(() => _story = story);
      final saved = story.progress;
      _api.storyProgress(story.rootId, 'start').catchError((Object _) => null);
      final start = widget.startAt;
      if (start != null && story.clips.containsKey(start)) {
        await _play(start);
      } else if (saved != null &&
          !saved.finished &&
          saved.currentVideoId != story.rootId &&
          story.clips.containsKey(saved.currentVideoId)) {
        setState(() => _askResume = true);
      } else {
        await _play(story.rootId);
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _resume(bool carryOn) async {
    final story = _story!;
    setState(() => _askResume = false);
    if (carryOn) {
      final at = story.progress!.currentVideoId;
      _path
        ..clear()
        ..addAll(story.progress!.path);
      await _play(at);
    } else {
      _api
          .storyProgress(story.rootId, 'restart')
          .catchError((Object _) => null);
      await _play(story.rootId);
    }
  }

  Future<VideoPlayerController?> _open(String id) {
    final clip = _story!.clips[id];
    if (clip == null) return Future.value(null);
    return openPlayer(clip).then((p) async {
      await p?.setLooping(false);
      return p;
    });
  }

  /// Plays clip [id] (from the warmed players when it's ready).
  Future<void> _play(String id) async {
    _countdown?.cancel();
    final old = _player;
    old?.removeListener(_onTick);
    setState(() {
      _current = id;
      _player = null;
      _showChoices = false;
      _ended = false;
      _atEnding = false;
      _secondsLeft = null;
      _pickedId = null;
      _results = null;
    });
    // Let go of the old clip without making the next one wait for it.
    unawaited(old?.dispose());
    final p = await (_warm.remove(id) ?? _open(id));
    // Let go of clips that weren't picked.
    for (final f in _warm.values) {
      f.then((c) => c?.dispose());
    }
    _warm.clear();
    if (!mounted || _current != id) {
      await p?.dispose();
      return;
    }
    if (p == null) {
      setState(() => _error = "This clip can't play right now.");
      return;
    }
    p.addListener(_onTick);
    setState(() => _player = p);
    await p.play();
  }

  void _onTick() {
    final p = _player;
    final story = _story;
    final id = _current;
    if (p == null || story == null || id == null || !p.value.isInitialized) {
      return;
    }
    final pos = p.value.position;
    final len = p.value.duration;
    final atEnd =
        len > Duration.zero && pos >= len - const Duration(milliseconds: 250);
    final scene = story.sceneOf(id);
    final choices = story.choicesFrom(id);
    if (choices.isEmpty) {
      if (atEnd && !_atEnding) _reachEnding(id);
      return;
    }
    final showAt = scene.showAt;
    final due = atEnd || (showAt != null && pos >= Duration(seconds: showAt));
    if (due && !_showChoices) _revealChoices(choices, scene);
    if (atEnd && !_ended) {
      _ended = true;
      p.pause();
      if (mounted) setState(() {});
    }
  }

  void _revealChoices(List<StoryChoice> choices, StoryScene scene) {
    setState(() => _showChoices = true);
    // Get the next clips ready while the viewer decides.
    for (final c in choices) {
      _warm.putIfAbsent(c.to, () => _open(c.to));
    }
    final seconds = scene.countdown;
    if (seconds != null && seconds > 0) {
      setState(() => _secondsLeft = seconds);
      _countdown = Timer.periodic(const Duration(seconds: 1), (t) {
        if (!mounted || _pickedId != null) return t.cancel();
        final left = (_secondsLeft ?? 0) - 1;
        if (left <= 0) {
          t.cancel();
          final fallback =
              choices.where((c) => c.to == scene.defaultTo).firstOrNull ??
              choices.first;
          _pick(fallback, timedOut: true);
        } else {
          setState(() => _secondsLeft = left);
        }
      });
    }
  }

  Future<void> _pick(StoryChoice choice, {bool timedOut = false}) async {
    if (_pickedId != null) return;
    _countdown?.cancel();
    final story = _story!;
    setState(() {
      _pickedId = choice.id;
      _secondsLeft = null;
    });
    _path.add(choice.id);
    try {
      final r = await _api.pickChoice(story.rootId, choice.id);
      for (final c in story.choicesFrom(choice.from)) {
        c.picks = r.counts[c.id] ?? c.picks;
      }
      story.myPicks.add(choice.id);
      if (mounted) setState(() => _results = r.counts);
    } on ApiException {
      // Playing on matters more than the count.
    }
    if (!mounted) return;
    // A moment to see how everyone else chose.
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    if (mounted && _current == choice.from) await _play(choice.to);
  }

  void _reachEnding(String id) {
    setState(() => _atEnding = true);
    _api
        .storyProgress(_story!.rootId, 'end', videoId: id)
        .catchError((Object _) => null);
  }

  Future<void> _playAgain() async {
    _path.clear();
    _api
        .storyProgress(_story!.rootId, 'restart')
        .catchError((Object _) => null);
    await _play(_story!.rootId);
  }

  void _watchAgain() {
    final p = _player;
    if (p == null) return;
    _countdown?.cancel();
    setState(() {
      _showChoices = false;
      _ended = false;
      _secondsLeft = null;
    });
    p.seekTo(Duration.zero);
    p.play();
  }

  @override
  Widget build(BuildContext context) {
    final story = _story;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (_player != null)
            Center(
              child: AspectRatio(
                aspectRatio: _player!.value.aspectRatio,
                child: VideoPlayer(_player!),
              ),
            )
          else if (_error == null && !_askResume)
            const Center(child: CircularProgressIndicator()),
          if (_error != null)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  _error!,
                  key: const Key('choice_error'),
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          Align(
            alignment: Alignment.topCenter,
            child: SafeArea(child: _topBar(story)),
          ),
          if (_askResume && story != null) _resumeCard(story),
          if (_showChoices && story != null && _current != null)
            _choicesPanel(story, _current!),
          if (_atEnding && story != null && _current != null)
            _endingCard(story, _current!),
        ],
      ),
    );
  }

  Widget _topBar(ChoiceStory? story) {
    final step = story == null || _current == null
        ? null
        : story.depthOf(_current!) + 1;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: Row(
        children: [
          IconButton(
            key: const Key('choice_close'),
            icon: const Icon(Icons.close_rounded),
            onPressed: () => Navigator.of(context).maybePop(),
          ),
          const Icon(Icons.call_split_rounded, size: 18),
          const SizedBox(width: 6),
          Text(
            step == null
                ? 'Interactive story'
                : 'Interactive story · Part $step',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }

  Widget _resumeCard(ChoiceStory story) => _card(
    key: const Key('choice_resume'),
    children: [
      const Text(
        'Carry on where you left off?',
        style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
      ),
      const SizedBox(height: 6),
      Text(
        "You've made ${story.progress!.path.length} "
        "choice${story.progress!.path.length == 1 ? '' : 's'} in this story.",
        style: const TextStyle(color: FliqColors.muted),
      ),
      const SizedBox(height: 16),
      FilledButton(
        key: const Key('choice_continue'),
        onPressed: () => _resume(true),
        child: const Text('Carry on'),
      ),
      TextButton(
        key: const Key('choice_start_over'),
        onPressed: () => _resume(false),
        child: const Text('Start from the beginning'),
      ),
    ],
  );

  Widget _choicesPanel(ChoiceStory story, String clipId) {
    final choices = story.choicesFrom(clipId);
    final total = _results?.values.fold<int>(0, (a, b) => a + b) ?? 0;
    final countdown = story.sceneOf(clipId).countdown;
    return Align(
      alignment: Alignment.bottomCenter,
      child: SafeArea(
        child: Container(
          key: const Key('choice_panel'),
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.72),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: Colors.white24),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'What happens next?',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  if (_secondsLeft != null)
                    Text(
                      '${_secondsLeft}s',
                      key: const Key('choice_countdown'),
                      style: const TextStyle(
                        color: FliqColors.cyan,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                ],
              ),
              if (_secondsLeft != null && countdown != null) ...[
                const SizedBox(height: 8),
                LinearProgressIndicator(
                  value: _secondsLeft! / countdown,
                  minHeight: 3,
                ),
              ],
              const SizedBox(height: 12),
              for (final c in choices) ...[
                _choiceButton(c, total),
                const SizedBox(height: 8),
              ],
              if (_ended && _pickedId == null)
                TextButton.icon(
                  key: const Key('choice_watch_again'),
                  onPressed: _watchAgain,
                  icon: const Icon(Icons.replay_rounded, size: 18),
                  label: const Text('Watch this part again'),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _choiceButton(StoryChoice c, int total) {
    final picked = _pickedId == c.id;
    final showResult = _results != null;
    final share = showResult && total > 0 ? (c.picks * 100 / total).round() : 0;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: Key('choice_${c.id}'),
        borderRadius: BorderRadius.circular(14),
        onTap: _pickedId == null ? () => _pick(c) : null,
        child: Stack(
          children: [
            if (showResult)
              Positioned.fill(
                child: FractionallySizedBox(
                  alignment: Alignment.centerLeft,
                  widthFactor: share / 100,
                  child: Container(
                    decoration: BoxDecoration(
                      color: (picked ? FliqColors.pink : Colors.white)
                          .withValues(alpha: 0.25),
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
              ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: picked ? FliqColors.pink : Colors.white38,
                  width: picked ? 2 : 1,
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      c.label,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                  if (showResult)
                    Text(
                      '$share%',
                      key: Key('choice_share_${c.id}'),
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _endingCard(ChoiceStory story, String clipId) {
    final title = story.sceneOf(clipId).endingTitle;
    final steps = [
      for (final id in _path)
        story.choices.where((c) => c.id == id).firstOrNull?.label,
    ].whereType<String>().toList();
    return _card(
      key: const Key('choice_ending'),
      children: [
        const Text(
          'The end',
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
        ),
        if (title != null && title.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            title,
            key: const Key('choice_ending_title'),
            style: const TextStyle(color: FliqColors.cyan, fontSize: 16),
          ),
        ],
        if (steps.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(
            'Your path: ${steps.join(', then ')}',
            textAlign: TextAlign.center,
            style: const TextStyle(color: FliqColors.muted),
          ),
        ],
        const SizedBox(height: 16),
        FilledButton.icon(
          key: const Key('choice_play_again'),
          onPressed: _playAgain,
          icon: const Icon(Icons.replay_rounded),
          label: const Text('Try another path'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).maybePop(),
          child: const Text('Done'),
        ),
      ],
    );
  }

  Widget _card({required Key key, required List<Widget> children}) => Center(
    child: Container(
      key: key,
      margin: const EdgeInsets.all(28),
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: FliqColors.surface2.withValues(alpha: 0.95),
        borderRadius: BorderRadius.circular(22),
      ),
      child: Column(mainAxisSize: MainAxisSize.min, children: children),
    ),
  );
}

/// Opens [video]'s story (its first clip, or [startAt]).
Future<void> openChoiceStory(
  BuildContext context,
  FliqVideo video, {
  ChoiceStory? story,
  String? startAt,
}) => Navigator.of(context).push(
  MaterialPageRoute(
    builder: (_) =>
        ChoicePlayerScreen(videoId: video.id, story: story, startAt: startAt),
  ),
);
