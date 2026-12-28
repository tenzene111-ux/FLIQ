import '../models/playlist.dart';
import '../models/video.dart';
import '../networking/api_client.dart';
import '../networking/api_exception.dart';
import 'fliq_api.dart';

/// Playlists, scheduled posts, managing your own posts, and photos in comments.
extension PostsApi on FliqApi {
  List<FliqVideo> _videos(Map<String, dynamic> data) => [
    for (final v in (data['videos'] as List?) ?? const [])
      FliqVideo.fromJson((v as Map).cast<String, dynamic>()),
  ];

  Playlist _playlist(Map<String, dynamic> data) =>
      Playlist.fromJson((data['playlist'] as Map).cast<String, dynamic>());

  // ---- Playlists ----

  Future<List<Playlist>> playlistsOf(String username) async => [
    for (final p
        in ((await client.get(
                  '/playlists/u/${Uri.encodeComponent(username)}',
                ))['playlists']
                as List?) ??
            const [])
      Playlist.fromJson((p as Map).cast<String, dynamic>()),
  ];

  Future<PlaylistPage> playlist(String id) async {
    final data = await client.get('/playlists/$id');
    return (playlist: _playlist(data), videos: _videos(data));
  }

  Future<Playlist> createPlaylist(
    String name, [
    List<String> videoIds = const [],
  ]) async => _playlist(
    await client.post('/playlists', body: {'name': name, 'videoIds': videoIds}),
  );

  /// Renames a playlist and/or sets its videos and their order.
  Future<Playlist> updatePlaylist(
    String id, {
    String? name,
    List<String>? videoIds,
  }) async => _playlist(
    await client.patch(
      '/playlists/$id',
      body: {'name': ?name, 'videoIds': ?videoIds},
    ),
  );

  /// The videos stay; only the playlist goes.
  Future<void> deletePlaylist(String id) => client.delete('/playlists/$id');

  /// Moves one of your videos into a playlist, or out of any (null).
  Future<void> moveToPlaylist(String videoId, String? playlistId) => client
      .post('/playlists/video/$videoId', body: {'playlistId': playlistId});

  // ---- Scheduled posts ----

  Future<List<FliqVideo>> scheduledPosts() async =>
      _videos(await client.get('/scheduled-posts'));

  Future<void> reschedule(String videoId, DateTime at) => client.patch(
    '/scheduled-posts/$videoId',
    body: {'scheduledFor': at.toUtc().toIso8601String()},
  );

  Future<void> postScheduledNow(String videoId) =>
      client.post('/scheduled-posts/$videoId/publish');

  // ---- Your own posts ----

  Future<void> deleteVideo(String videoId) => client.delete('/videos/$videoId');

  /// Keeps a post at the top of your profile, or not; returns which.
  Future<bool> togglePin(String videoId) async =>
      ((await client.post('/videos/$videoId/pin'))['isPinned'] as bool?) ??
      false;

  /// Changes something already posted: only what's given.
  Future<FliqVideo> editPost(
    String videoId, {
    String? caption,
    String? privacy,
    bool? allowComments,
    bool? allowDuet,
    bool? allowStitch,
    bool? allowDownload,
  }) async => FliqVideo.fromJson(
    ((await client.patch(
              '/videos/$videoId',
              body: {
                'caption': ?caption,
                'privacy': ?privacy,
                'allowComments': ?allowComments,
                'allowDuet': ?allowDuet,
                'allowStitch': ?allowStitch,
                'allowDownload': ?allowDownload,
              },
            ))['video']
            as Map)
        .cast<String, dynamic>(),
  );

  /// Posts something saved in Drafts.
  Future<void> publishDraft(String videoId) =>
      client.patch('/videos/$videoId', body: {'status': 'published'});

  /// Uploads a photo for a comment; returns its address.
  Future<String> uploadCommentPhoto(UploadFile file) async {
    final Map<String, dynamic> slot;
    try {
      slot = await client.post(
        '/uploads/direct',
        body: {'kind': 'comment', 'contentType': file.contentType},
      );
    } on ApiException catch (e) {
      if (e.statusCode != 404) rethrow;
      throw ApiException(404, "Photo comments aren't available right now.");
    }
    final status = await client.putToUrl(slot['uploadUrl'] as String, file);
    if (status < 200 || status >= 300) {
      throw ApiException(status, "The photo didn't upload. Try again.");
    }
    return slot['publicUrl'] as String;
  }
}
