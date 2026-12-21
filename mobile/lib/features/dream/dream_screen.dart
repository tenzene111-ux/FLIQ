import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';

import '../../core/data/dream_api.dart';
import '../../core/data/fliq_api.dart';
import '../../core/models/dream.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';

/// One dream: its progress while the AWS server writes and draws it, then the
/// story player where you choose what happens next.
class DreamScreen extends StatefulWidget {
  const DreamScreen({
    super.key,
    required this.code,
    this.linkKey,
    this.pollEvery = const Duration(seconds: 4),
  });
  final String code;
  final String? linkKey;
  final Duration pollEvery;

  @override
  State<DreamScreen> createState() => _DreamScreenState();
}

class _DreamScreenState extends State<DreamScreen> {
  Dream? _dream;
  DreamPrices? _prices;
  String? _error;
  Timer? _poll;
  List<String> _path = const [];
  bool _busy = false;

  FliqApi get _api => context.read<FliqApi>();

  @override
  void initState() {
    super.initState();
    _load(first: true);
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _load({bool first = false}) async {
    try {
      final d = await _api.dream(widget.code, key: widget.linkKey);
      if (!mounted) return;
      if (first && d.mine) {
        _api.myDreams().then((r) {
          if (mounted) setState(() => _prices = r.prices);
        }, onError: (_) {});
      }
      setState(() {
        _dream = d;
        _error = null;
        if (_path.isEmpty && d.startScene != null && d.scenes.isNotEmpty) {
          // Carry on where you left off, unless you'd finished.
          _path = d.path.isNotEmpty && !d.finished ? d.path : [d.startScene!];
        }
      });
      _poll?.cancel();
      if (d.working) _poll = Timer(widget.pollEvery, _load);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _snack(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _act(Future<Dream> Function() call, [String? done]) async {
    setState(() => _busy = true);
    try {
      final d = await call();
      if (!mounted) return;
      setState(() => _dream = d);
      if (done != null) _snack(done);
      _poll?.cancel();
      if (d.working) _poll = Timer(widget.pollEvery, _load);
    } on ApiException catch (e) {
      if (mounted) _snack(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _choose(String to) {
    setState(() => _path = [..._path, to]);
    _save();
  }

  void _back() {
    if (_path.length < 2) return;
    setState(() => _path = _path.sublist(0, _path.length - 1));
  }

  void _restart() {
    final start = _dream?.startScene;
    if (start == null) return;
    setState(() => _path = [start]);
    _save();
  }

  Future<void> _save() async {
    try {
      await _api.saveDreamProgress(widget.code, _path, key: widget.linkKey);
    } on ApiException catch (_) {
      // Progress is a nice-to-have; the story still plays.
    }
  }

  Future<void> _share(Dream d) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: FliqColors.surface,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ListTile(
                title: Text(
                  'Who can play it',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              for (final v in const [
                ('private', 'Only me', Icons.lock_outline),
                ('link', 'Anyone with the link', Icons.link),
                ('public', 'Everyone, in Explore', Icons.public),
              ])
                ListTile(
                  key: Key('dream_vis_${v.$1}'),
                  leading: Icon(v.$3),
                  title: Text(v.$2),
                  trailing: d.visibility == v.$1
                      ? const Icon(Icons.check)
                      : null,
                  onTap: () => Navigator.pop(ctx, v.$1),
                ),
              if (d.visibility == 'link')
                ListTile(
                  key: const Key('dream_new_link'),
                  leading: const Icon(Icons.refresh),
                  title: const Text('Make a new link'),
                  subtitle: const Text('The old link stops working'),
                  onTap: () => Navigator.pop(ctx, 'new-link'),
                ),
            ],
          ),
        ),
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == 'new-link') {
      await _act(() => _api.newDreamLink(d.code), 'New link made');
    } else if (choice != d.visibility) {
      await _act(() => _api.updateDream(d.code, visibility: choice));
    }
    final link = _dream?.link;
    if (link != null && _dream!.visibility != 'private' && mounted) {
      try {
        await SharePlus.instance.share(
          ShareParams(text: '${_dream!.title ?? 'My FLIQ dream'} $link'),
        );
      } catch (_) {
        // No share sheet on this device: the link still shows on the dream.
      }
    }
  }

  Future<void> _delete(Dream d) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete this dream?'),
        content: const Text(
          'The story, its pictures and videos are deleted for everyone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep'),
          ),
          TextButton(
            key: const Key('dream_delete_yes'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await _api.deleteDream(d.code);
      if (mounted) Navigator.of(context).pop();
    } on ApiException catch (e) {
      if (mounted) _snack(e.message);
    }
  }

  Future<void> _report(Dream d) async {
    final reason = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: FliqColors.surface,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ListTile(
                title: Text(
                  'Report this dream',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              for (final r in const [
                ('copyright', "It copies someone else's work"),
                ('real_person', "It's about a real person"),
                ('sexual', 'Sexual content'),
                ('violence', 'Violence'),
                ('hate', 'Hate or harassment'),
                ('other', 'Something else'),
              ])
                ListTile(
                  key: Key('dream_report_${r.$1}'),
                  title: Text(r.$2),
                  onTap: () => Navigator.pop(ctx, r.$1),
                ),
            ],
          ),
        ),
      ),
    );
    if (reason == null || !mounted) return;
    try {
      await _api.reportDream(d.code, reason, key: widget.linkKey);
      if (mounted) _snack('Thanks. Our team will look at it.');
    } on ApiException catch (e) {
      if (mounted) _snack(e.message);
    }
  }

