import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/fliq_api.dart';
import '../../core/data/mirror_api.dart';
import '../../core/models/mirror.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../feed/video_page.dart';
import '../inbox/chat_screen.dart';
import 'mirror_3d_view.dart';
import 'mirror_editor_screen.dart';
import 'mirror_engine.dart';

/// FLIQ MIRROR: a creator's space, built from their public videos,
/// collections, projects and communities. 3D by default, with a light 2D
/// view for slower phones or anyone who prefers it.
class MirrorScreen extends StatefulWidget {
  const MirrorScreen({super.key, required this.username});
  final String username;

  /// Remembered for this app session once someone switches.
  static bool? prefer2D;

  @override
  State<MirrorScreen> createState() => _MirrorScreenState();
}

class _MirrorScreenState extends State<MirrorScreen> {
  MirrorSpace? _space;
  String? _error;
  bool? _flat;
  final _view = GlobalKey<Mirror3DViewState>();

  @override
  void initState() {
    super.initState();
    _load(countVisit: true);
  }

  Future<void> _load({bool countVisit = false}) async {
    final api = context.read<FliqApi>();
    try {
      final s = await api.mirrorSpace(widget.username);
      if (!mounted) return;
      setState(() {
        _space = s;
        _error = null;
      });
      if (countVisit && !s.mine) api.mirrorVisit(widget.username).ignore();
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  bool get _is2D =>
      _flat ??
      MirrorScreen.prefer2D ??
      MediaQuery.of(context).disableAnimations;

  Future<void> _open(MirrorObject o) async {
    final s = _space;
    if (s == null) return;
    final api = context.read<FliqApi>();
    if (!s.mine) api.mirrorTap(widget.username, o).ignore();
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final videoId = o.open['videoId'] as String?;
    try {
      switch (o.kind) {
        case 'collection':
          await nav.push(
            MaterialPageRoute<void>(
              builder: (_) =>
                  MirrorCollectionScreen(username: widget.username, id: o.id),
            ),
          );
        case 'community':
          if (o.open['joined'] != true) await api.joinChannel(o.id);
          await nav.push(
            MaterialPageRoute<void>(
              builder: (_) => ChatScreen(
                conversationId: o.id,
                title: o.title,
                isGroup: true,
              ),
            ),
          );
          if (mounted) _load();
        default:
          if (videoId != null) {
            await nav.push(
              MaterialPageRoute<void>(
                builder: (_) => MirrorVideoScreen(videoId: videoId),
              ),
            );
          }
      }
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _edit() async {
    final saved = await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute(builder: (_) => const MirrorEditorScreen()));
    if (saved == true && mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final s = _space;
    return Scaffold(
      backgroundColor: s == null ? null : paletteOf(s.theme).floor,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.black26,
        title: Text(s?.title ?? 'Space'),
        actions: [
          if (s != null)
            IconButton(
              key: const Key('mirror_toggle'),
              tooltip: _is2D ? '3D view' : 'Simple view',
              icon: Icon(
                _is2D ? Icons.view_in_ar_rounded : Icons.grid_view_rounded,
              ),
              onPressed: () => setState(() {
                _flat = !_is2D;
                MirrorScreen.prefer2D = _flat;
              }),
            ),
          if (s?.mine == true)
            IconButton(
              key: const Key('mirror_edit'),
              tooltip: 'Customise',
              icon: const Icon(Icons.tune_rounded),
              onPressed: _edit,
            ),
        ],
      ),
      body: s == null
          ? Center(
              child: _error != null
                  ? Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        _error!,
                        key: const Key('mirror_error'),
                        textAlign: TextAlign.center,
                      ),
                    )
                  : const CircularProgressIndicator(),
            )
          : s.objects.isEmpty
          ? _empty(s)
          : Stack(
              children: [
                Positioned.fill(
                  child: _is2D
                      ? _Flat(space: s, onOpen: _open)
                      : Mirror3DView(key: _view, space: s, onOpen: _open),
                ),
                if (!_is2D) ..._overlay(s),
              ],
            ),
    );
  }

  Widget _empty(MirrorSpace s) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.view_in_ar_rounded,
            size: 56,
            color: FliqColors.purple,
          ),
          const SizedBox(height: 12),
          Text(
            s.mine
                ? 'Your space is empty. Post a video or add things to it, and it fills itself.'
                : "@${s.owner.username}'s space is empty for now.",
            textAlign: TextAlign.center,
          ),
          if (s.mine) ...[
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _edit,
              child: const Text('Customise my space'),
            ),
          ],
        ],
      ),
    ),
  );

  List<Widget> _overlay(MirrorSpace s) {
    final top = MediaQuery.of(context).padding.top + kToolbarHeight + 8;
    return [
      if (s.welcome != null || s.mine)
        Positioned(
          left: 16,
          right: 16,
          top: top,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.black45,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              s.mine
                  ? '${s.visits ?? 0} visits · ${s.taps ?? 0} things opened${s.enabled ? '' : ' · Turned off: only you can see it'}'
                  : s.welcome!,
              key: const Key('mirror_banner'),
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white, fontSize: 13),
            ),
          ),
        ),
      Positioned(
        left: 16,
        right: 16,
        bottom: MediaQuery.of(context).padding.bottom + 20,
        child: Row(
          children: [
            _round(
              Icons.chevron_left_rounded,
              'mirror_prev',
              () => _view.currentState?.step(-1),
            ),
            const Expanded(
              child: Text(
                'Drag to look around · drag up to walk · tap to go closer, tap again to open',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white70, fontSize: 12),
              ),
            ),
            _round(
              Icons.chevron_right_rounded,
              'mirror_next',
              () => _view.currentState?.step(1),
            ),
          ],
        ),
      ),
    ];
  }

  Widget _round(IconData i, String key, VoidCallback on) => Material(
    color: Colors.black45,
    shape: const CircleBorder(),
    child: IconButton(
      key: Key(key),
      icon: Icon(i, color: Colors.white),
      onPressed: on,
    ),
  );
}

