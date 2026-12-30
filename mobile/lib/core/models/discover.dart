import '../auth/fliq_user.dart';
import '../config/app_config.dart';
import 'video.dart';

/// A creator in Discover or search results.
class CreatorCard {
  CreatorCard({required this.user, required this.followerCount});

  factory CreatorCard.fromJson(Map<String, dynamic> j) => CreatorCard(
    user: FliqUser.fromJson(j),
    followerCount: (j['followerCount'] as num?)?.toInt() ?? 0,
  );

  final FliqUser user;
  final int followerCount;
}

class TrendingHashtag {
  TrendingHashtag({
    required this.tag,
    required this.viewCount,
    required this.videoCount,
    this.thumbnails = const [],
  });

  factory TrendingHashtag.fromJson(Map<String, dynamic> j) => TrendingHashtag(
    tag: j['tag'] as String,
    viewCount: (j['viewCount'] as num?)?.toInt() ?? 0,
    videoCount: (j['videoCount'] as num?)?.toInt() ?? 0,
    thumbnails: ((j['thumbnails'] as List?) ?? const [])
        .map((t) => AppConfig.mediaUrl(t as String?))
        .whereType<String>()
        .toList(),
  );

  final String tag;
  final int viewCount;
  final int videoCount;
  final List<String> thumbnails;
}

class DiscoverCategory {
  DiscoverCategory({required this.slug, required this.label, this.color});

  factory DiscoverCategory.fromJson(Map<String, dynamic> j) => DiscoverCategory(
    slug: j['slug'] as String,
    label: (j['label'] as String?) ?? j['slug'] as String,
    color: j['color'] as String?,
  );

  final String slug;
  final String label;

  /// "#f43f5e", as on the website.
  final String? color;
}

/// What the Discover page shows (GET /discover).
class DiscoverData {
  DiscoverData({
    required this.hashtags,
    required this.creators,
    required this.categories,
  });

  factory DiscoverData.fromJson(Map<String, dynamic> j) => DiscoverData(
    hashtags: _list(j['hashtags'], TrendingHashtag.fromJson),
    creators: _list(j['creators'], CreatorCard.fromJson),
    categories: _list(j['categories'], DiscoverCategory.fromJson),
  );

  final List<TrendingHashtag> hashtags;
  final List<CreatorCard> creators;
  final List<DiscoverCategory> categories;
}

/// Search results (GET /search?q=).
class SearchResults {
  SearchResults({
    required this.users,
    required this.videos,
    required this.hashtags,
    this.sounds = const [],
  });

  factory SearchResults.fromJson(Map<String, dynamic> j) => SearchResults(
    users: _list(j['users'], CreatorCard.fromJson),
    videos: [
      ..._list(j['videos'], FliqVideo.fromJson),
      ..._list(j['photos'], FliqVideo.fromJson),
    ],
    hashtags: _list(j['hashtags'], TrendingHashtag.fromJson),
    sounds: _list(j['sounds'], SoundHit.fromJson),
  );

  final List<CreatorCard> users;
  final List<FliqVideo> videos;
  final List<TrendingHashtag> hashtags;
  final List<SoundHit> sounds;

  bool get isEmpty =>
      users.isEmpty && videos.isEmpty && hashtags.isEmpty && sounds.isEmpty;
}

List<T> _list<T>(Object? raw, T Function(Map<String, dynamic>) parse) =>
    ((raw as List?) ?? const [])
        .map((e) => parse((e as Map).cast<String, dynamic>()))
        .toList();

/// A sound in search results.
class SoundHit {
  SoundHit({
    required this.id,
    required this.title,
    required this.artist,
    this.coverUrl,
    this.videoCount = 0,
  });

  factory SoundHit.fromJson(Map<String, dynamic> j) => SoundHit(
    id: j['id'] as String,
    title: (j['title'] as String?) ?? 'Sound',
    artist: (j['artist'] as String?) ?? '',
    coverUrl: j['coverUrl'] as String?,
    videoCount: (j['videoCount'] as num?)?.toInt() ?? 0,
  );

  final String id;
  final String title;
  final String artist;
  final String? coverUrl;
  final int videoCount;
}