  Future<void> _video(Dream d, DreamScene s) async {
    final coins = _prices?.videoCoins ?? 0;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Turn this scene into a video?'),
        content: Text(
          'AI makes a short video of "${s.title}". It costs $coins coins, and you get them back if it can\'t be made. It takes a minute or two.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Not now'),
          ),
          TextButton(
            key: const Key('dream_video_yes'),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('Make it · $coins coins'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      await _act(() => _api.makeSceneVideo(d.code, s.key), 'Making the video…');
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _dream;
    return Scaffold(
      backgroundColor: FliqColors.background,
      appBar: AppBar(
        backgroundColor: FliqColors.background,
        title: Text(d?.title ?? 'Dream', overflow: TextOverflow.ellipsis),
        actions: [
          if (d != null && d.mine) ...[
            IconButton(
              key: const Key('dream_share'),
              tooltip: 'Share',
              icon: const Icon(Icons.ios_share),
              onPressed: _busy ? null : () => _share(d),
            ),
            IconButton(
              key: const Key('dream_delete'),
              tooltip: 'Delete',
              icon: const Icon(Icons.delete_outline),
              onPressed: () => _delete(d),
            ),
          ],
          if (d != null && !d.mine)
            IconButton(
              key: const Key('dream_report'),
              tooltip: 'Report',
              icon: const Icon(Icons.flag_outlined),
              onPressed: () => _report(d),
            ),
        ],
      ),
      body: d == null
          ? Center(
              child: _error != null
                  ? Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(_error!, textAlign: TextAlign.center),
                    )
                  : const CircularProgressIndicator(),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
              children: [
                _AiBadge(d.ai),
                const SizedBox(height: 12),
                if (d.logline != null)
                  Text(
                    d.logline!,
                    style: const TextStyle(
                      color: FliqColors.muted,
                      fontSize: 14,
                    ),
                  ),
                if (d.mine && d.prompt != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    'Your idea: ${d.prompt}',
                    style: const TextStyle(
                      color: FliqColors.muted2,
                      fontSize: 12,
                    ),
                  ),
                ],
                if (d.mine && d.link != null && d.visibility != 'private') ...[
                  const SizedBox(height: 6),
                  SelectableText(
                    '${d.visibility == 'public' ? 'Public' : 'Anyone with the link'}: ${d.link}',
                    key: const Key('dream_link'),
                    style: const TextStyle(
                      color: FliqColors.cyan,
                      fontSize: 12,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                if (!d.ready || d.working)
                  _Progress(
                    d,
                    busy: _busy,
                    onCancel: () => _act(
                      () => _api.cancelDream(d.code),
                      'Stopped. Unused coins are back in your wallet.',
                    ),
                  ),
                if (d.mine && d.failed > 0 && d.ready)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: OutlinedButton.icon(
                      key: const Key('dream_retry'),
                      onPressed: _busy
                          ? null
                          : () => _act(
                              () => _api.retryDream(d.code),
                              'Trying again',
                            ),
                      icon: const Icon(Icons.refresh),
                      label: Text(
                        'Try ${d.failed == 1 ? 'the missing picture' : 'the ${d.failed} missing pictures'} again',
                      ),
                    ),
                  ),
                if (d.scenes.isNotEmpty && d.startScene != null) _player(d),
              ],
            ),
    );
  }

  Widget _player(Dream d) {
    final scene = d.scene(_path.isEmpty ? d.startScene : _path.last);
    if (scene == null) return const SizedBox.shrink();
    final canVideo =
        d.mine &&
        d.ready &&
        (_prices?.videoOn ?? false) &&
        scene.videoStatus == 'none';
    return Column(
      key: Key('dream_scene_${scene.key}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Scene ${_path.length}',
          style: const TextStyle(color: FliqColors.muted2, fontSize: 12),
        ),
        const SizedBox(height: 6),
        _SceneMedia(
          scene,
          key: ValueKey(
            'media_${scene.key}_${scene.videoUrl}_${scene.imageUrl}',
          ),
        ),
        const SizedBox(height: 12),
        Text(
          scene.title,
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        Text(
          scene.narration,
          style: const TextStyle(fontSize: 15, height: 1.45),
        ),
        if (d.mine && scene.error != null) ...[
          const SizedBox(height: 8),
          Text(
            scene.error!,
            style: const TextStyle(color: FliqColors.warning, fontSize: 12),
          ),
        ],
        if (canVideo) ...[
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const Key('dream_make_video'),
              onPressed: _busy ? null : () => _video(d, scene),
              icon: const Icon(Icons.movie_creation_outlined),
              label: Text(
                'Make this scene a video · ${_prices!.videoCoins} coins',
              ),
            ),
          ),
        ],
        const SizedBox(height: 16),
        if (!scene.isEnding)
          for (final c in scene.choices)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: FilledButton.tonal(
                key: Key('dream_choice_${c.to}'),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                onPressed: () => _choose(c.to),
                child: Text(c.label),
              ),
            )
        else
          _Ending(
            scene.ending ?? 'The end',
            path: [for (final k in _path) d.scene(k)?.title ?? k],
            onRestart: _restart,
          ),
        if (_path.length > 1)
          TextButton.icon(
            key: const Key('dream_back'),
            onPressed: _back,
            icon: const Icon(Icons.undo),
            label: const Text('Go back a scene'),
          ),
      ],
    );
  }
}

