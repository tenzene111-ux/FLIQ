import 'dart:convert';

import 'package:http/http.dart' as http;

import '../storage/token_storage.dart';
import 'api_exception.dart';

/// Talks to the FLIQ server's /api routes (the same ones the website uses).
/// Sends the session token as a Bearer header, identifies itself as the
/// mobile client (so sign-in returns the token), and turns error responses
/// into [ApiException] with the server's message.
class ApiClient {
  ApiClient({
    required this.baseUrl,
    required this.tokenStorage,
    http.Client? client,
  }) : _client = client ?? http.Client();

  final String baseUrl;
  final TokenStorage tokenStorage;
  final http.Client _client;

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
    final token = await tokenStorage.readToken();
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

  String _message(dynamic decoded) {
    if (decoded is Map<String, dynamic>) {
      final m = decoded['error'] ?? decoded['message'];
      if (m is List) return m.join(', ');
      if (m != null) return m.toString();
    }
    return 'Something went wrong. Please try again.';
  }
}
