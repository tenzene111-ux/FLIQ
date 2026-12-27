import '../auth/fliq_user.dart';
import '../models/live_fans.dart';
import '../networking/api_exception.dart';
import 'fliq_api.dart';

/// LIVE goals, the gift ranking and Fan Clubs.
extension LiveFansApi on FliqApi {
  String _club(String username) =>
      '/fan-club/u/${Uri.encodeComponent(username)}';

  /// Sends one gift. After a lost connection it tries once more with the same
  /// id, so it's never charged twice.
  Future<void> sendGiftOnce(String liveId, String giftId) async {
    final requestId = FliqApi.newRequestId();
    try {
      await sendGift(liveId, giftId, requestId);
    } on ApiException catch (e) {
      if (e.statusCode != 0) rethrow;
      await sendGift(liveId, giftId, requestId);
    }
  }

  /// Host: sets the goal. [gifts] is each gift's id and how many.
  Future<LiveGoal?> setLiveGoal(
    String liveId,
    String description,
    Map<String, int> gifts,
  ) async => LiveGoal.fromJson(
    (await client.put(
      '/live/$liveId/goal',
      body: {
        'description': description,
        'gifts': [
          for (final g in gifts.entries) {'giftId': g.key, 'target': g.value},
        ],
      },
    ))['goal'],
  );

  Future<void> removeLiveGoal(String liveId) =>
      client.delete('/live/$liveId/goal');

  /// [week]: the host's last 7 days instead of this LIVE.
  Future<GiftRanking> giftRanking(String liveId, {bool week = false}) async =>
      GiftRanking.fromJson(
        await client.get(
          '/live/$liveId/ranking',
          query: {'period': week ? 'week' : 'live'},
        ),
      );

  Future<FanClubPage> fanClub(String username) async =>
      FanClubPage.fromJson(await client.get(_club(username)));

  Future<void> leaveFanClub(String username) => client.delete(_club(username));

  Future<List<MyFanClub>> myFanClubs() async => [
    for (final c
        in ((await client.get('/fan-club/mine'))['clubs'] as List?) ?? const [])
      (
        name: ((c as Map)['name'] as String?) ?? 'Fan Club',
        host: FliqUser.fromJson((c['host'] as Map).cast<String, dynamic>()),
        me: FanMembership.fromJson((c['me'] as Map).cast<String, dynamic>()),
      ),
  ];

  /// My own club's name, or whether it's on.
  Future<void> updateFanClub({String? name, bool? enabled}) =>
      client.patch('/fan-club', body: {'name': ?name, 'enabled': ?enabled});

  Future<void> removeFan(String username) =>
      client.delete('/fan-club/members/${Uri.encodeComponent(username)}');
}
