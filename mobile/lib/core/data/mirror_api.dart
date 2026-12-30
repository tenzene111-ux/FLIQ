import '../models/mirror.dart';
import 'fliq_api.dart';

/// FLIQ MIRROR calls (/api/mirror).
extension MirrorApi on FliqApi {
  Future<MirrorSpace> mirrorSpace(String username) async {
    final j = await client.get('/mirror/u/${Uri.encodeComponent(username)}');
    return MirrorSpace.fromJson((j['mirror'] as Map).cast());
  }

  Future<void> mirrorVisit(String username) =>
      client.post('/mirror/u/${Uri.encodeComponent(username)}/visit');

  Future<void> mirrorTap(String username, MirrorObject o) => client.post(
    '/mirror/u/${Uri.encodeComponent(username)}/tap',
    body: {'kind': o.kind, 'id': o.id},
  );

  Future<({String name, List<Map<String, dynamic>> videos})> mirrorCollection(
    String username,
    String id,
  ) async {
    final j = await client.get(
      '/mirror/u/${Uri.encodeComponent(username)}/collections/$id',
    );
    final c = (j['collection'] as Map).cast<String, dynamic>();
    return (
      name: (c['name'] as String?) ?? 'Collection',
      videos: ((c['videos'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => e.cast<String, dynamic>())
          .toList(),
    );
  }

  Future<MirrorMine> myMirror() async => _mine(await client.get('/mirror/me'));

  Future<MirrorMine> saveMirror({
    required bool enabled,
    required String template,
    required String theme,
    String? title,
    String? welcome,
    required List<MirrorItem> items,
  }) async => _mine(
    await client.put(
      '/mirror/me',
      body: {
        'enabled': enabled,
        'template': template,
        'theme': theme,
        'title': title,
        'welcome': welcome,
        'items': [for (final i in items) i.toJson()],
      },
    ),
  );

  MirrorMine _mine(Map<String, dynamic> j) {
    final stats = ((j['stats'] as Map?) ?? const {}).cast<String, dynamic>();
    return MirrorMine(
      settings: MirrorSettings.fromJson(
        ((j['settings'] as Map?) ?? const {}).cast(),
      ),
      options: ((j['options'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => MirrorOption.fromJson(e.cast()))
          .toList(),
      visits: (stats['visits'] as num?)?.toInt() ?? 0,
      taps: (stats['taps'] as num?)?.toInt() ?? 0,
    );
  }
}
