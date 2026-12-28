import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';

import '../config/app_config.dart';
import '../networking/api_client.dart';
import '../networking/api_exception.dart';
import '../storage/token_storage.dart';
import 'fliq_user.dart';
import 'saved_accounts.dart';
import 'supabase_session.dart';
import 'two_step.dart';

typedef OpenSignInBrowser = Future<String> Function(String url);

enum SocialProvider {
  google('Google'),
  apple('Apple');

  const SocialProvider(this.label);
  final String label;
}

/// A friendly message for an error code the website sends back.
String socialSignInError(String? code, SocialProvider provider) {
  switch (code) {
    case 'google_not_configured':
    case 'apple_not_configured':
      return '${provider.label} sign-in isn\'t switched on yet. '
          'Use your email and password for now.';
    case 'suspended':
      return 'This account has been suspended.';
    default:
      return '${provider.label} sign-in didn\'t finish. Please try again.';
  }
}

/// Sign-up, sign-in and sign-out against the FLIQ server's /api/auth routes,
/// keeping the session tokens (FLIQ token, plus a Supabase session when the
/// server has Supabase sign-in on) in [TokenStorage].
class AuthRepository {
  AuthRepository({
    required this.apiClient,
    required this.tokenStorage,
    OpenSignInBrowser? openBrowser,
  }) : openBrowser = openBrowser ?? _openWithWebAuth;

  final ApiClient apiClient;
  final TokenStorage tokenStorage;

  /// Opens the sign-in page in a secure browser tab and returns the
  /// fliq://auth… address the website sends back. Swapped out in tests.
  final OpenSignInBrowser openBrowser;

  static Future<String> _openWithWebAuth(String url) =>
      FlutterWebAuth2.authenticate(url: url, callbackUrlScheme: 'fliq');

  /// Google or Apple sign-in, through the website's usual sign-in pages.
  /// A one-time secret ([verifier]) proves to the server that this app
  /// started the sign-in, so another app that catches the fliq:// link
  /// can't use it. Returns null if the person closed the sign-in page.
  Future<FliqUser?> signInWithProvider(SocialProvider provider) async {
    final verifier = _randomVerifier();
    final challenge = base64Url
        .encode(sha256.convert(utf8.encode(verifier)).bytes)
        .replaceAll('=', '');
    final start = Uri.parse(
      '${AppConfig.siteUrl.replaceAll(RegExp(r'/$'), '')}/api/auth/${provider.name}',
    ).replace(queryParameters: {'mobile': challenge});
    final String result;
    try {
      result = await openBrowser(start.toString());
    } catch (e) {
      // flutter_web_auth_2 throws when the person closes the page.
      if (e.toString().contains('CANCELED')) return null;
      rethrow;
    }
    final params = Uri.parse(result).queryParameters;
    final code = params['code'];
    if (code == null || code.isEmpty) {
      throw ApiException(400, socialSignInError(params['error'], provider));
    }
    final session = await apiClient.post(
      '/auth/mobile-exchange',
      body: {'code': code, 'verifier': verifier},
    );
    return _saveSession(session);
  }

  static String _randomVerifier() {
    final random = Random.secure();
    final bytes = List<int>.generate(32, (_) => random.nextInt(256));
    return base64Url.encode(bytes).replaceAll('=', '');
  }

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
      body: {'identifier': identifier, 'password': password, 'twoStep': true},
    );
    final ask = TwoStepAsk.fromJson(result['twoStep']);
    if (ask != null) throw TwoStepRequired(ask);
    return _saveSession(result);
  }

  /// The second step: [code] from the [method] the person chose.
  Future<FliqUser> finishTwoStep(
    TwoStepAsk ask,
    TwoStepMethod method,
    String code,
  ) async => _saveSession(
    await apiClient.post(
      '/auth/two-step/login',
      body: {'ticket': ask.ticket, 'method': method.name, 'code': code},
    ),
  );

  /// Emails a code for the second step.
  Future<void> emailTwoStepCode(TwoStepAsk ask) => apiClient.post(
    '/auth/two-step/login',
    body: {'ticket': ask.ticket, 'method': 'email'},
  );

  /// Null when there's no stored session or it's no longer valid.
  Future<FliqUser?> fetchCurrentUser() async {
    if (await tokenStorage.readToken() == null &&
        await tokenStorage.readSupabaseSession() == null)
      return null;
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

  Future<List<SavedAccount>> savedAccounts() async =>
      SavedAccount.listFrom(await tokenStorage.readAccounts());

  /// Keeps the signed-in account (with its current session) for switching.
  Future<void> rememberCurrent(FliqUser user) async {
    final token = await tokenStorage.readToken();
    if (token == null) return;
    final account = SavedAccount(
      userId: user.id,
      username: user.username,
      displayName: user.displayName,
      avatarUrl: user.avatarUrl,
      token: token,
      supabase: await tokenStorage.readSupabaseSession(),
    );
    final list = (await savedAccounts())
        .where((a) => a.userId != user.id)
        .toList();
    await tokenStorage.saveAccounts(
      SavedAccount.encode([account, ...list].take(maxSavedAccounts).toList()),
    );
  }

  Future<void> forget(String userId) async {
    final list = await savedAccounts();
    await tokenStorage.saveAccounts(
      SavedAccount.encode(list.where((a) => a.userId != userId).toList()),
    );
  }

  /// Makes [account] the signed-in one (its session becomes current).
  Future<void> useAccount(SavedAccount account) async {
    await tokenStorage.saveToken(account.token);
    await tokenStorage.saveSupabaseSession(account.supabase);
  }

  Future<FliqUser> _saveSession(Map<String, dynamic> result) async {
    final token = result['token'];
    if (token is! String)
      throw StateError('Server did not return a session token');
    await tokenStorage.saveToken(token);
    await tokenStorage.saveSupabaseSession(
      SupabaseSession.tryParse(result['supabase']),
    );
    return FliqUser.fromJson(result['user'] as Map<String, dynamic>);
  }
}
