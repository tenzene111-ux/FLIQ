import 'package:fliq_mobile/core/storage/token_storage.dart';

/// Test-only stand-in for SecureTokenStorage: `flutter test` has no
/// platform channels, so the real FlutterSecureStorage can't run here.
class InMemoryTokenStorage implements TokenStorage {
  InMemoryTokenStorage([this._token]);
  String? _token;

  @override
  Future<void> saveToken(String token) async => _token = token;

  @override
  Future<String?> readToken() async => _token;

  @override
  Future<void> clear() async => _token = null;
}
