import '../auth/fliq_user.dart';
import '../config/app_config.dart';

class FliqComment {
  FliqComment({
    required this.id,
    required this.text,
    required this.user,
    required this.createdAt,
    required this.likeCount,
    this.isLiked = false,
    this.isPinned = false,
    this.parentId,
    this.replyCount = 0,
    this.photoUrl,
    this.sticker,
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
    parentId: j['parentId'] as String?,
    replyCount: (j['replyCount'] as num?)?.toInt() ?? 0,
    photoUrl: AppConfig.mediaUrl(j['photoUrl'] as String?),
    sticker: j['sticker'] as String?,
  );

  final String id;
  final String text;

  /// A photo sent with (or instead of) the text.
  final String? photoUrl;

  /// A sticker's id (see commentStickers).
  final String? sticker;
  final FliqUser user;
  final DateTime createdAt;
  int likeCount;
  bool isLiked;
  bool isPinned;

  /// The comment this one answers (replies are one level deep).
  final String? parentId;
  int replyCount;

  /// Replies loaded under this comment (null until "View replies").
  List<FliqComment>? replies;
}