class _AiBadge extends StatelessWidget {
  const _AiBadge(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Container(
    key: const Key('dream_ai_label'),
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    decoration: BoxDecoration(
      color: FliqColors.purple.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: FliqColors.purple.withValues(alpha: 0.4)),
    ),
    child: Row(
      children: [
        const Icon(Icons.auto_awesome, size: 16, color: FliqColors.purple),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: const TextStyle(fontSize: 12))),
      ],
    ),
  );
}

class _Progress extends StatelessWidget {
  const _Progress(this.d, {required this.onCancel, required this.busy});
  final Dream d;
  final VoidCallback onCancel;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final total = d.queued + d.running + d.done + d.failed;
    final bad =
        d.status == 'failed' ||
        d.status == 'blocked' ||
        d.status == 'cancelled';
    return Container(
      key: const Key('dream_progress'),
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: FliqColors.surface2,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (!bad)
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              if (bad)
                const Icon(
                  Icons.error_outline,
                  color: FliqColors.danger,
                  size: 20,
                ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  d.ready && d.working
                      ? 'Making a video'
                      : dreamStatusText(d.status),
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              if (total > 0)
                Text(
                  '${d.done} of $total steps',
                  style: const TextStyle(color: FliqColors.muted, fontSize: 12),
                ),
            ],
          ),
          if (total > 0 && !bad) ...[
            const SizedBox(height: 10),
            LinearProgressIndicator(
              value: total == 0 ? null : (d.done + d.failed) / total,
            ),
          ],
          if (d.error != null) ...[
            const SizedBox(height: 8),
            Text(
              d.error!,
              style: const TextStyle(color: FliqColors.muted, fontSize: 13),
            ),
          ],
          if (d.mine && d.coinsRefunded > 0) ...[
            const SizedBox(height: 6),
            Text(
              '${d.coinsRefunded} coins returned to your wallet.',
              style: const TextStyle(color: FliqColors.success, fontSize: 12),
            ),
          ],
          if (d.mine && d.working) ...[
            const SizedBox(height: 8),
            TextButton(
              key: const Key('dream_cancel'),
              onPressed: busy ? null : onCancel,
              child: const Text('Stop making it'),
            ),
          ],
        ],
      ),
    );
  }
}

