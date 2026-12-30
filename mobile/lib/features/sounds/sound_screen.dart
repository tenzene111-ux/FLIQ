import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import '../../core/data/fliq_api.dart';
import '../../core/models/video.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import '../create/camera_screen.dart';
import '../create/edit_draft.dart';
import '../create/post_queue.dart' show kPostQueued;
import '../feed/format.dart';
import '../feed/video_grid.dart';
import '../feed/video_pager_screen.dart';

/// A sound's page, as on the website: play it, see the videos that use it,
/// and "Use this sound" to record with it.
class SoundScreen extends StatefulWidget {
  const SoundScreen({super.key, required this.soundId});

  final String soundId;

  @override
  State<SoundScreen> createState() => _SoundScreenState();
}

class _SoundScreenState extends State<SoundScreen> {
  late Future<(PickedSound, int, List<FliqVideo>)> _data;
  VideoPlayerController? _player;
  bool _playing = false;

  @override
  void initState() {
    super.initState();
    _data = context.read<FliqApi>().sound(widget.soundId);
  }

  @override
  void dispose() {
    _player?.dispose();
    super.dispose();
  }

  Future<void> _togglePlay(PickedSound s) async {
    if (_playing) {
      await _player?.pause();
      setState(() => _playing = false);
      return;
    }
    setState(() => _playing = true);
    try {
      if (_player == null) {
        final p = VideoPlayerController.networkUrl(Uri.parse(s.audioUrl));
        _player = p;
        await p.initialize();
        await p.setLooping(true);
      }
      await _player!.play();
    } catch (_) {
      if (mounted) setState(() => _playing = false);
    }
  }

  Future<void> _use(PickedSound s) async {
    await _player?.pause();
    if (!mounted) return;
    setState(() => _playing = false);
    final status = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => CameraScreen(sound: s),
      ),
    );
    if (status != null && status != kPostQueued && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            status == 'draft' ? 'Saved to your drafts.' : 'Posted to FLIQ!',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Sound')),
      body: FutureBuilder<(PickedSound, int, List<FliqVideo>)>(
        future: _data,
        builder: (context, snap) {
          if (snap.hasError) {
            return EmptyState(
              icon: Icons.music_off_outlined,
              title: "Couldn't load this sound",
              actionLabel: 'Try again',
              onAction: () => setState(
                () => _data = context.read<FliqApi>().sound(widget.soundId),
              ),
            );
          }
          if (!snap.hasData) return const SkeletonList(rows: 4);
          final (sound, count, videos) = snap.data!;
          return Stack(
            children: [
              CustomScrollView(
                slivers: [
                  SliverToBoxAdapter(child: _header(sound, count)),
                  if (videos.isEmpty)
                    const SliverFillRemaining(
                      hasScrollBody: false,
                      child: EmptyState(
                        icon: Icons.videocam_outlined,
                        title: 'No videos with this sound yet',
                        message: 'Be the first to use it.',
                      ),
                    )
                  else
                    SliverVideoGrid(
                      videos: videos,
                      onOpen: (i) => openVideoPager(context, videos, i),
                    ),
                  const SliverToBoxAdapter(child: SizedBox(height: 96)),
                ],
              ),
              Positioned(
                left: 24,
                right: 24,
                bottom: 24,
                child: SafeArea(
                  child: GradientButton(
                    key: const Key('use_this_sound'),
                    label: 'Use this sound',
                    icon: Icons.videocam,
                    onPressed: () => _use(sound),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _header(PickedSound s, int count) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      child: Row(
        children: [
          GestureDetector(
            key: const Key('sound_play'),
            onTap: () => _togglePlay(s),
            child: Container(
              width: 96,
              height: 96,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                gradient: FliqColors.brandDiagonal,
                image: s.coverUrl == null || s.coverUrl!.startsWith('data:')
                    ? null
                    : DecorationImage(
                        image: NetworkImage(s.coverUrl!),
                        fit: BoxFit.cover,
                      ),
              ),
              child: Center(
                child: CircleAvatar(
                  radius: 20,
                  backgroundColor: Colors.black45,
                  child: Icon(
                    _playing ? Icons.pause : Icons.play_arrow,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  s.artist.isEmpty ? 'Original sound' : s.artist,
                  style: const TextStyle(color: FliqColors.muted),
                ),
                const SizedBox(height: 4),
                Text(
                  '${formatCount(count)} video${count == 1 ? '' : 's'}',
                  style: const TextStyle(
                    color: FliqColors.muted2,
                    fontSize: 13,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
