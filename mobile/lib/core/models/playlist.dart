import '../auth/fliq_user.dart';
import '../config/app_config.dart';
import 'video.dart';

/// A creator's playlist: their own videos, in order.
class Playlist {
  const Playlist({
    required this.id,
    required this.name,
    this.videoCount = 0,
    this.coverUrl,
    this.user,
    this.isOwn = false,
  });

  factory Playlist.fromJson(Map<String, dynamic> j) => Playlist(
    id: j['id'] as String,
    name: (j['name'] as String?) ?? '',
    videoCount: (j['videoCount'] as num?)?.toInt() ?? 0,
    coverUrl: AppConfig.mediaUrl(j['coverUrl'] as String?),
    user: j['user'] is Map
        ? FliqUser.fromJson((j['user'] as Map).cast<String, dynamic>())
        : null,
    isOwn: (j['isOwn'] as bool?) ?? false,
  );

  final String id;
  final String name;
  final int videoCount;
  final String? coverUrl;

  /// Who made it (only when the playlist itself is opened).
  final FliqUser? user;
  final bool isOwn;
}

/// An opened playlist with the videos this viewer may see.
typedef PlaylistPage = ({Playlist playlist, List<FliqVideo> videos});
