import '../models/cocreate.dart';
import '../networking/api_exception.dart';
import '../networking/api_client.dart';
import 'fliq_api.dart';

/// Thrown when a save or a suggestion clashes with a change saved meanwhile.
class CoConflictException implements Exception {
  CoConflictException(this.reply);
  final CoConflictReply reply;
  @override
  String toString() => reply.message;
}

/// FLIQ CO-CREATE calls (/api/cocreate).
extension CoCreateApi on FliqApi {
  String _p(String id) => '/cocreate/$id';
  CoProject _project(Map<String, dynamic> j) =>
      CoProject.fromJson((j['project'] as Map).cast<String, dynamic>());

  Future<CoProjectList> coProjects() async =>
      CoProjectList.fromJson(await client.get('/cocreate'));

  Future<CoProject> newCoProject(String title) async =>
      _project(await client.post('/cocreate', body: {'title': title}));

  Future<CoProject> coProject(String id) async =>
      _project(await client.get(_p(id)));

  Future<CoProject> renameCoProject(String id, String title) async =>
      _project(await client.patch(_p(id), body: {'title': title}));

  Future<void> deleteCoProject(String id) => client.delete(_p(id));

  /// Joins (or, with [accept] false, turns down) a project you're invited to.
  Future<CoProject?> joinCoProject(String id, {bool accept = true}) async {
    final r = await client.post('${_p(id)}/join', body: {'accept': accept});
    return r['project'] is Map ? _project(r) : null;
  }

  Future<void> leaveCoProject(String id) =>
      client.post('${_p(id)}/leave', body: const {});

  /// The shared edit; with [since] it says "unchanged" without the doc.
  Future<CoDoc> coDoc(String id, {int? since, bool editing = false}) async =>
      CoDoc.fromJson(
        await client.get(
          '${_p(id)}/doc',
          query: {
            if (since != null) 'since': '$since',
            if (editing) 'editing': '1',
          },
        ),
      );

  /// Saves the edit made from [baseVersion]. Throws [CoConflictException]
  /// when it clashes with a change saved meanwhile.
  Future<CoDoc> saveCoDoc(
    String id,
    int baseVersion,
    Map<String, Object?> doc,
  ) async {
    try {
      return CoDoc.fromJson(
        await client.put(
          '${_p(id)}/doc',
          body: {'baseVersion': baseVersion, 'doc': doc},
        ),
      );
    } on ApiException catch (e) {
      final body = e.body;
      if (e.statusCode == 409 && body != null && body['conflicts'] is List) {
        throw CoConflictException(CoConflictReply.fromJson(body));
      }
      rethrow;
    }
  }

  Future<List<CoVersion>> coVersions(String id) async =>
      ((await client.get('${_p(id)}/versions'))['versions'] as List? ?? [])
          .map((e) => CoVersion.fromJson((e as Map).cast<String, dynamic>()))
          .toList();

  Future<CoDoc> restoreCoVersion(String id, int version) async =>
      CoDoc.fromJson(
        await client.post(
          '${_p(id)}/versions/$version/restore',
          body: const {},
        ),
      );

  Future<CoProject> inviteToCoProject(
    String id,
    String username, {
    required String permission,
    required String creditRole,
  }) async => _project(
    await client.post(
      '${_p(id)}/members',
      body: {
        'username': username,
        'permission': permission,
        'creditRole': creditRole,
      },
    ),
  );

  Future<CoProject> changeCoMember(
    String id,
    String userId, {
    String? permission,
    String? creditRole,
  }) async => _project(
    await client.patch(
      '${_p(id)}/members/$userId',
      body: {'permission': ?permission, 'creditRole': ?creditRole},
    ),
  );

  Future<CoProject> removeCoMember(String id, String userId) async =>
      _project(await client.delete('${_p(id)}/members/$userId'));

  Future<CoProject> offerCoShare(String id, String userId, int pct) async =>
      _project(
        await client.post(
          '${_p(id)}/members/$userId/share',
          body: {'sharePct': pct},
        ),
      );

  Future<CoProject> answerCoShare(String id, bool accept) async => _project(
    await client.post('${_p(id)}/share/answer', body: {'accept': accept}),
  );

  Future<List<CoComment>> coComments(String id) async =>
      ((await client.get('${_p(id)}/comments'))['comments'] as List? ?? [])
          .map((e) => CoComment.fromJson((e as Map).cast<String, dynamic>()))
          .toList();

  Future<void> addCoComment(String id, String text, {double? atSecond}) =>
      client.post(
        '${_p(id)}/comments',
        body: {'text': text, 'atSecond': ?atSecond},
      );

  Future<void> resolveCoComment(String id, String commentId, bool resolved) =>
      client.post(
        '${_p(id)}/comments/$commentId/resolve',
        body: {'resolved': resolved},
      );

  Future<void> deleteCoComment(String id, String commentId) =>
      client.delete('${_p(id)}/comments/$commentId');

  Future<List<CoSuggestion>> coSuggestions(String id) async =>
      ((await client.get('${_p(id)}/suggestions'))['suggestions'] as List? ??
              [])
          .map((e) => CoSuggestion.fromJson((e as Map).cast<String, dynamic>()))
          .toList();

  Future<void> suggestCoChange(
    String id, {
    required String note,
    required int baseVersion,
    required Map<String, Object?> doc,
  }) => client.post(
    '${_p(id)}/suggestions',
    body: {'note': note, 'baseVersion': baseVersion, 'doc': doc},
  );

  /// Takes a suggestion. [prefer] settles a clash: 'suggestion' or 'current'.
  /// Throws [CoConflictException] when it clashes and [prefer] is null.
  Future<CoDoc> acceptCoSuggestion(
    String id,
    String suggestionId, {
    String? prefer,
  }) async {
    try {
      return CoDoc.fromJson(
        await client.post(
          '${_p(id)}/suggestions/$suggestionId/accept',
          body: {'prefer': ?prefer},
        ),
      );
    } on ApiException catch (e) {
      final body = e.body;
      if (e.statusCode == 409 && body != null && body['conflicts'] is List) {
        throw CoConflictException(CoConflictReply.fromJson(body));
      }
      rethrow;
    }
  }

  Future<void> declineCoSuggestion(String id, String suggestionId) => client
      .post('${_p(id)}/suggestions/$suggestionId/decline', body: const {});

  Future<void> withdrawCoSuggestion(String id, String suggestionId) => client
      .post('${_p(id)}/suggestions/$suggestionId/withdraw', body: const {});

  /// Links the posted video to the project, crediting everyone in FLIQ DNA.
  Future<CoProject> publishCoProject(String id, String videoId) async =>
      _project(
        await client.post('${_p(id)}/publish', body: {'videoId': videoId}),
      );

  /// Uploads a clip, sound or voice-over for a project; returns its link.
  Future<String> uploadCoMedia(UploadFile file) async {
    final slot = await client.post(
      '/uploads/direct',
      body: {'kind': 'cocreate', 'contentType': file.contentType},
    );
    final status = await client.putToUrl(slot['uploadUrl'] as String, file);
    if (status < 200 || status >= 300) {
      throw ApiException(status, "The upload didn't go through. Try again.");
    }
    return slot['publicUrl'] as String;
  }
}
