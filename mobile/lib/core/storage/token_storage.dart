import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../auth/supabase_session.dart';

/// Where the sign-in tokens live (the phone's secure keychain/keystore): the
/// FLIQ session token and, once Supabase sign-in is on, a Supabase session.
/// Abstracted so tests can use an in-memory fake.
abstract class TokenStorage {
  Future<void> saveToken(String token);
  Future<String?> readToken();

  /// Null removes the stored Supabase session.
  Future<void> saveSupabaseSession(SupabaseSession? session);
  Future<SupabaseSession?> readSupabaseSession();

  /// Signs out: removes both (the saved accounts list stays).
  Future<void> clear();

  /// Accounts signed in on this phone, for switching (JSON).
  Future<String?> readAccounts();
  Future<void> saveAccounts(String json);
}

class SecureTokenStorage implements TokenStorage {
  SecureTokenStorage({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;
  static const _key = 'fliq_session_token';
  static const _supabaseKey = 'fliq_supabase_session';
  static const _accountsKey = 'fliq_saved_accounts';

  @override
  Future<String?> readAccounts() => _storage.read(key: _accountsKey);

  @override
  Future<void> saveAccounts(String json) =>
      _storage.write(key: _accountsKey, value: json);

  @override
  Future<void> saveToken(String token) =>
      _storage.write(key: _key, value: token);

  @override
  Future<String?> readToken() => _storage.read(key: _key);

  @override
  Future<void> saveSupabaseSession(SupabaseSession? session) => session == null
      ? _storage.delete(key: _supabaseKey)
      : _storage.write(key: _supabaseKey, value: jsonEncode(session.toJson()));

  @override
  Future<SupabaseSession?> readSupabaseSession() async {
    final raw = await _storage.read(key: _supabaseKey);
    if (raw == null) return null;
    try {
      return SupabaseSession.tryParse(jsonDecode(raw));
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> clear() async {
    await _storage.delete(key: _key);
    await _storage.delete(key: _supabaseKey);
  }
}
