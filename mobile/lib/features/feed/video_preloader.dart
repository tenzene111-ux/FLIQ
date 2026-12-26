import 'package:video_player/video_player.dart';

import '../../core/models/video.dart';

/// Opens a player for [v]: the full-quality MP4 when there is one, falling
/// back to the adaptive Cloudflare Stream version (the MP4 copy can still be
/// on its way just after posting). Null if neither plays.
Future<VideoPlayerController?> openPlayer(FliqVideo v) async {
  final url = v.playbackUrl;
  if (url == null) return null;
  final first = VideoPlayerController.networkUrl(Uri.parse(url));
  try {
    await first.initialize();
    await first.setLooping(true);
    return first;
  } catch (_) {
    await first.dispose();
  }
  final other = url == v.videoUrl ? v.hlsUrl : v.videoUrl;
  if (other == null || other == url) return null;
  final fallback = VideoPlayerController.networkUrl(Uri.parse(other));
  try {
    await fallback.initialize();
    await fallback.setLooping(true);
    return fallback;
  } catch (_) {
    await fallback.dispose();
    return null;
  }
}

/// Gets the next videos in the feed ready before they're swiped to, so they
/// start instantly (Phase 4). Holds at most the players it was last asked to
/// warm; a page takes its player over with [take].
class VideoPreloader<T> {
  VideoPreloader({required this.open, required this.close});

  final Future<T?> Function(FliqVideo video) open;
  final Future<void> Function(T player) close;
  final Map<String, Future<T?>> _warming = {};

  /// Starts loading [upcoming] and lets go of anything else it was holding.
  void warm(Iterable<FliqVideo> upcoming) {
    final wanted = {
      for (final v in upcoming)
        if (!v.isPhoto) v.id: v,
    };
    for (final id in _warming.keys.toList()) {
      if (!wanted.containsKey(id)) _release(_warming.remove(id)!);
    }
    wanted.forEach((id, v) => _warming.putIfAbsent(id, () => open(v)));
  }

  /// The ready (or loading) player for [videoId], handed over to the caller.
  Future<T?>? take(String videoId) => _warming.remove(videoId);

  /// Ids currently being held (for tests).
  Iterable<String> get held => _warming.keys;

  void clear() {
    for (final f in _warming.values) {
      _release(f);
    }
    _warming.clear();
  }

  void _release(Future<T?> pending) {
    pending.then((p) => p == null ? null : close(p)).catchError((_) {});
  }
}
