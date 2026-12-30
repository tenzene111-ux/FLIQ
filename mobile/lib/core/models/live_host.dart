/// What the host can change while they're LIVE.
class LiveSettings {
  const LiveSettings({
    this.commentsOn = true,
    this.giftsEnabled = true,
    this.guestsEnabled = true,
    this.slowModeSeconds = 0,
    this.blockedKeywords = const [],
  });

  factory LiveSettings.fromJson(Map<String, dynamic> j) => LiveSettings(
    commentsOn: (j['commentsOn'] as bool?) ?? true,
    giftsEnabled: (j['giftsEnabled'] as bool?) ?? true,
    guestsEnabled: (j['guestsEnabled'] as bool?) ?? true,
    slowModeSeconds: (j['slowModeSeconds'] as num?)?.toInt() ?? 0,
    blockedKeywords: ((j['blockedKeywords'] as List?) ?? const [])
        .cast<String>(),
  );

  final bool commentsOn;
  final bool giftsEnabled;
  final bool guestsEnabled;
  final int slowModeSeconds;
  final List<String> blockedKeywords;
}

/// How a LIVE went, shown to the host when it ends.
class LiveSummary {
  const LiveSummary({
    this.duration = Duration.zero,
    this.viewers = 0,
    this.peakViewers = 0,
    this.comments = 0,
    this.likes = 0,
    this.newFollowers = 0,
    this.coins = 0,
  });

  factory LiveSummary.fromJson(Map<String, dynamic> j) {
    int n(String key) => (j[key] as num?)?.toInt() ?? 0;
    return LiveSummary(
      duration: Duration(seconds: n('durationSec')),
      viewers: n('uniqueViewers'),
      peakViewers: n('peakViewerCount'),
      comments: n('chatCount'),
      likes: n('reactionCount'),
      newFollowers: n('newFollowers'),
      coins: n('coinsEarned'),
    );
  }

  final Duration duration;
  final int viewers;
  final int peakViewers;
  final int comments;
  final int likes;
  final int newFollowers;
  final int coins;
}

/// The comment kept over the chat for everyone.
typedef PinnedComment = ({String id, String username, String text});

PinnedComment? pinnedFromJson(Object? j) => j is Map
    ? (
        id: j['id'] as String,
        username: (j['username'] as String?) ?? '',
        text: (j['text'] as String?) ?? '',
      )
    : null;
