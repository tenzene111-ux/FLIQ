import '../models/comment.dart';
import '../models/profile.dart';
import '../models/video.dart';
import '../networking/api_client.dart';

typedef FeedTab = String; // 'foryou' | 'following'

class FeedPage {
  FeedPage(this.videos, this.nextOffset);
  final List<FliqVideo> videos;
  final int? nextOffset;
}

/// The FLIQ server endpoints the app's screens use. Same routes as the website.
class FliqApi {
  FliqApi(this.client);
  final ApiClient client;

  Future<FeedPage> feed(
    FeedTab tab, {
    int offset = 0,
    List<String> exclude = const [],
  }) async {
    final query = {'tab': tab, 'offset': '$offset'};
    // Tells the server what's already on screen so pages never repeat.
    if (tab == 'foryou' && exclude.isNotEmpty) {
      query['exclude'] = exclude
          .sublist(exclude.length > 200 ? exclude.length - 200 : 0)
          .join(',');
    }
    final data = await client.get('/videos/feed', query: query);
    final videos = ((data['videos'] as List?) ?? const [])
        .map((v) => FliqVideo.fromJson((v as Map).cast<String, dynamic>()))
        .toList();
    return FeedPage(videos, (data['nextOffset'] as num?)?.toInt());
  }

  Future<void> setLiked(String videoId, bool liked) => liked
      ? client.post('/videos/$videoId/like')
      : client.delete('/videos/$videoId/like');

  /// Watch time teaches the For You feed what this person likes.
  Future<void> recordView(
    String videoId, {
    required double watchSeconds,
    required bool completed,
  }) => client.post(
    '/videos/$videoId/view',
    body: {'watchSeconds': watchSeconds, 'completed': completed},
  );

  Future<void> recordShare(String videoId) =>
      client.post('/videos/$videoId/share', body: {'target': 'external'});

  Future<List<FliqComment>> comments(String videoId) async {
    final data = await client.get('/videos/$videoId/comments');
    return ((data['comments'] as List?) ?? const [])
        .map((c) => FliqComment.fromJson((c as Map).cast<String, dynamic>()))
        .toList();
  }

  Future<FliqComment> addComment(String videoId, String text) async {
    final data = await client.post(
      '/videos/$videoId/comments',
      body: {'text': text},
    );
    return FliqComment.fromJson(
      (data['comment'] as Map).cast<String, dynamic>(),
    );
  }

  Future<FliqProfile> profile(String username) async =>
      FliqProfile.fromJson(await client.get('/users/$username'));

  Future<List<FliqVideo>> profileVideos(String username) async {
    final data = await client.get(
      '/users/$username/videos',
      query: {'tab': 'videos'},
    );
    return ((data['videos'] as List?) ?? const [])
        .map((v) => FliqVideo.fromJson((v as Map).cast<String, dynamic>()))
        .toList();
  }

  /// Returns the new follow status: none | pending (private account) | accepted.
  Future<String> setFollowing(String username, bool follow) async {
    final data = follow
        ? await client.post('/users/$username/follow')
        : await client.delete('/users/$username/follow');
    return (data['status'] as String?) ?? (follow ? 'accepted' : 'none');
  }
}
