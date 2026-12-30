import '../models/realm.dart';
import 'fliq_api.dart';

/// What came back from making a world: the draft, and how it was made.
typedef RealmMade = ({Realm realm, bool ai, String? note, int freeLeft});

/// FLIQ REALM calls (/api/realm).
extension RealmApi on FliqApi {
  Future<RealmOptions> realmOptions() async =>
      RealmOptions.fromJson(await client.get('/realm/options'));

  Future<List<Realm>> realmDiscover({String sort = 'popular', String q = ''}) =>
      _list(client.get('/realm/discover', query: {'sort': sort, 'q': q}));

  Future<List<Realm>> realmMine() => _list(client.get('/realm/mine'));

  Future<List<Realm>> realmsOf(String username) =>
      _list(client.get('/realm/user/${Uri.encodeComponent(username)}'));

  Future<RealmMade> realmGenerate(
    String prompt, {
    String? template,
    bool useCoin = false,
  }) async {
    final j = await client.post(
      '/realm/generate',
      body: {'prompt': prompt, 'template': ?template, 'useCoin': useCoin},
    );
    return (
      realm: _realm(j),
      ai: j['ai'] == true,
      note: j['note'] as String?,
      freeLeft: (j['freeLeft'] as num?)?.toInt() ?? 0,
    );
  }

  Future<Realm> realmGet(String code) async =>
      _realm(await client.get('/realm/w/$code'));

  Future<Realm> realmSave(
    String code, {
    String? title,
    String? description,
    String? template,
    String? theme,
    String? visibility,
    int? maxPlayers,
    List<RealmObject>? objects,
  }) async => _realm(
    await client.put(
      '/realm/w/$code',
      body: {
        'title': ?title,
        'description': ?description,
        'template': ?template,
        'theme': ?theme,
        'visibility': ?visibility,
        'maxPlayers': ?maxPlayers,
        if (objects != null) 'objects': [for (final o in objects) o.toJson()],
      },
    ),
  );

  Future<Realm> realmPublish(String code, bool publish) async => _realm(
    await client.post('/realm/w/$code/publish', body: {'publish': publish}),
  );

  Future<void> realmDelete(String code) => client.delete('/realm/w/$code');

  Future<Realm> realmAddMember(
    String code,
    String username,
    String role,
  ) async => _realm(
    await client.post(
      '/realm/w/$code/members',
      body: {'username': username, 'role': role},
    ),
  );

  Future<Realm> realmRemoveMember(String code, String username) async => _realm(
    await client.delete(
      '/realm/w/$code/members/${Uri.encodeComponent(username)}',
    ),
  );

  Future<({Realm realm, double x, double z})> realmJoin(String code) async {
    final j = await client.post('/realm/w/$code/join');
    final s = ((j['spawn'] as Map?) ?? const {}).cast<String, dynamic>();
    return (
      realm: _realm(j),
      x: (s['x'] as num?)?.toDouble() ?? 0,
      z: (s['z'] as num?)?.toDouble() ?? -500,
    );
  }

  Future<RealmTick> realmState(
    String code, {
    required double x,
    required double z,
    required double yaw,
    String? since,
  }) async => RealmTick.fromJson(
    await client.post(
      '/realm/w/$code/state',
      body: {'x': x, 'z': z, 'yaw': yaw, 'since': ?since},
    ),
  );

  /// Uses a thing: collect, answer a quiz, pass a checkpoint, read a sign.
  Future<Map<String, dynamic>> realmAct(
    String code,
    String objectId, {
    int? answer,
  }) => client.post(
    '/realm/w/$code/act',
    body: {'objectId': objectId, 'answer': ?answer},
  );

  Future<void> realmChat(String code, String text) =>
      client.post('/realm/w/$code/chat', body: {'text': text});

  Future<void> realmLeave(String code) => client.post('/realm/w/$code/leave');

  Future<void> realmReport(String code, String reason) =>
      client.post('/realm/w/$code/report', body: {'reason': reason});

  Realm _realm(Map<String, dynamic> j) =>
      Realm.fromJson((j['realm'] as Map).cast());

  Future<List<Realm>> _list(Future<Map<String, dynamic>> f) async =>
      ((await f)['realms'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => Realm.fromJson(e.cast()))
          .toList();
}
