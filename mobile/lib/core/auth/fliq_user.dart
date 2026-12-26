import '../config/app_config.dart';

class FliqUser {
  const FliqUser({
    required this.id,
    required this.username,
    required this.displayName,
    this.email,
    this.avatarUrl,
    this.bio,
    this.isVerified = false,
    this.isAdmin = false,
  });

  factory FliqUser.fromJson(Map<String, dynamic> json) => FliqUser(
    id: json['id'] as String,
    username: json['username'] as String,
    displayName: (json['displayName'] as String?) ?? json['username'] as String,
    email: json['email'] as String?,
    avatarUrl: AppConfig.mediaUrl(json['avatarUrl'] as String?),
    bio: json['bio'] as String?,
    isVerified: (json['isVerified'] as bool?) ?? false,
    isAdmin: (json['isAdmin'] as bool?) ?? false,
  );

  final String id;
  final String username;
  final String displayName;
  final String? email;
  final String? avatarUrl;
  final String? bio;
  final bool isVerified;
  final bool isAdmin;
}