/// The light 2D view: the same things as a simple grid.
class _Flat extends StatelessWidget {
  const _Flat({required this.space, required this.onOpen});
  final MirrorSpace space;
  final ValueChanged<MirrorObject> onOpen;

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(space.theme);
    final pad = MediaQuery.of(context).padding.top + kToolbarHeight + 12;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [p.skyTop, p.floor],
        ),
      ),
      child: CustomScrollView(
        key: const Key('mirror_2d'),
        slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(16, pad, 16, 8),
            sliver: SliverToBoxAdapter(
              child: Text(
                space.mine
                    ? '${space.visits ?? 0} visits · ${space.taps ?? 0} things opened'
                    : space.welcome ??
                          "Everything in @${space.owner.username}'s space",
                style: const TextStyle(color: Colors.white70),
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            sliver: SliverGrid.builder(
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                childAspectRatio: 0.78,
              ),
              itemCount: space.objects.length,
              itemBuilder: (_, i) {
                final o = space.objects[i];
                return GestureDetector(
                  key: Key('mirror_flat_${o.id}'),
                  onTap: () => onOpen(o),
                  child: LayoutBuilder(
                    builder: (_, c) => MirrorPanel(
                      object: o,
                      width: c.maxWidth,
                      height: c.maxHeight,
                      accent: p.accent,
                      centre: i == 0,
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// A collection shown in someone's space: its public videos.
class MirrorCollectionScreen extends StatelessWidget {
  const MirrorCollectionScreen({
    super.key,
    required this.username,
    required this.id,
  });
  final String username;
  final String id;

  @override
  Widget build(BuildContext context) {
    final load = context.read<FliqApi>().mirrorCollection(username, id);
    return FutureBuilder(
      future: load,
      builder: (context, snap) {
        final c = snap.data;
        return Scaffold(
          appBar: AppBar(title: Text(c?.name ?? 'Collection')),
          body: snap.hasError
              ? Center(
                  child: Text(
                    snap.error is ApiException
                        ? (snap.error! as ApiException).message
                        : "This collection couldn't load.",
                  ),
                )
              : c == null
              ? const Center(child: CircularProgressIndicator())
              : c.videos.isEmpty
              ? const Center(child: Text('No public videos here yet.'))
              : GridView.builder(
                  padding: const EdgeInsets.all(4),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    childAspectRatio: 0.7,
                    mainAxisSpacing: 4,
                    crossAxisSpacing: 4,
                  ),
                  itemCount: c.videos.length,
                  itemBuilder: (_, i) {
                    final v = c.videos[i];
                    final thumb = v['thumbnailUrl'] as String?;
                    return GestureDetector(
                      key: Key('mirror_coll_${v['id']}'),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) =>
                              MirrorVideoScreen(videoId: v['id'] as String),
                        ),
                      ),
                      child: Container(
                        color: FliqColors.surface3,
                        child: thumb != null && thumb.isNotEmpty
                            ? Image.network(
                                thumb,
                                fit: BoxFit.cover,
                                cacheWidth: 300,
                                errorBuilder: (_, _, _) => const SizedBox(),
                              )
                            : const Icon(Icons.play_arrow_rounded),
                      ),
                    );
                  },
                ),
        );
      },
    );
  }
}

/// Plays one video opened from a space.
class MirrorVideoScreen extends StatefulWidget {
  const MirrorVideoScreen({super.key, required this.videoId});
  final String videoId;

  @override
  State<MirrorVideoScreen> createState() => _MirrorVideoScreenState();
}

class _MirrorVideoScreenState extends State<MirrorVideoScreen> {
  late final _video = context.read<FliqApi>().video(widget.videoId);

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    extendBodyBehindAppBar: true,
    appBar: AppBar(backgroundColor: Colors.transparent),
    body: FutureBuilder(
      future: _video,
      builder: (context, snap) {
        if (snap.hasError) {
          return const Center(
            child: Text(
              "This video couldn't load.",
              style: TextStyle(color: FliqColors.muted),
            ),
          );
        }
        final v = snap.data;
        if (v == null) return const Center(child: CircularProgressIndicator());
        return VideoPage(video: v, isActive: true);
      },
    ),
  );
}
