import '../auth/fliq_user.dart';

class FliqComment {
  FliqComment({
    required this.id,
    required this.text,
    required this.user,
    required this.createdAt,
    required this.likeCount,
    this.isLiked = false,
    this.isPinned = false,
  });

  factory FliqComment.fromJson(Map<String, dynamic> j) => FliqComment(
    id: j['id'] as String,
    text: (j['text'] as String?) ?? '',
    user: FliqUser.fromJson((j['user'] as Map).cast<String, dynamic>()),
    createdAt:
        DateTime.tryParse(j['createdAt'] as String? ?? '') ?? DateTime.now(),
    likeCount: (j['likeCount'] as num?)?.toInt() ?? 0,
    isLiked: (j['isLiked'] as bool?) ?? false,
    isPinned: (j['isPinned'] as bool?) ?? false,
  );

  final String id;
  final String text;
  final FliqUser user;
  final DateTime createdAt;
  int likeCount;
  bool isLiked;
  bool isPinned;
}
