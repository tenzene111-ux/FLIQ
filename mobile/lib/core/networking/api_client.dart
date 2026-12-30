import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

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

  Future<Map<String, dynamic>> put(String path, {Map<String, dynamic>? body}) =>
      _send('PUT', path, body: body ?? const {});

  Future<Map<String, dynamic>> delete(String path) => _send('DELETE', path);

  Future<Map<String, dynamic>> deleteWithBody(
    String path,
    Map<String, dynamic> body,
  ) => _send('DELETE', path, body: body);

  /// POSTs a form (and optionally one file) to an /api route, signed in.
  Future<Map<String, dynamic>> postForm(
    String path, {
    required Map<String, String> fields,
    UploadFile? file,
    String fileField = 'file',
    List<MapEntry<String, String>> repeatedFields = const [],
    List<MapEntry<String, UploadFile>> files = const [],
    void Function(double fraction)? onProgress,
  }) async {
    final headers = <String, String>{'x-fliq-client': 'mobile'};
    final token = await _bearerToken();
    if (token != null) headers['Authorization'] = 'Bearer $token';
    final http.Response response;
    try {
      response = await _multipart(
        Uri.parse('$baseUrl$path'),
        headers: headers,
        repeatedFields: repeatedFields,
        files: files,
        fields: fields,
        file: file,
        fileField: fileField,
        onProgress: onProgress,
      );
    } catch (_) {
      throw ApiException(0, "Can't reach FLIQ. Check your connection.");
    }
    return _decode(response, token);
  }

  /// Sends a file straight to an outside upload link (Cloudflare), without
  /// the FLIQ token. Returns the HTTP status.
  Future<int> uploadToUrl(
    String url,
    UploadFile file, {
    String field = 'file',
    void Function(double fraction)? onProgress,
  }) async {
    try {
      final response = await _multipart(
        Uri.parse(url),
        headers: const {},
        fields: const {},
        file: file,
        fileField: field,
        onProgress: onProgress,
      );
      return response.statusCode;
    } catch (_) {
      throw ApiException(
        0,
        "The upload didn't go through. Check your connection.",
      );
    }
  }

  /// PUTs [file] to a signed storage address (Cloudflare R2). Returns the
  /// HTTP status.
  Future<int> putToUrl(
    String url,
    UploadFile file, {
    void Function(double fraction)? onProgress,
  }) async {
    try {
      final request = http.StreamedRequest('PUT', Uri.parse(url))
        ..headers['Content-Type'] = file.contentType
        ..contentLength = file.length;
      var sent = 0;
      file.open().listen(
        (chunk) {
          sent += chunk.length;
          if (file.length > 0) onProgress?.call(sent / file.length);
          request.sink.add(chunk);
        },
        onDone: request.sink.close,
        onError: request.sink.addError,
        cancelOnError: true,
      );
      final response = await _client.send(request);
      await response.stream.drain<void>();
      return response.statusCode;
    } catch (_) {
      throw ApiException(
        0,
        "The upload didn't go through. Check your connection.",
      );
    }
  }

  Future<http.Response> _multipart(
    Uri uri, {
    required Map<String, String> headers,
    required Map<String, String> fields,
    UploadFile? file,
    required String fileField,
    List<MapEntry<String, String>> repeatedFields = const [],
    List<MapEntry<String, UploadFile>> files = const [],
    void Function(double fraction)? onProgress,
  }) async {
    final form = http.MultipartRequest('POST', uri)
      ..headers.addAll(headers)
      ..fields.addAll(fields);
    // Fields sent more than once (like photoUrls): a part without a file
    // name reads as a plain text field on the server.
    for (final f in repeatedFields) {
      form.files.add(http.MultipartFile.fromString(f.key, f.value));
    }
    for (final entry in [
      if (file != null) MapEntry(fileField, file),
      ...files,
    ]) {
      final f = entry.value;
      form.files.add(
        http.MultipartFile(
          entry.key,
          f.open(),
          f.length,
          filename: f.name,
          contentType: MediaType.parse(f.contentType),
        ),
      );
    }
    // Re-sends the finished form as a stream so upload progress can be counted.
    final body = form.finalize();
    final total = form.contentLength;
    var sent = 0;
    final request = http.StreamedRequest('POST', uri)
      ..headers.addAll(form.headers)
      ..contentLength = total;
    body.listen(
      (chunk) {
        sent += chunk.length;
        if (total > 0) onProgress?.call(sent / total);
        request.sink.add(chunk);
      },
      onDone: request.sink.close,
      onError: request.sink.addError,
      cancelOnError: true,
    );
    return http.Response.fromStream(await _client.send(request));
  }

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
        'PUT' => _client.put(uri, headers: headers, body: encoded),
        'DELETE' => _client.delete(uri, headers: headers, body: encoded),
        _ => throw UnsupportedError('Unsupported method: $method'),
      };
    } catch (_) {
      throw ApiException(0, "Can't reach FLIQ. Check your connection.");
    }

    return _decode(response, token);
  }

  Map<String, dynamic> _decode(http.Response response, String? token) {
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
      throw ApiException(
        response.statusCode,
        _message(decoded),
        body: decoded is Map<String, dynamic> ? decoded : null,
      );
    }
    return decoded is Map<String, dynamic> ? decoded : <String, dynamic>{};
  }

  /// A fresh Supabase access token (renewed if needed), or null when this
  /// sign-in has no Supabase session. Live updates need one.
  Future<String?> supabaseAccessToken() async {
    final session = await tokenStorage.readSupabaseSession();
    if (session == null) return null;
    if (!session.expiresSoon(_clock())) return session.accessToken;
    final fresh = await (_refreshing ??= _refresh(session)
        .whenComplete(() => _refreshing = null));
    return fresh?.accessToken;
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

/// A file to upload: opened lazily so large videos are streamed from disk.
class UploadFile {
  UploadFile({
    required this.name,
    required this.contentType,
    required this.length,
    required this.open,
  });

  final String name;
  final String contentType;
  final int length;
  final Stream<List<int>> Function() open;
}
