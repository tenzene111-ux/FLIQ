import '../auth/fliq_user.dart';
import 'live.dart';

FliqUser _user(Object? j) =>
    FliqUser.fromJson((j as Map).cast<String, dynamic>());
int _int(Object? n) => (n as num?)?.toInt() ?? 0;

typedef GiverRow = ({FliqUser user, int coins});

List<GiverRow> giversFromJson(Object? list) => [
  for (final g in (list as List?) ?? const [])
    (user: _user((g as Map)['user']), coins: _int(g['coins'])),
];

/// One gift in a LIVE goal: how many the host hopes for and how many came.
class GoalGift {
  GoalGift({required this.gift, required this.target, required this.count});

  factory GoalGift.fromJson(Map<String, dynamic> j) => GoalGift(
    gift: GiftItem.fromJson((j['gift'] as Map).cast<String, dynamic>()),
    target: _int(j['target']),
    count: _int(j['count']),
  );

  final GiftItem gift;
  final int target;
  final int count;

  bool get done => count >= target;
  double get progress => target == 0 ? 0 : (count / target).clamp(0, 1);
}

/// The host's gift goal in a LIVE.
class LiveGoal {
  LiveGoal({
    required this.description,
    required this.items,
    required this.reached,
  });

  static LiveGoal? fromJson(Object? json) {
    if (json is! Map) return null;
    return LiveGoal(
      description: (json['description'] as String?) ?? '',
      reached: (json['reached'] as bool?) ?? false,
      items: [
        for (final i in (json['items'] as List?) ?? const [])
          GoalGift.fromJson((i as Map).cast<String, dynamic>()),
      ],
    );
  }

  final String description;
  final List<GoalGift> items;
  final bool reached;

  /// How far along the whole goal is, 0 to 1.
  double get progress => items.isEmpty
      ? 0
      : items.fold<double>(0, (sum, i) => sum + i.progress) / items.length;
}

/// The host's Fan Club as the room shows it. [level] is null for people who
/// aren't in it.
class RoomFanClub {
  RoomFanClub({required this.name, this.level, this.paused = false});

  static RoomFanClub? fromJson(Object? json) {
    if (json is! Map) return null;
    final me = json['me'] as Map?;
    return RoomFanClub(
      name: (json['name'] as String?) ?? 'Fan Club',
      level: (me?['level'] as num?)?.toInt(),
      paused: (me?['paused'] as bool?) ?? false,
    );
  }

  final String name;
  final int? level;
  final bool paused;
}

/// Who gave the most, and where I stand.
class GiftRanking {
  GiftRanking({required this.top, this.rank, this.coins = 0, this.toNext});

  factory GiftRanking.fromJson(Map<String, dynamic> j) {
    final me = (j['me'] as Map?) ?? const {};
    return GiftRanking(
      top: giversFromJson(j['top']),
      rank: (me['rank'] as num?)?.toInt(),
      coins: _int(me['coins']),
      toNext: (me['toNext'] as num?)?.toInt(),
    );
  }

  final List<GiverRow> top;
  final int? rank;
  final int coins;

  /// Coins that would move me up a place.
  final int? toNext;
}

/// My place in a Fan Club.
class FanMembership {
  FanMembership({
    required this.level,
    required this.points,
    required this.levelPoints,
    required this.nextLevelPoints,
    required this.paused,
    required this.watchedToday,
    required this.commentsToday,
  });

  factory FanMembership.fromJson(Map<String, dynamic> j) {
    final today = (j['today'] as Map?) ?? const {};
    return FanMembership(
      level: _int(j['level']),
      points: _int(j['points']),
      levelPoints: _int(j['levelPoints']),
      nextLevelPoints: (j['nextLevelPoints'] as num?)?.toInt(),
      paused: (j['paused'] as bool?) ?? false,
      watchedToday: _int(today['watched']),
      commentsToday: _int(today['comments']),
    );
  }

  final int level;
  final int points;
  final int levelPoints;
  final int? nextLevelPoints; // null at the highest level
  final bool paused;
  final int watchedToday; // minutes
  final int commentsToday;

  double get progress {
    final next = nextLevelPoints;
    if (next == null || next <= levelPoints) return 1;
    return ((points - levelPoints) / (next - levelPoints)).clamp(0, 1);
  }
}

typedef FanRow = ({FliqUser user, int level, int points, bool paused});

/// How points are earned; the server sets the numbers.
class FanRules {
  FanRules.fromJson(Map<dynamic, dynamic> j)
    : watchPoints = _int(j['watchPoints']),
      watchMinutesPerDay = _int(j['watchMinutesPerDay']),
      chatPoints = _int(j['chatPoints']),
      chatsPerDay = _int(j['chatsPerDay']),
      giftPointsPerCoin = _int(j['giftPointsPerCoin']),
      pauseAfterDays = _int(j['pauseAfterDays']);

  final int watchPoints;
  final int watchMinutesPerDay;
  final int chatPoints;
  final int chatsPerDay;
  final int giftPointsPerCoin;
  final int pauseAfterDays;
}

/// Everything on a creator's Fan Club page.
class FanClubPage {
  FanClubPage({
    required this.name,
    required this.enabled,
    required this.memberCount,
    required this.host,
    required this.isHost,
    required this.followStatus,
    required this.joinGift,
    required this.rules,
    required this.me,
    required this.members,
  });

  factory FanClubPage.fromJson(Map<String, dynamic> j) {
    final club = (j['club'] as Map).cast<String, dynamic>();
    final gift = j['joinGift'] as Map?;
    final me = j['me'] as Map?;
    return FanClubPage(
      name: (club['name'] as String?) ?? 'Fan Club',
      enabled: (club['enabled'] as bool?) ?? true,
      memberCount: _int(club['memberCount']),
      host: _user(club['host']),
      isHost: (club['isHost'] as bool?) ?? false,
      followStatus: (j['followStatus'] as String?) ?? 'none',
      joinGift: gift == null
          ? null
          : GiftItem.fromJson(gift.cast<String, dynamic>()),
      rules: FanRules.fromJson((j['rules'] as Map?) ?? const {}),
      me: me == null
          ? null
          : FanMembership.fromJson(me.cast<String, dynamic>()),
      members: [
        for (final m in (j['members'] as List?) ?? const [])
          (
            user: _user((m as Map)['user']),
            level: _int(m['level']),
            points: _int(m['points']),
            paused: (m['paused'] as bool?) ?? false,
          ),
      ],
    );
  }

  final String name;
  final bool enabled;
  final int memberCount;
  final FliqUser host;
  final bool isHost;
  final String followStatus;
  final GiftItem? joinGift; // null when joining is switched off
  final FanRules rules;
  final FanMembership? me;
  final List<FanRow> members;
}

typedef MyFanClub = ({String name, FliqUser host, FanMembership me});
