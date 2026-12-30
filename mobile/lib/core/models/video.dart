import '../auth/fliq_user.dart';
import '../config/app_config.dart';
import 'caption.dart';

/// A post in the feed, as the server's serializeVideo() sends it.
class FliqVideo {
  FliqVideo({
    required this.id,
    required this.caption,
    this.location,
    required this.postType,
    required this.thumbnailUrl,
    required this.duration,
    required this.user,
    required this.likes,
    required this.comments,
    required this.shares,
    required this.views,
    required this.isLiked,
    required this.isFollowingAuthor,
    required this.allowComments,
    this.videoUrl,
    this.hlsUrl,
    this.photos = const [],
    this.soundTitle,
    this.promoted = false,
    this.saves = 0,
    this.reposts = 0,
    this.isSaved = false,
    this.isReposted = false,
    this.allowDuet = true,
    this.soundId,
    this.allowStitch = true,
    this.captions = const [],
    this.allowDownload = true,
    this.replyTo,
    this.poll,
    this.choiceCount = 0,
    this.status = 'published',
    this.scheduledFor,
    this.playlist,
    this.isPinned = false,
    this.privacy = 'everyone',
  });

  factory FliqVideo.fromJson(Map<String, dynamic> j) {
    final counts = (j['counts'] as Map?)?.cast<String, dynamic>() ?? const {};
    final viewer = (j['viewer'] as Map?)?.cast<String, dynamic>() ?? const {};
    final sound = (j['sound'] as Map?)?.cast<String, dynamic>();
    return FliqVideo(
      id: j['id'] as String,
      caption: (j['caption'] as String?) ?? '',
      location: (j['location'] as String?)?.trim(),
      postType: (j['postType'] as String?) ?? 'video',
      videoUrl: AppConfig.mediaUrl(j['videoUrl'] as String?),
      hlsUrl: AppConfig.mediaUrl(j['hlsUrl'] as String?),
      thumbnailUrl: AppConfig.mediaUrl(j['thumbnailUrl'] as String?),
      photos: ((j['photos'] as List?) ?? const [])
          .map((p) => AppConfig.mediaUrl(p as String)!)
          .toList(),
      duration: (j['duration'] as num?)?.toInt() ?? 15,
      user: FliqUser.fromJson((j['user'] as Map).cast<String, dynamic>()),
      likes: (counts['likes'] as num?)?.toInt() ?? 0,
      comments: (counts['comments'] as num?)?.toInt() ?? 0,
      shares: (counts['shares'] as num?)?.toInt() ?? 0,
      views: (counts['views'] as num?)?.toInt() ?? 0,
      isLiked: (viewer['isLiked'] as bool?) ?? false,
      isFollowingAuthor: (viewer['isFollowingAuthor'] as bool?) ?? false,
      allowComments: (j['allowComments'] as bool?) ?? true,
      soundTitle: sound == null
          ? null
          : '${sound['title']} · ${sound['artist'] ?? ''}'.trim(),
      promoted: (j['promoted'] as bool?) ?? false,
      saves: (counts['saves'] as num?)?.toInt() ?? 0,
      reposts: (counts['reposts'] as num?)?.toInt() ?? 0,
      isSaved: (viewer['isSaved'] as bool?) ?? false,
      allowDuet: (j['allowDuet'] as bool?) ?? true,
      captions: CaptionSegment.listFrom(j['captions']),
      soundId: sound?['id'] as String?,
      allowStitch: (j['allowStitch'] as bool?) ?? true,
      isReposted: (viewer['isReposted'] as bool?) ?? false,
      allowDownload: (j['allowDownload'] as bool?) ?? true,
      replyTo: VideoReplyTo.fromJson(j['replyTo']),
      poll: VideoPoll.fromJson(j['poll']),
      choiceCount: (j['choiceCount'] as num?)?.toInt() ?? 0,
      status: (j['status'] as String?) ?? 'published',
      scheduledFor: DateTime.tryParse((j['scheduledFor'] as String?) ?? ''),
      playlist: switch (j['playlist']) {
        {'id': final String id, 'name': final String name} => (
          id: id,
          name: name,
        ),
        _ => null,
      },
      isPinned: (j['isPinned'] as bool?) ?? false,
      privacy: (j['privacy'] as String?) ?? 'everyone',
    );
  }

