import '../config/app_config.dart';
import '../models/proof.dart';
import 'fliq_api.dart';

/// FLIQ PROOF calls (/api/proof).
extension ProofApi on FliqApi {
  Future<ProofOverview> proofOverview() async =>
      ProofOverview.fromJson(await client.get('/proof/me'));

  Future<ProfileProof> profileProof(String username) async =>
      ProfileProof.fromJson(
        await client.get('/proof/users/${Uri.encodeComponent(username)}'),
      );

  /// Lists a skill and asks people you worked with to vouch for it.
  Future<Credential> askForSkill({
    required String title,
    String? detail,
    required List<String> ask,
    List<String> videoIds = const [],
  }) async {
    final r = await client.post(
      '/proof/skills',
      body: {
        'title': title,
        if (detail != null && detail.isNotEmpty) 'detail': detail,
        'ask': ask,
        'videoIds': videoIds,
      },
    );
    return Credential.fromJson(
      (r['credential'] as Map).cast<String, dynamic>(),
    );
  }

  Future<void> setCredentialVisibility(String id, String visibility) =>
      client.patch('/proof/credentials/$id', body: {'visibility': visibility});

  Future<void> deleteCredential(String id) =>
      client.delete('/proof/credentials/$id');

  /// Returns the skill's status afterwards: pending, active or flagged.
  Future<String> vouchFor(String credentialId, {String? note}) async {
    final r = await client.post(
      '/proof/credentials/$credentialId/vouch',
      body: {if (note != null && note.isNotEmpty) 'note': note},
    );
    return (r['status'] as String?) ?? 'pending';
  }

  Future<void> withdrawVouch(String credentialId) =>
      client.delete('/proof/credentials/$credentialId/vouch');

  Future<void> declineVouch(String credentialId) =>
      client.post('/proof/credentials/$credentialId/decline', body: const {});

  Future<void> reportCredential(String credentialId, String reason) =>
      client.post(
        '/proof/credentials/$credentialId/report',
        body: {'reason': reason},
      );

  Future<ProofShareLink> makeProofShare({
    required List<String> credentialIds,
    bool includeCollabs = false,
    String? label,
    int? expiresInDays = 30,
  }) async {
    final r = await client.post(
      '/proof/shares',
      body: {
        'credentialIds': credentialIds,
        'includeCollabs': includeCollabs,
        if (label != null && label.isNotEmpty) 'label': label,
        'expiresInDays': expiresInDays,
      },
    );
    return ProofShareLink.fromJson((r['share'] as Map).cast<String, dynamic>());
  }

  Future<void> stopProofShare(String id) => client.delete('/proof/shares/$id');

  Future<ProofSettings> saveProofSettings({
    bool? showOnProfile,
    String? collabVisibility,
  }) async {
    final r = await client.patch(
      '/proof/settings',
      body: {
        'showOnProfile': ?showOnProfile,
        'collabVisibility': ?collabVisibility,
      },
    );
    return ProofSettings.fromJson(
      (r['settings'] as Map).cast<String, dynamic>(),
    );
  }
}

/// The public page anyone can open to check a credential.
String proofCheckUrl(String code) => '${AppConfig.siteUrl}/proof/v/$code';

/// A share link's public page.
String proofShareUrl(String token) => '${AppConfig.siteUrl}/proof/s/$token';
