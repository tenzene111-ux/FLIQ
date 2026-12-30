import '../models/dna.dart';
import 'fliq_api.dart';

/// FLIQ DNA calls (lineage, credits, rights, remix requests, claims, gifts).
extension DnaApi on FliqApi {
  String _v(String id) => '/videos/$id/dna';

  Future<VideoDna> dna(String videoId) async => VideoDna.fromJson(
    (await client.get(_v(videoId)))['dna'] as Map<String, dynamic>,
  );

  Future<Map<String, dynamic>> setRights(
    String videoId,
    Map<String, dynamic> changes,
  ) => client.put('${_v(videoId)}/rights', body: changes);

  Future<void> creditPerson(
    String videoId,
    String username,
    String role,
    int sharePct,
  ) => client.post(
    '${_v(videoId)}/contributors',
    body: {'username': username, 'role': role, 'sharePct': sharePct},
  );

  Future<void> changeCredit(
    String videoId,
    String userId, {
    String? role,
    int? sharePct,
  }) => client.patch(
    '${_v(videoId)}/contributors/$userId',
    body: {'role': ?role, 'sharePct': ?sharePct},
  );

  Future<void> removeCredit(String videoId, String userId) =>
      client.delete('${_v(videoId)}/contributors/$userId');

  Future<void> answerCredit(String videoId, String userId, bool accept) =>
      client.post(
        '${_v(videoId)}/contributors/$userId/answer',
        body: {'accept': accept},
      );

  Future<void> addSourceLink(String videoId, String label, String url) => client
      .post('${_v(videoId)}/attributions', body: {'label': label, 'url': url});

  Future<void> removeSourceLink(String videoId, String linkId) =>
      client.delete('${_v(videoId)}/attributions/$linkId');

  Future<void> askToRemix(String videoId, String kind, {String? note}) =>
      client.post(
        '${_v(videoId)}/remix-requests',
        body: {'kind': kind, 'note': ?note},
      );

  Future<void> decideRemix(String requestId, bool approve, {int? sharePct}) =>
      client.post(
        '/dna/remix-requests/$requestId/decide',
        body: {'approve': approve, 'sharePct': ?sharePct},
      );

  Future<void> cancelRemixRequest(String requestId) =>
      client.post('/dna/remix-requests/$requestId/cancel');

  Future<List<RemixRequestInfo>> remixRequests(String box) async {
    final data = await client.get('/dna/remix-requests', query: {'box': box});
    return ((data['requests'] as List?) ?? const [])
        .map(
          (r) => RemixRequestInfo.fromJson((r as Map).cast<String, dynamic>()),
        )
        .toList();
  }

  Future<List<MyCredit>> myCredits() async {
    final data = await client.get('/dna/credits');
    return ((data['credits'] as List?) ?? const [])
        .map((r) => MyCredit.fromJson((r as Map).cast<String, dynamic>()))
        .toList();
  }

  Future<List<CopyrightClaimInfo>> copyrightClaims(String box) async {
    final data = await client.get('/dna/claims', query: {'box': box});
    return ((data['claims'] as List?) ?? const [])
        .map(
          (r) =>
              CopyrightClaimInfo.fromJson((r as Map).cast<String, dynamic>()),
        )
        .toList();
  }

  Future<void> openCopyrightClaim(
    String videoId, {
    required String description,
    String? originalUrl,
    String? originalVideoId,
  }) => client.post(
    '${_v(videoId)}/claims',
    body: {
      'description': description,
      'originalUrl': ?originalUrl,
      'originalVideoId': ?originalVideoId,
      'confirm': true,
    },
  );

  Future<void> answerClaim(String claimId, String text) =>
      client.post('/dna/claims/$claimId/counter', body: {'text': text});

  Future<void> withdrawClaim(String claimId) =>
      client.post('/dna/claims/$claimId/withdraw');

  /// [requestId] is made once per tap, so a retry is never charged twice.
  Future<Map<String, dynamic>> giftVideo(
    String videoId,
    String giftId,
    int quantity,
    String requestId,
  ) => client.post(
    '${_v(videoId)}/gift',
    body: {'giftId': giftId, 'quantity': quantity, 'requestId': requestId},
  );
}