  final String id;
  String caption;

  /// Place the creator tagged, if any.
  final String? location;
  final String postType;
  final String? videoUrl;
  final String? hlsUrl;
  bool allowDuet;
  final String? soundId;
  bool allowStitch;

  /// The creator lets people save this video to their phone.
  bool allowDownload;

  /// The comment this video answers ("reply with video"), if any.
  final VideoReplyTo? replyTo;

  /// A poll or question sticker shown over the video.
  final VideoPoll? poll;

  /// Auto captions (timed lines), shown over the video while it plays.
  final List<CaptionSegment> captions;
  final String? thumbnailUrl;
  final List<String> photos;
  final int duration;
  final FliqUser user;
  int likes;
  int comments;
  final int shares;
  final int views;
  bool isLiked;
  bool isFollowingAuthor;
  bool allowComments;
  final String? soundTitle;
  final bool promoted;
  int saves;
  int reposts;
  bool isSaved;
  bool isReposted;

  /// FLIQ CHOICE: how many choice buttons show when this clip ends (0: an
  /// ordinary video).
  final int choiceCount;

  /// published | processing | scheduled | branch (a CHOICE clip) | draft ...
  final String status;

  /// When a scheduled post goes out by itself.
  final DateTime? scheduledFor;

  /// The creator's playlist this video is in, if any.
  ({String id, String name})? playlist;

  /// Kept at the top of the creator's profile.
  bool isPinned;

  /// Who can watch: everyone | followers | onlyMe.
  String privacy;

  bool get isPhoto => postType == 'photo';

  /// Adaptive stream when Cloudflare has encoded it, otherwise the original file.
  /// What the feed plays: the full-quality MP4 when there is one, else the
  /// adaptive Cloudflare Stream version. Adaptive (HLS) playback starts on a
  /// low-quality version and only sharpens after a few seconds, which is most
  /// of a short video, so it only comes second.
  String? get playbackUrl => videoUrl ?? hlsUrl;
}

/// The comment a video was made to answer.
class VideoReplyTo {
  const VideoReplyTo({
    required this.commentId,
    required this.text,
    required this.username,
  });

  static VideoReplyTo? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final user = raw['user'];
    final id = raw['commentId'];
    if (id is! String || user is! Map) return null;
    return VideoReplyTo(
      commentId: id,
      text: (raw['text'] as String?) ?? '',
      username: (user['username'] as String?) ?? '',
    );
  }

  final String commentId;
  final String text;
  final String username;
}

/// A poll (2-4 options, live results) or a question (answers are comments).
class VideoPoll {
  VideoPoll({
    required this.kind,
    required this.question,
    this.options = const [],
    List<int>? counts,
    this.myVote,
  }) : counts = counts ?? List.filled(options.length, 0);

  static VideoPoll? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final question = raw['question'];
    if (question is! String) return null;
    final options = [
      for (final o in (raw['options'] as List?) ?? const []) '$o',
    ];
    final counts = [
      for (final c in (raw['counts'] as List?) ?? const [])
        (c as num?)?.toInt() ?? 0,
    ];
    return VideoPoll(
      kind: raw['kind'] == 'question' ? 'question' : 'poll',
      question: question,
      options: options,
      counts: counts.length == options.length ? counts : null,
      myVote: (raw['myVote'] as num?)?.toInt(),
    );
  }

  final String kind;
  final String question;
  final List<String> options;
  List<int> counts;
  int? myVote;

  bool get isQuestion => kind == 'question';
  int get total => counts.fold(0, (a, b) => a + b);

  Map<String, dynamic> toJson() => {
    'kind': kind,
    'question': question,
    if (!isQuestion) 'options': options,
  };
}
