import 'dart:convert';

import 'supabase_session.dart';

/// An account signed in on this phone, kept so people can switch between
/// accounts without typing their password again (like TikTok).
class SavedAccount {
  const SavedAccount({
    required this.userId,
    required this.username,
    required this.displayName,
    required this.token,
    this.avatarUrl,
    this.supabase,
  });

  static SavedAccount? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['userId'], name = raw['username'], token = raw['token'];
    if (id is! String || name is! String || token is! String) return null;
    return SavedAccount(
      userId: id,
      username: name,
      displayName: (raw['displayName'] as String?) ?? name,
      avatarUrl: raw['avatarUrl'] as String?,
      token: token,
      supabase: SupabaseSession.tryParse(raw['supabase']),
    );
  }

  final String userId;
  final String username;
  final String displayName;
  final String? avatarUrl;

  /// The account's FLIQ session token and Supabase session.
  final String token;
  final SupabaseSession? supabase;

  Map<String, dynamic> toJson() => {
    'userId': userId,
    'username': username,
    'displayName': displayName,
    'avatarUrl': avatarUrl,
    'token': token,
    if (supabase != null) 'supabase': supabase!.toJson(),
  };

  static List<SavedAccount> listFrom(String? raw) {
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw);
      if (list is! List) return [];
      return [for (final a in list) ?SavedAccount.tryParse(a)];
    } catch (_) {
      return [];
    }
  }

  static String encode(List<SavedAccount> accounts) =>
      jsonEncode([for (final a in accounts) a.toJson()]);
}

/// At most this many accounts on one phone (TikTok allows a few too).
const maxSavedAccounts = 5;
