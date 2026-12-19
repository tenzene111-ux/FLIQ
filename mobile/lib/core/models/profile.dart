import '../auth/fliq_user.dart';
import '../config/app_config.dart';

class FliqProfile {
  FliqProfile({
    required this.user,
    required this.followers,
    required this.following,
    required this.likes,
    required this.followStatus,
    required this.isOwn,
    this.liveId,
  });

  factory FliqProfile.fromJson(Map<String, dynamic> j) {
    final user = (j['user'] as Map).cast<String, dynamic>();
    final stats = (j['stats'] as Map?)?.cast<String, dynamic>() ?? const {};
    return FliqProfile(
      user: FliqUser.fromJson(user),
      followers: (stats['followers'] as num?)?.toInt() ?? 0,
      following: (stats['following'] as num?)?.toInt() ?? 0,
      likes: (stats['likes'] as num?)?.toInt() ?? 0,
      followStatus: (j['followStatus'] as String?) ?? 'none',
      isOwn: (user['isOwn'] as bool?) ?? false,
      liveId: j['liveId'] as String?,
    );
  }

  final FliqUser user;
  int followers;
  final int following;
  final int likes;
  String followStatus; // none | pending | accepted
  final bool isOwn;
  final String? liveId;
}

/// An account suggested to follow.
class SuggestedUser {
  const SuggestedUser({required this.user, required this.followerCount});

  factory SuggestedUser.fromJson(Map<String, dynamic> j) => SuggestedUser(
    user: FliqUser.fromJson(j),
    followerCount: (j['followerCount'] as num?)?.toInt() ?? 0,
  );

  final FliqUser user;
  final int followerCount;
}

/// A favorites folder (the website calls them collections).
class FavoriteFolder {
  const FavoriteFolder({
    required this.id,
    required this.name,
    this.count = 0,
    this.coverUrl,
  });

  factory FavoriteFolder.fromJson(Map<String, dynamic> j) => FavoriteFolder(
    id: j['id'] as String,
    name: (j['name'] as String?) ?? '',
    count: (j['count'] as num?)?.toInt() ?? 0,
    coverUrl: AppConfig.mediaUrl(j['coverUrl'] as String?),
  );

  final String id;
  final String name;
  final int count;
  final String? coverUrl;
}