class _Ending extends StatelessWidget {
  const _Ending(this.name, {required this.path, required this.onRestart});
  final String name;
  final List<String> path;
  final VoidCallback onRestart;

  @override
  Widget build(BuildContext context) => Container(
    key: const Key('dream_ending'),
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      gradient: FliqColors.brandGradient,
      borderRadius: BorderRadius.circular(16),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'ENDING',
          style: TextStyle(
            fontSize: 11,
            letterSpacing: 1.2,
            color: Colors.white70,
          ),
        ),
        Text(
          name,
          style: const TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            color: Colors.white,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'Your path: ${path.join(' → ')}',
          style: const TextStyle(color: Colors.white, fontSize: 13),
        ),
        const SizedBox(height: 12),
        FilledButton(
          key: const Key('dream_restart'),
          style: FilledButton.styleFrom(
            backgroundColor: Colors.white,
            foregroundColor: Colors.black,
          ),
          onPressed: onRestart,
          child: const Text('Try another path'),
        ),
      ],
    ),
  );
}

/// The scene's AI video if there is one, else its AI picture, else nothing:
/// a scene without media just shows its words.
class _SceneMedia extends StatelessWidget {
  const _SceneMedia(this.s, {super.key});
  final DreamScene s;

  @override
  Widget build(BuildContext context) {
    Widget? child;
    if (s.videoUrl != null) {
      child = _SceneVideo(s.videoUrl!);
    } else if (s.imageUrl != null) {
      child = Image.network(
        s.imageUrl!,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) =>
            const Center(child: Icon(Icons.broken_image_outlined)),
      );
    } else if (s.imageStatus == 'queued' || s.imageStatus == 'running') {
      child = const Center(
        child: Text(
          'Drawing this scene…',
          style: TextStyle(color: FliqColors.muted),
        ),
      );
    }
    if (child == null) return const SizedBox.shrink();
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: AspectRatio(
        aspectRatio: 2 / 3,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(color: FliqColors.surface2, child: child),
            Positioned(
              left: 10,
              top: 10,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  s.videoUrl != null ? 'AI video' : 'AI picture',
                  style: const TextStyle(fontSize: 11, color: Colors.white),
                ),
              ),
            ),
            if (s.videoStatus == 'queued' || s.videoStatus == 'running')
              const Positioned(
                right: 10,
                top: 10,
                child: Chip(
                  label: Text(
                    'Video on the way',
                    style: TextStyle(fontSize: 11),
                  ),
                  visualDensity: VisualDensity.compact,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SceneVideo extends StatefulWidget {
  const _SceneVideo(this.url);
  final String url;

  @override
  State<_SceneVideo> createState() => _SceneVideoState();
}

class _SceneVideoState extends State<_SceneVideo> {
  late final VideoPlayerController _c = VideoPlayerController.networkUrl(
    Uri.parse(widget.url),
  );
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _c.setLooping(true);
    _c.initialize().then((_) {
      if (!mounted) return;
      setState(() => _ready = true);
      _c.play();
    }, onError: (_) {});
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _ready
      ? GestureDetector(
          onTap: () => _c.value.isPlaying ? _c.pause() : _c.play(),
          child: FittedBox(
            fit: BoxFit.cover,
            child: SizedBox(
              width: _c.value.size.width,
              height: _c.value.size.height,
              child: VideoPlayer(_c),
            ),
          ),
        )
      : const Center(child: CircularProgressIndicator());
}
