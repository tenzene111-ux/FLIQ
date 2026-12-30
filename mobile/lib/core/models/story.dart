import '../auth/fliq_user.dart';
import '../config/app_config.dart';

class FliqStory {
  const FliqStory({
    required this.id,
    required this.mediaUrl,
    required this.isVideo,
    required this.createdAt,
    this.text,
  });

  factory FliqStory.fromJson(Map<String, dynamic> j) => FliqStory(
    id: j['id'] as String,
    mediaUrl: AppConfig.mediaUrl(j['mediaUrl'] as String?) ?? '',
    isVideo: j['mediaType'] == 'video',
    text: j['text'] as String?,
    createdAt: DateTime.tryParse('${j['createdAt']}') ?? DateTime.now(),
  );

  final String id;
  final String mediaUrl;
  final bool isVideo;
  final String? text;
  final DateTime createdAt;
}

/// One person's stories, as GET /api/stories/feed groups them.
class StoryGroup {
  StoryGroup({required this.user, required this.stories, required this.viewed});

  factory StoryGroup.fromJson(Map<String, dynamic> j) => StoryGroup(
    user: FliqUser.fromJson((j['user'] as Map).cast<String, dynamic>()),
    viewed: (j['viewed'] as bool?) ?? false,
    stories: ((j['stories'] as List?) ?? const [])
        .map((s) => FliqStory.fromJson((s as Map).cast<String, dynamic>()))
        .toList(),
  );

  final FliqUser user;
  final List<FliqStory> stories;
  bool viewed;
}
