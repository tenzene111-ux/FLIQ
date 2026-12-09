import '../networking/api_client.dart';
import '../storage/token_storage.dart';
import 'fliq_user.dart';

/// Sign-up, sign-in and sign-out against the FLIQ server's /api/auth routes,
/// keeping the session token in [TokenStorage].
class AuthRepository {
  AuthRepository({required this.apiClient, required this.tokenStorage});

  final ApiClient apiClient;
  final TokenStorage tokenStorage;

  Future<FliqUser> register({
    required String email,
    required String password,
    required String username,
    required String displayName,
  }) async {
    final result = await apiClient.post(
      '/auth/signup',
      body: {
        'email': email,
        'password': password,
        'username': username,
        if (displayName.isNotEmpty) 'displayName': displayName,
      },
    );
    return _saveSession(result);
  }

  /// [identifier] is an email address or a username, like on the website.
  Future<FliqUser> login({
    required String identifier,
    required String password,
  }) async {
    final result = await apiClient.post(
      '/auth/login',
      body: {'identifier': identifier, 'password': password},
    );
    return _saveSession(result);
  }

  /// Null when there's no stored session or it's no longer valid.
  Future<FliqUser?> fetchCurrentUser() async {
    if (await tokenStorage.readToken() == null) return null;
    try {
      final result = await apiClient.get('/auth/me');
      final user = result['user'];
      if (user is! Map<String, dynamic>) {
        await tokenStorage.clear();
        return null;
      }
      return FliqUser.fromJson(user);
    } catch (_) {
      return null;
    }
  }

  Future<void> logout() => tokenStorage.clear();

  Future<FliqUser> _saveSession(Map<String, dynamic> result) async {
    final token = result['token'];
    if (token is! String)
      throw StateError('Server did not return a session token');
    await tokenStorage.saveToken(token);
    return FliqUser.fromJson(result['user'] as Map<String, dynamic>);
  }
}
