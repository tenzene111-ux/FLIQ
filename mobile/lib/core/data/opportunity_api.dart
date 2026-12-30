import '../models/opportunity.dart';
import 'fliq_api.dart';

/// FLIQ OPPORTUNITY calls (/api/opportunity).
extension OpportunityApi on FliqApi {
  Future<({List<Listing> listings, bool personalised})> listings({
    String tab = 'for-you',
    String? q,
    String? category,
  }) async {
    final j = await client.get(
      '/opportunity',
      query: {
        'tab': tab,
        if (q != null && q.isNotEmpty) 'q': q,
        if (category != null) 'category': category,
      },
    );
    return (
      listings: ((j['listings'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => Listing.fromJson(e.cast()))
          .toList(),
      personalised: j['personalised'] == true,
    );
  }

  Future<List<Listing>> listingsOf(String username) async {
    final j = await client.get('/opportunity/on/user/$username');
    return ((j['listings'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => Listing.fromJson(e.cast()))
        .toList();
  }

  Future<({Listing listing, int commissionPct})> listing(String code) async {
    final j = await client.get('/opportunity/$code');
    return (
      listing: Listing.fromJson((j['listing'] as Map).cast()),
      commissionPct: (j['commissionPct'] as num?)?.toInt() ?? 0,
    );
  }

  Future<Listing> createListing(Map<String, Object?> body) async {
    final j = await client.post('/opportunity', body: body);
    return Listing.fromJson((j['listing'] as Map).cast());
  }

  Future<Listing> updateListing(String code, Map<String, Object?> body) async {
    final j = await client.patch('/opportunity/$code', body: body);
    return Listing.fromJson((j['listing'] as Map).cast());
  }

  Future<void> applyTo(
    String code, {
    required String message,
    int proposedCoins = 0,
    List<Map<String, Object>> plan = const [],
  }) => client.post(
    '/opportunity/$code/apply',
    body: {'message': message, 'proposedCoins': proposedCoins, 'plan': plan},
  );

  Future<void> withdrawApplication(String code) =>
      client.delete('/opportunity/$code/apply');

  Future<List<Application>> applicationsFor(String code) async {
    final j = await client.get('/opportunity/$code/applications');
    return ((j['applications'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => Application.fromJson(e.cast()))
        .toList();
  }

  Future<void> setApplicationStatus(String id, String status) =>
      client.patch('/opportunity/applications/$id', body: {'status': status});

  Future<String> applicationChat(String id) async {
    final j = await client.post('/opportunity/applications/$id/chat');
    return j['conversationId'] as String;
  }

  Future<List<CreatorMatch>> matchesFor(String code) async {
    final j = await client.get('/opportunity/$code/matches');
    return ((j['matches'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => CreatorMatch.fromJson(e.cast()))
        .toList();
  }

  Future<void> inviteToApply(String code, String username) =>
      client.post('/opportunity/$code/invite', body: {'username': username});

  Future<MarketProfile> marketProfile() async =>
      MarketProfile.fromJson(await client.get('/opportunity/profile'));

  Future<MarketProfile> saveMarketProfile(Map<String, Object?> body) async =>
      MarketProfile.fromJson(
        await client.patch('/opportunity/profile', body: body),
      );

  Future<Deals> deals() async =>
      Deals.fromJson(await client.get('/opportunity/deals'));

  Future<Contract> proposeContract({
    required String applicationId,
    required String title,
    required String terms,
    required List<Map<String, Object?>> milestones,
  }) async {
    final j = await client.post(
      '/opportunity/contracts',
      body: {
        'applicationId': applicationId,
        'title': title,
        'terms': terms,
        'milestones': milestones,
      },
    );
    return Contract.fromJson((j['contract'] as Map).cast());
  }

  Future<Contract> contract(String code) async {
    final j = await client.get('/opportunity/contracts/$code');
    return Contract.fromJson((j['contract'] as Map).cast());
  }

  /// accept, decline or cancel
  Future<Contract> contractAction(String code, String action) async {
    final j = await client.post('/opportunity/contracts/$code/$action');
    return Contract.fromJson((j['contract'] as Map).cast());
  }

  /// fund, submit, approve, changes, refund or dispute
  Future<Contract> milestoneAction(
    String code,
    String milestoneId,
    String action, [
    Map<String, Object?>? body,
  ]) async {
    final j = await client.post(
      '/opportunity/contracts/$code/milestones/$milestoneId/$action',
      body: body,
    );
    return Contract.fromJson((j['contract'] as Map).cast());
  }

  Future<void> reportOpportunity({
    required String targetType,
    required String target,
    required String reason,
    String? details,
  }) => client.post(
    '/opportunity/report',
    body: {
      'targetType': targetType,
      'target': target,
      'reason': reason,
      if (details != null && details.isNotEmpty) 'details': details,
    },
  );
}
