import '../auth/fliq_user.dart';
import '../models/family.dart';
import 'fliq_api.dart';

/// Family Pairing.
extension FamilyApi on FliqApi {
  String _teen(String username) =>
      '/family/teens/${Uri.encodeComponent(username)}';

  Future<FamilyOverview> family() async =>
      FamilyOverview.fromJson(await client.get('/family'));

  /// A code for the teen to scan or type in. Lasts 10 minutes.
  Future<String> familyCode() async =>
      (await client.post('/family/code'))['code'] as String;

  /// Whose code it is, to check before agreeing.
  Future<FliqUser> familyCodeOwner(String code) async => FliqUser.fromJson(
    ((await client.get(
              '/family/code/${Uri.encodeComponent(code)}',
            ))['parent']
            as Map)
        .cast(),
  );

  Future<FamilyOverview> joinFamily(String code) async =>
      FamilyOverview.fromJson(
        await client.post('/family/join', body: {'code': code}),
      );

  Future<FamilyRules> _rules(Future<Map<String, dynamic>> reply) async =>
      FamilyRules.fromJson(((await reply)['rules'] as Map).cast());

  /// Changes only the rules in [changes].
  Future<FamilyRules> setFamilyRules(
    String username,
    Map<String, dynamic> changes,
  ) => _rules(client.patch(_teen(username), body: changes));

  Future<FamilyRules> giveMoreTime(String username, int minutes) => _rules(
    client.post('${_teen(username)}/more', body: {'minutes': minutes}),
  );

  Future<void> unpairTeen(String username) => client.delete(_teen(username));

  /// The teen leaves (the rules stop 48 hours later), or stays after all.
  Future<FamilyOverview> leaveFamily({bool stay = false}) async =>
      FamilyOverview.fromJson(
        await (stay
            ? client.delete('/family/leave')
            : client.post('/family/leave')),
      );

  Future<FamilyOverview> reportScreenTime(String day, int seconds) async =>
      FamilyOverview.fromJson(
        await client.post(
          '/family/usage',
          body: {'day': day, 'seconds': seconds},
        ),
      );

  Future<void> askForMoreTime() => client.post('/family/ask');
}
