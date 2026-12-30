import '../auth/fliq_user.dart';
import '../models/live_host.dart';
import 'fliq_api.dart';

/// The host's side of a LIVE: opening the camera first, settings, pinned and
/// removed comments, moderators, and how it went.
extension LiveHostApi on FliqApi {
  /// What the phone needs to open the camera before the LIVE starts.
  Future<String> liveAppId() async =>
      (await client.get('/live-setup'))['appId'] as String;

  LiveSettings _settings(Map<String, dynamic> data) =>
      LiveSettings.fromJson((data['settings'] as Map).cast<String, dynamic>());

  Future<LiveSettings> liveSettings(String liveId) async =>
      _settings(await client.get('/live/$liveId/settings'));

  /// Saves only what's in [changes].
  Future<LiveSettings> saveLiveSettings(
    String liveId,
    Map<String, dynamic> changes,
  ) async =>
      _settings(await client.patch('/live/$liveId/settings', body: changes));

  Future<void> pinLiveComment(String liveId, String eventId) =>
      client.post('/live/$liveId/pin', body: {'eventId': eventId});

  Future<void> unpinLiveComment(String liveId) =>
      client.delete('/live/$liveId/pin');

  Future<void> removeLiveComment(String liveId, String eventId) =>
      client.delete('/live/$liveId/chat/${Uri.encodeComponent(eventId)}');

  Future<List<FliqUser>> liveModerators(String liveId) async =>
      (((await client.get('/live/$liveId/moderators'))['moderators']
                  as List?) ??
              const [])
          .map(
            (m) => FliqUser.fromJson(
              ((m as Map)['user'] as Map).cast<String, dynamic>(),
            ),
          )
          .toList();

  Future<void> addLiveModerator(String liveId, String username) =>
      client.post('/live/$liveId/moderators', body: {'username': username});

  Future<void> removeLiveModerator(String liveId, String username) => client
      .delete('/live/$liveId/moderators/${Uri.encodeComponent(username)}');

  /// Ends the LIVE and says how it went.
  Future<LiveSummary> finishLive(String liveId) async {
    final data = await client.post('/live/$liveId/end');
    return LiveSummary.fromJson(
      ((data['summary'] as Map?) ?? const {}).cast<String, dynamic>(),
    );
  }
}
