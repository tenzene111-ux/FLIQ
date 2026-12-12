/// Thrown for any non-2xx API response, keeping the server's own message
/// ("Incorrect email/username or password", etc.) so the UI can show it.
class ApiException implements Exception {
  ApiException(this.statusCode, this.message);

  final int statusCode;
  final String message;

  bool get isUnauthorized => statusCode == 401;

  @override
  String toString() => message;
}
