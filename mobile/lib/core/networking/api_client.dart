import 'dart:convert';

import 'package:http/http.dart' as http;

import '../auth/supabase_session.dart';
import '../storage/token_storage.dart';
import 'api_exception.dart';

/// Talks to the FLIQ server's /api routes (the same ones the website uses).
/// Sends the sign-in token as a Bearer header (the Supabase access token when
/// there is a Supabase session, renewing it shortly before it runs out;
/// otherwise the FLIQ token), identifies itself as the mobile client (so
/// sign-in returns the tokens), and turns error responses into [ApiException]
/// with the server's message.
class ApiClient {
  ApiClient({
    required this.baseUrl,
    required this.tokenStorage,
    http.Client? client,
    DateTime Function()? clock,
  }) : _client = client ?? http.Client(),
       _clock = clock ?? DateTime.now;

  final String baseUrl;
  final TokenStorage tokenStorage;
  final http.Client _client;
  final DateTime Function() _clock;
  Future<SupabaseSession?>? _refreshing;

  /// Called when the server says the session is no longer valid.
  void Function()? onUnauthorized;

  Future<Map<String, dynamic>> get(String path, {Map<String, String>? query}) =>
      _send('GET', path, query: query);

  Future<Map<String, dynamic>> post(
    String path, {
    Map<String, dynamic>? body,
  }) => _send('POST', path, body: body ?? const {});

  Future<Map<String, dynamic>> patch(
    String path, {
    Map<String, dynamic>? body,
  }) => _send('PATCH', path, body: body ?? const {});

  Future<Map<String, dynamic>> delete(String path) => _send('DELETE', path);

  Future<Map<String, dynamic>> _send(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? query,
  }) async {
    var uri = Uri.parse('$baseUrl$path');
    if (query != null && query.isNotEmpty)
      uri = uri.replace(queryParameters: {...uri.queryParameters, ...query});
    final headers = <String, String>{
      'Content-Type': 'application/json',
      'x-fliq-client': 'mobile',
    };
    final token = await _bearerToken();
    if (token != null) headers['Authorization'] = 'Bearer $token';
    final encoded = body != null ? jsonEncode(body) : null;

    final http.Response response;
    try {
      response = await switch (method) {
        'GET' => _client.get(uri, headers: headers),
        'POST' => _client.post(uri, headers: headers, body: encoded),
        'PATCH' => _client.patch(uri, headers: headers, body: encoded),
        'DELETE' => _client.delete(uri, headers: headers),
        _ => throw UnsupportedError('Unsupported method: $method'),
      };
    } catch (_) {
      throw ApiException(0, "Can't reach FLIQ. Check your connection.");
    }

    dynamic decoded;
    try {
      decoded = response.body.isEmpty
          ? <String, dynamic>{}
          : jsonDecode(response.body);
    } catch (_) {
      decoded = <String, dynamic>{};
    }
    if (response.statusCode >= 400) {
      if (response.statusCode == 401 && token != null) onUnauthorized?.call();
      throw ApiException(response.statusCode, _message(decoded));
    }
    return decoded is Map<String, dynamic> ? decoded : <String, dynamic>{};
  }

  /// The token to send: a fresh Supabase access token if there's a Supabase
  /// session (renewed when it has under a minute left), else the FLIQ token.
  Future<String?> _bearerToken() async {
    final session = await tokenStorage.readSupabaseSession();
    if (session != null) {
      if (!session.expiresSoon(_clock())) return session.accessToken;
      final fresh = await (_refreshing ??= _refresh(session)
          .whenComplete(() => _refreshing = null));
      if (fresh != null) return fresh.accessToken;
    }
    return tokenStorage.readToken();
  }

  Future<SupabaseSession?> _refresh(SupabaseSession session) async {
    try {
      final response = await _client.post(
        Uri.parse('$baseUrl/auth/refresh'),
        headers: {
          'Content-Type': 'application/json',
          'x-fliq-client': 'mobile',
        },
        body: jsonEncode({'refreshToken': session.refreshToken}),
      );
      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        final fresh = SupabaseSession.tryParse(
          decoded is Map ? decoded['supabase'] : null,
        );
        if (fresh != null) {
          await tokenStorage.saveSupabaseSession(fresh);
          return fresh;
        }
      } else if (response.statusCode == 400 || response.statusCode == 401) {
        // The refresh token is used up or revoked: carry on with the FLIQ token.
        await tokenStorage.saveSupabaseSession(null);
      }
    } catch (_) {
      // Offline or the server hiccuped: use the FLIQ token this time.
    }
    return null;
  }

  String _message(dynamic decoded) {
    if (decoded is Map<String, dynamic>) {
      final m = decoded['error'] ?? decoded['message'];
      if (m is List) return m.join(', ');
      if (m != null) return m.toString();
    }
    return 'Something went wrong. Please try again.';
  }
}
