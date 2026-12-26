import 'package:fliq_mobile/core/auth/supabase_session.dart';
import 'package:fliq_mobile/core/storage/token_storage.dart';

/// Test-only stand-in for SecureTokenStorage: `flutter test` has no
/// platform channels, so the real FlutterSecureStorage can't run here.
class InMemoryTokenStorage implements TokenStorage {
  InMemoryTokenStorage([this._token, this.supabase]);
  String? _token;
  SupabaseSession? supabase;
  String? accounts;

  @override
  Future<String?> readAccounts() async => accounts;

  @override
  Future<void> saveAccounts(String json) async => accounts = json;

  @override
  Future<void> saveToken(String token) async => _token = token;

  @override
  Future<String?> readToken() async => _token;

  @override
  Future<void> saveSupabaseSession(SupabaseSession? session) async =>
      supabase = session;

  @override
  Future<SupabaseSession?> readSupabaseSession() async => supabase;

  @override
  Future<void> clear() async {
    _token = null;
    supabase = null;
  }
}
