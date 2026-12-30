import '../auth/fliq_user.dart';

/// What a parent decided for a teen's account (Family Pairing).
class FamilyRules {
  const FamilyRules({
    this.dailyMinutes = 0,
    this.awayFrom,
    this.awayTo,
    this.openUntil,
    this.searchOff = false,
    this.messagesFrom = 'everyone',
    this.privateOnly = false,
    this.words = const [],
    this.endsAt,
  });

  factory FamilyRules.fromJson(Map<String, dynamic> j) => FamilyRules(
    dailyMinutes: (j['dailyMinutes'] as num?)?.toInt() ?? 0,
    awayFrom: (j['awayFrom'] as num?)?.toInt(),
    awayTo: (j['awayTo'] as num?)?.toInt(),
    openUntil: DateTime.tryParse((j['openUntil'] as String?) ?? ''),
    searchOff: j['searchOff'] == true,
    messagesFrom: (j['messagesFrom'] as String?) ?? 'everyone',
    privateOnly: j['privateOnly'] == true,
    words: ((j['words'] as List?) ?? const []).cast<String>(),
    endsAt: DateTime.tryParse((j['endsAt'] as String?) ?? ''),
  );

  Map<String, dynamic> toJson() => {
    'dailyMinutes': dailyMinutes,
    'awayFrom': awayFrom,
    'awayTo': awayTo,
    'openUntil': openUntil?.toIso8601String(),
    'searchOff': searchOff,
    'messagesFrom': messagesFrom,
    'privateOnly': privateOnly,
    'words': words,
    'endsAt': endsAt?.toIso8601String(),
  };

  /// Screen time a day; 0 is no limit.
  final int dailyMinutes;

  /// "Time away" each day, in minutes after midnight. May run past midnight.
  final int? awayFrom;
  final int? awayTo;

  /// More time the parent allowed.
  final DateTime? openUntil;
  final bool searchOff;

  /// everyone | followers | none
  final String messagesFrom;
  final bool privateOnly;
  final List<String> words;

  /// Set once the teen has left: when the rules stop.
  final DateTime? endsAt;

  bool isAwayAt(DateTime now) {
    final from = awayFrom, to = awayTo;
    if (from == null || to == null) return false;
    final minute = now.hour * 60 + now.minute;
    return from < to
        ? minute >= from && minute < to
        : minute >= from || minute < to;
  }

  /// Why the app is closed for the teen right now, or null.
  FamilyLock? lockAt(DateTime now, int secondsUsedToday) {
    if (endsAt != null && !now.isBefore(endsAt!)) return null;
    if (openUntil != null && now.isBefore(openUntil!)) return null;
    if (isAwayAt(now)) return FamilyLock.timeAway;
    if (dailyMinutes > 0 && secondsUsedToday >= dailyMinutes * 60) {
      return FamilyLock.dailyLimit;
    }
    return null;
  }
}

enum FamilyLock { dailyLimit, timeAway }

typedef ScreenDay = ({String day, int seconds});

List<ScreenDay> _days(Object? json) => [
  for (final d in (json as List?) ?? const [])
    (day: d['day'] as String, seconds: (d['seconds'] as num).toInt()),
];

int secondsOnDay(List<ScreenDay> days, String day) =>
    days.where((d) => d.day == day).firstOrNull?.seconds ?? 0;

/// The date as the server keeps it: 2026-12-28.
String dayKey(DateTime d) =>
    '${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}';

/// The parent looking after this account.
class FamilyParent {
  const FamilyParent({
    required this.user,
    required this.rules,
    required this.days,
  });

  static FamilyParent? fromJson(Object? json) {
    if (json is! Map) return null;
    return FamilyParent(
      user: FliqUser.fromJson((json['user'] as Map).cast()),
      rules: FamilyRules.fromJson((json['rules'] as Map).cast()),
      days: _days(json['days']),
    );
  }

  Map<String, dynamic> toJson() => {
    'user': {
      'id': user.id,
      'username': user.username,
      'displayName': user.displayName,
    },
    'rules': rules.toJson(),
    'days': [
      for (final d in days) {'day': d.day, 'seconds': d.seconds},
    ],
  };

  final FliqUser user;
  final FamilyRules rules;
  final List<ScreenDay> days;

  int secondsOn(String day) => secondsOnDay(days, day);
}

/// A teen's account this person looks after.
class FamilyTeen {
  const FamilyTeen({
    required this.user,
    required this.rules,
    required this.days,
    required this.followers,
    required this.following,
    required this.askedAt,
  });

  factory FamilyTeen.fromJson(Map<String, dynamic> j) => FamilyTeen(
    user: FliqUser.fromJson((j['user'] as Map).cast()),
    rules: FamilyRules.fromJson((j['rules'] as Map).cast()),
    days: _days(j['days']),
    followers: (j['followers'] as num?)?.toInt() ?? 0,
    following: (j['following'] as num?)?.toInt() ?? 0,
    askedAt: DateTime.tryParse((j['askedAt'] as String?) ?? ''),
  );

  final FliqUser user;
  final FamilyRules rules;
  final List<ScreenDay> days;
  final int followers;
  final int following;

  /// Set while the teen waits for an answer about more time.
  final DateTime? askedAt;
}

class FamilyOverview {
  const FamilyOverview({this.parent, this.teens = const []});

  factory FamilyOverview.fromJson(Map<String, dynamic> j) => FamilyOverview(
    parent: FamilyParent.fromJson(j['parent']),
    teens: [
      for (final t in (j['teens'] as List?) ?? const [])
        FamilyTeen.fromJson((t as Map).cast()),
    ],
  );

  final FamilyParent? parent;
  final List<FamilyTeen> teens;
}
