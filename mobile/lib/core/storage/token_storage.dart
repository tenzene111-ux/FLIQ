import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Where the session token lives (the phone's secure keychain/keystore).
/// Abstracted so tests can use an in-memory fake.
abstract class TokenStorage {
  Future<void> saveToken(String token);
  Future<String?> readToken();
  Future<void> clear();
}

class SecureTokenStorage implements TokenStorage {
  SecureTokenStorage({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;
  static const _key = 'fliq_session_token';

  @override
  Future<void> saveToken(String token) =>
      _storage.write(key: _key, value: token);

  @override
  Future<String?> readToken() => _storage.read(key: _key);

  @override
  Future<void> clear() => _storage.delete(key: _key);
}
