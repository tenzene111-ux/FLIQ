import 'dart:ui' show Color;

import '../../core/models/caption.dart';
import '../../core/models/video.dart' show VideoPoll;

/// One piece of video recorded with the camera (or picked from the gallery).
class RecordedClip {
  RecordedClip({
    required this.path,
    required this.seconds,
    this.speed = 1,
    this.hasAudio = true,
    this.mirrored = false,
    this.cutStart = 0,
    double? cutEnd,
  }) : cutEnd = cutEnd ?? seconds;

  final String path;

  /// Length of the file itself, before the speed is applied.
  final double seconds;

  /// 0.3x … 3x, as on the website. Applied when the clips are joined.
  final double speed;
  final bool hasAudio;

  /// Recorded with the front camera (flipped back like a mirror when joined).
  final bool mirrored;

  /// The part of the file that's kept (the clip's own trim), in seconds.
  final double cutStart;
  final double cutEnd;

  bool get isCut => cutStart > 0.01 || cutEnd < seconds - 0.01;

  /// Length in the finished video.
  double get finalSeconds => (cutEnd - cutStart).clamp(0.1, seconds) / speed;

  RecordedClip copyWith({double? speed, double? cutStart, double? cutEnd}) =>
      RecordedClip(
        path: path,
        seconds: seconds,
        speed: speed ?? this.speed,
        hasAudio: hasAudio,
        mirrored: mirrored,
        cutStart: cutStart ?? this.cutStart,
        cutEnd: cutEnd ?? this.cutEnd,
      );
}

/// How one clip changes into the next (FFmpeg xfade), as in TikTok.
class ClipTransition {
  const ClipTransition(this.id, this.label, this.xfade);
  final String id;
  final String label;

  /// The xfade transition name, or null for a straight cut.
  final String? xfade;
}

const clipTransitions = [
  ClipTransition('none', 'None', null),
  ClipTransition('fade', 'Fade', 'fade'),
  ClipTransition('slide', 'Slide', 'slideleft'),
  ClipTransition('zoom', 'Zoom', 'zoomin'),
  ClipTransition('circle', 'Circle', 'circleopen'),
  ClipTransition('wipe', 'Wipe', 'wipeleft'),
  ClipTransition('blur', 'Blur', 'hblur'),
];

ClipTransition clipTransitionById(String id) => clipTransitions.firstWhere(
  (t) => t.id == id,
  orElse: () => clipTransitions[0],
);

/// Text placed on the video. [x] and [y] are the centre, from 0 to 1.
class TextLayer {
  TextLayer({
    required this.id,
    required this.text,
    this.x = 0.5,
    this.y = 0.4,
    this.color = const Color(0xFFFFFFFF),
    this.background = false,
    this.scale = 1,
    this.start = 0,
    this.end,
    this.ttsPath,
    this.ttsVoice,
  });

  final String id;
  String text;

  /// Text-to-speech: a voice reading [text] aloud from [start].
  String? ttsPath;
  String? ttsVoice;

  /// When it shows, in seconds of the finished video; [end] null = to the end.
  double start;
  double? end;
  bool showsAt(double t) => t >= start && (end == null || t < end!);
  double x;
  double y;
  Color color;
  bool background;
  double scale;
}

/// An emoji sticker on the video. [x] and [y] are the centre, from 0 to 1.
class StickerLayer {
  StickerLayer({
    required this.id,
    required this.emoji,
    this.x = 0.5,
    this.y = 0.5,
    this.scale = 1,
    this.start = 0,
    this.end,
  });

  final String id;
  final String emoji;

  /// When it shows, in seconds of the finished video; [end] null = to the end.
  double start;
  double? end;
  bool showsAt(double t) => t >= start && (end == null || t < end!);
  double x;
  double y;
  double scale;
}

/// A sound from the sound library.
class PickedSound {
  const PickedSound({
    required this.id,
    required this.title,
    required this.artist,
    required this.audioUrl,
    this.coverUrl,
    this.seconds = 30,
    this.videoCount = 0,
    this.isSaved = false,
    this.trending = false,
  });

  factory PickedSound.fromJson(Map<String, dynamic> j) => PickedSound(
    id: j['id'] as String,
    title: (j['title'] as String?) ?? 'Sound',
    artist: (j['artist'] as String?) ?? '',
    audioUrl: (j['audioUrl'] as String?) ?? '',
    coverUrl: j['coverUrl'] as String?,
    seconds: (j['duration'] as num?)?.toInt() ?? 30,
    videoCount: (j['videoCount'] as num?)?.toInt() ?? 0,
    isSaved: j['isSaved'] == true,
    trending: j['trending'] == true,
  );

  PickedSound copyWith({bool? isSaved}) => PickedSound(
    id: id,
    title: title,
    artist: artist,
    audioUrl: audioUrl,
    coverUrl: coverUrl,
    seconds: seconds,
    videoCount: videoCount,
    isSaved: isSaved ?? this.isSaved,
    trending: trending,
  );

