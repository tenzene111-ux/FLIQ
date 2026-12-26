/// A Supabase sign-in session (Phase 3). The server hands one out next to the
/// FLIQ token at sign-in; the access token lasts about an hour and is renewed
/// with the refresh token through the server's /api/auth/refresh.
class SupabaseSession {
  const SupabaseSession({
    required this.accessToken,
    required this.refreshToken,
    required this.expiresAt,
  });

  final String accessToken;
  final String refreshToken;

  /// Seconds since 1970 (UTC) when [accessToken] stops working.
  final int expiresAt;

  /// True when the access token has under a minute left (or is past it).
  bool expiresSoon(DateTime now) =>
      now.millisecondsSinceEpoch ~/ 1000 >= expiresAt - 60;

  static SupabaseSession? tryParse(Object? json) {
    if (json is! Map) return null;
    final access = json['accessToken'];
    final refresh = json['refreshToken'];
    final expires = json['expiresAt'];
    if (access is! String || refresh is! String || expires is! num) return null;
    return SupabaseSession(
      accessToken: access,
      refreshToken: refresh,
      expiresAt: expires.toInt(),
    );
  }

  Map<String, dynamic> toJson() => {
    'accessToken': accessToken,
    'refreshToken': refreshToken,
    'expiresAt': expiresAt,
  };
}
