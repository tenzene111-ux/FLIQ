import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import '../../core/data/fliq_api.dart';
import '../../core/models/capsule.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import '../feed/format.dart';
import '../profile/profile_screen.dart';
import 'future_screen.dart' show formatDay;

/// One time capsule: a countdown while sealed, its contents once open.
class CapsuleScreen extends StatefulWidget {
  const CapsuleScreen({super.key, required this.capsuleId});
  final String capsuleId;

  @override
  State<CapsuleScreen> createState() => _CapsuleScreenState();
}

class _CapsuleScreenState extends State<CapsuleScreen> {
  TimeCapsule? _capsule;
  String? _error;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final c = await context.read<FliqApi>().capsule(widget.capsuleId);
      if (!mounted) return;
      setState(() {
        _capsule = c;
        _error = null;
      });
      _tick?.cancel();
      if (c.isSealed) {
        // Counts down every second, and opens itself when the time comes.
        _tick = Timer.periodic(const Duration(seconds: 1), (_) {
          if (!mounted) return;
          if (!c.unlockAt.isAfter(DateTime.now())) {
            _tick?.cancel();
            _load();
          } else {
            setState(() {});
          }
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Delete this capsule?'),
        content: const Text("It's gone for good, for everyone."),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(d).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            key: const Key('capsule_delete_confirm'),
            onPressed: () => Navigator.of(d).pop(true),
            child: const Text(
              'Delete',
              style: TextStyle(color: Colors.redAccent),
            ),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await context.read<FliqApi>().deleteCapsule(widget.capsuleId);
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _capsule;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Time capsule'),
        actions: [
          if (c?.isMine ?? false)
            IconButton(
              key: const Key('capsule_delete'),
              tooltip: 'Delete',
              onPressed: _delete,
              icon: const Icon(Icons.delete_outline),
            ),
        ],
      ),
      body: c == null
          ? (_error == null
                ? const Center(child: CircularProgressIndicator())
                : EmptyState(
                    icon: Icons.lock_outline,
                    title: "Couldn't open this capsule",
                    message: _error,
                    actionLabel: 'Try again',
                    onAction: _load,
                  ))
          : c.isSealed
          ? _sealed(c)
          : _open(c),
    );
  }

  Widget _owner(TimeCapsule c) => InkWell(
    onTap: () => Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ProfileScreen(username: c.owner.username),
      ),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Avatar(url: c.owner.avatarUrl, name: c.owner.displayName, size: 28),
        const SizedBox(width: 8),
        Text(
          c.isMine ? 'Sealed by you' : 'From @${c.owner.username}',
          style: const TextStyle(color: FliqColors.muted),
        ),
      ],
    ),
  );

  Widget _sealed(TimeCapsule c) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: Column(
          children: [
            Container(
              width: 140,
              height: 140,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: FliqColors.brandGradient,
                boxShadow: [
                  BoxShadow(
                    color: FliqColors.magenta.withValues(alpha: 0.45),
                    blurRadius: 40,
                  ),
                ],
              ),
              child: const Icon(
                Icons.lock_clock_rounded,
                size: 64,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 24),
            Text(
              c.title,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 10),
            _owner(c),
            const SizedBox(height: 22),
            Text(
              timeUntil(c.unlockAt),
              key: const Key('capsule_countdown'),
              style: const TextStyle(
                fontSize: 30,
                fontWeight: FontWeight.w800,
                color: FliqColors.cyan,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'until it opens on ${formatDay(c.unlockAt)}',
              style: const TextStyle(color: FliqColors.muted),
            ),
            const SizedBox(height: 24),
            Text(
              [
                if (c.hasMedia) 'A photo or video is sealed inside.',
                'Nobody can open it before then, not even ${c.isMine ? 'you' : 'its maker'}.',
              ].join(' '),
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70),
            ),
            if (c.isMine) ...[
              const SizedBox(height: 10),
              Text(
                'Who can see it: ${c.audience.label}'
                '${c.recipientCount > 0 ? ' (${c.recipientCount})' : ''}',
                style: const TextStyle(color: FliqColors.muted, fontSize: 13),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _open(TimeCapsule c) {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text(
          c.title,
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        Align(alignment: Alignment.centerLeft, child: _owner(c)),
        const SizedBox(height: 4),
        Text(
          'Sealed ${formatDay(c.createdAt)} · opened ${formatDay(c.unlockAt)}',
          style: const TextStyle(color: FliqColors.muted, fontSize: 12.5),
        ),
        const SizedBox(height: 18),
        if (c.mediaUrl != null)
          ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: c.mediaType == 'video'
                ? _CapsuleVideo(url: c.mediaUrl!)
                : Image.network(
                    c.mediaUrl!,
                    key: const Key('capsule_image'),
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => const SizedBox(
                      height: 200,
                      child: Center(child: Icon(Icons.broken_image_outlined)),
                    ),
                  ),
          ),
        if (c.note != null && c.note!.isNotEmpty) ...[
          const SizedBox(height: 18),
          Text(
            c.note!,
            key: const Key('capsule_note'),
            style: const TextStyle(fontSize: 16, height: 1.45),
          ),
        ],
      ],
    );
  }
}

class _CapsuleVideo extends StatefulWidget {
  const _CapsuleVideo({required this.url});
  final String url;

  @override
  State<_CapsuleVideo> createState() => _CapsuleVideoState();
}

class _CapsuleVideoState extends State<_CapsuleVideo> {
  late final VideoPlayerController _player = VideoPlayerController.networkUrl(
    Uri.parse(widget.url),
  );

  @override
  void initState() {
    super.initState();
    _player.initialize().then((_) {
      if (!mounted) return;
      _player
        ..setLooping(true)
        ..play();
      setState(() {});
    });
  }

  @override
  void dispose() {
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_player.value.isInitialized) {
      return const AspectRatio(
        aspectRatio: 9 / 16,
        child: Center(child: CircularProgressIndicator()),
      );
    }
    return GestureDetector(
      onTap: () => _player.value.isPlaying ? _player.pause() : _player.play(),
      child: AspectRatio(
        aspectRatio: _player.value.aspectRatio,
        child: VideoPlayer(_player),
      ),
    );
  }
}