  final String id;
  final String title;
  final String artist;
  final String audioUrl;
  final String? coverUrl;
  final int seconds;

  /// How many videos use it, whether you saved it to Favorites, and whether
  /// it's being used a lot right now.
  final int videoCount;
  final bool isSaved;
  final bool trending;

  String get label => artist.isEmpty ? title : '$title · $artist';
}

/// The video a duet or stitch is made with.
class RemixSource {
  const RemixSource({
    required this.videoId,
    required this.username,
    required this.path,
    required this.seconds,
    required this.hasAudio,
  });

  final String videoId;
  final String username;

  /// The original video, downloaded to the phone.
  final String path;
  final double seconds;
  final bool hasAudio;
}

enum RemixKind { duet, stitch }

/// A comment being answered with a video.
class CommentReply {
  const CommentReply({
    required this.commentId,
    required this.username,
    required this.text,
  });
  final String commentId;
  final String username;
  final String text;
}

/// Everything the editor knows about the video being made.
class EditDraft {
  EditDraft({
    required this.basePath,
    required this.baseSeconds,
    this.baseHasAudio = true,
    this.sound,
    this.duetOf,
    this.stitchOf,
  }) : trimEnd = baseSeconds;

  /// The joined clips: 720x1280, 30 fps, always with a sound track.
  /// Replaced when the clips are edited again.
  String basePath;
  double baseSeconds;
  bool baseHasAudio;

  /// The clips [basePath] was made from (empty if unknown), how they change
  /// from one to the next, and a stitch's length.
  List<RecordedClip> clips = [];
  String transition = 'none';
  double stitchSeconds = 5;

  String filterId = 'none';

  /// Made at 1080x1920 (HD, the default) instead of 720x1280.
  bool hd = true;
  int get width => hd ? 1080 : 720;
  int get height => hd ? 1920 : 1280;

  /// A video effect id (effects.dart) and beauty level 0..3.
  String effectId = 'none';
  int beauty = 0;
  double trimStart = 0;
  double trimEnd;
  final List<TextLayer> texts = [];
  final List<StickerLayer> stickers = [];
  PickedSound? sound;

  /// Downloaded copy of [sound], once fetched.
  String? soundPath;
  double originalVolume = 1;
  double soundVolume = 1;

  /// The point in [sound] that plays with the first moment of the joined
  /// video (seconds): the part picked with "Adjust sound", or where the
  /// camera started the sound while recording. Trimming the video's start
  /// moves the sound with it, so it stays in time with what was recorded.
  double soundStart = 0;

  /// Where the sound starts in the finished (trimmed) video. Below zero, the
  /// sound comes in that many seconds after the video starts.
  double get soundOffset => soundStart + trimStart;

  /// Fade the added sound in at the start and out at the end.
  bool soundFadeIn = false;
  bool soundFadeOut = false;

  /// A voice-over recorded over the trimmed video (starts at [trimStart]).
  String? voicePath;
  double voiceVolume = 1;

  /// A voice effect id (see voice.dart) for the video's sound and voice-over.
  String voiceEffect = 'none';

  /// Auto captions, timed from [captionsFrom] in the joined video (the trim
  /// start when they were made), so trimming later keeps them in place.
  List<CaptionSegment> captions = [];
  double captionsFrom = 0;

  /// The captions timed for the finished (trimmed) video.
  List<CaptionSegment> get finalCaptions => [
    for (final c in captions)
      if (c.end + captionsFrom > trimStart && c.start + captionsFrom < trimEnd)
        CaptionSegment(
          start: (c.start + captionsFrom - trimStart).clamp(0, seconds),
          end: (c.end + captionsFrom - trimStart).clamp(0, seconds),
          text: c.text,
        ),
  ];

  RemixSource? duetOf;
  RemixSource? stitchOf;

  /// The comment this video answers ("reply with video"), if any.
  CommentReply? replyTo;

  /// A poll or question sticker for viewers to answer.
  VideoPoll? poll;

  double get seconds => (trimEnd - trimStart).clamp(0.1, baseSeconds);
  bool get hasOverlay => texts.isNotEmpty || stickers.isNotEmpty;
}

const recordSpeeds = [0.3, 0.5, 1.0, 2.0, 3.0];
const maxDurations = [15, 60, 180];
const stickerEmojis = [
  '🔥',
  '✨',
  '💯',
  '😂',
  '❤️',
  '👀',
  '🎉',
  '😎',
  '🙌',
  '💃',
  '🎶',
  '⚡',
  '🌟',
  '😭',
  '🥳',
  '👍',
];
const textColors = [
  Color(0xFFFFFFFF),
  Color(0xFF000000),
  Color(0xFFEC4899),
  Color(0xFFD946EF),
  Color(0xFF8B5CF6),
  Color(0xFF22D3EE),
  Color(0xFF34D399),
  Color(0xFFFBBF24),
  Color(0xFFF43F5E),
];

String speedLabel(double s) =>
    s == s.roundToDouble() ? '${s.toInt()}x' : '${s}x';
