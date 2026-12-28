import '../auth/two_step.dart';
import 'fliq_api.dart';

/// Turning 2-step verification on and off.
extension TwoStepApi on FliqApi {
  static const _path = '/auth/two-step';

  Future<TwoStepStatus> twoStepStatus() async =>
      TwoStepStatus.fromJson(await client.get(_path));

  /// Starts a method. For [TwoStepMethod.app] returns the key and its link;
  /// for email the code is on its way.
  Future<({String? secret, String? link})> startTwoStep(
    TwoStepMethod method,
    String password,
  ) async {
    final r = await client.post(
      '$_path/setup',
      body: {'method': method.name, 'password': password},
    );
    return (secret: r['secret'] as String?, link: r['link'] as String?);
  }

  /// Turns a method on with its first code. Returns backup codes when it's
  /// the first method.
  Future<List<String>?> enableTwoStep(TwoStepMethod method, String code) async {
    // From here the server only takes the FLIQ token from this account, so
    // the Supabase session has to go first, or this phone would be signed out.
    await client.tokenStorage.saveSupabaseSession(null);
    final r = await client.post(
      '$_path/enable',
      body: {'method': method.name, 'code': code},
    );
    return (r['backupCodes'] as List?)?.cast<String>();
  }

  Future<TwoStepStatus> disableTwoStep(
    TwoStepMethod method,
    String password,
  ) async => TwoStepStatus.fromJson(
    await client.post(
      '$_path/disable',
      body: {'method': method.name, 'password': password},
    ),
  );

  Future<List<String>> newBackupCodes(String password) async =>
      ((await client.post(
                '$_path/backup-codes',
                body: {'password': password},
              ))['backupCodes']
              as List)
          .cast<String>();
}
