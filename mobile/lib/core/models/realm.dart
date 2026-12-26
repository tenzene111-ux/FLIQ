import '../auth/fliq_user.dart';

/// FLIQ REALM: small interactive worlds made from a sentence. A world is a
/// template, a colour theme and objects from a fixed catalogue; the server
/// keeps quiz answers, scores and who is in the world right now.

const realmTemplates = {
  'meadow': 'Meadow',
  'island': 'Island',
  'arena': 'Arena',
  'space': 'Space',
  'town': 'Town',
};

const realmTemplateHints = {
  'meadow': 'Open grass, trees and flowers',
  'island': 'A sandy island in the sea',
  'arena': 'A round arena for races and games',
  'space': 'A floating platform among the stars',
  'town': 'Little streets with houses and lamps',
};

const realmVisibility = {
  'public': 'Everyone (shows in Discover)',
  'followers': 'My followers',
  'link': 'Only people with the link',
  'private': 'Only me and my editors',
};

/// The catalogue: what each kind of thing is called and what it does.
const realmObjectNames = {
  'tree': 'Tree',
  'rock': 'Rock',
  'flower': 'Flowers',
  'house': 'House',
  'tower': 'Tower',
  'lamp': 'Lamp',
  'fountain': 'Fountain',
  'bench': 'Bench',
  'sign': 'Sign',
  'star': 'Star (1 point)',
  'coin': 'Coin (1 point)',
  'gem': 'Gem (3 points)',
  'quiz': 'Quiz board (3 points)',
  'checkpoint': 'Race checkpoint',
};

const realmCollectibles = {'star', 'coin', 'gem'};

double _num(Object? j) => (j as num?)?.toDouble() ?? 0;

List<Map<String, dynamic>> _maps(Object? j) => ((j as List?) ?? const [])
    .whereType<Map>()
    .map((e) => e.cast<String, dynamic>())
    .toList();

class RealmObject {
  const RealmObject({
    required this.id,
    required this.type,
    required this.x,
    required this.z,
    this.label,
    this.question,
    this.options = const [],
    this.answer,
    this.n,
  });

  factory RealmObject.fromJson(Map<String, dynamic> j) => RealmObject(
    id: j['id'] as String,
    type: (j['type'] as String?) ?? 'rock',
    x: _num(j['x']),
    z: _num(j['z']),
    label: j['label'] as String?,
    question: j['question'] as String?,
    options: ((j['options'] as List?) ?? const []).cast<String>(),
    answer: (j['answer'] as num?)?.toInt(),
    n: (j['n'] as num?)?.toInt(),
  );

  final String id;
  final String type;
  final double x, z;
  final String? label;
  final String? question;
  final List<String> options;

  /// Only creators and editors get the right answer.
  final int? answer;

  /// A checkpoint's place in the race.
  final int? n;

  bool get isCollectible => realmCollectibles.contains(type);
  bool get isInteractive =>
      isCollectible || type == 'quiz' || type == 'checkpoint' || type == 'sign';

  RealmObject copyWith({
    double? x,
    double? z,
    String? label,
    String? question,
    List<String>? options,
    int? answer,
  }) => RealmObject(
    id: id,
    type: type,
    x: x ?? this.x,
    z: z ?? this.z,
    label: label ?? this.label,
    question: question ?? this.question,
    options: options ?? this.options,
    answer: answer ?? this.answer,
    n: n,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'type': type,
    'x': x.round(),
    'z': z.round(),
    if (label != null && label!.isNotEmpty) 'label': label,
    if (type == 'quiz') ...{
      'question': question ?? '',
      'options': options,
      'answer': answer ?? 0,
    },
  };
}

class RealmLeader {
  const RealmLeader(this.user, this.points);
  factory RealmLeader.fromJson(Map<String, dynamic> j) => RealmLeader(
    FliqUser.fromJson((j['user'] as Map).cast()),
    (j['points'] as num?)?.toInt() ?? 0,
  );
  final FliqUser user;
  final int points;
}

class RealmMember {
  const RealmMember(this.user, this.role);
  factory RealmMember.fromJson(Map<String, dynamic> j) => RealmMember(
    FliqUser.fromJson((j['user'] as Map).cast()),
    (j['role'] as String?) ?? 'editor',
  );
  final FliqUser user;
  final String role; // editor | banned
}

/// A world as a card (Discover, Mine, profiles) or in full when opened.
class Realm {
  const Realm({
    required this.code,
    required this.title,
    this.description = '',
    this.template = 'meadow',
    this.theme = 'forest',
    this.status = 'draft',
    this.visibility = 'public',
    this.plays = 0,
    this.playersNow = 0,
    this.aiMade = false,
    this.activities = const [],
    required this.owner,
    this.role = 'player',
    this.version = 1,
    this.maxPlayers = 12,
    this.prompt,
    this.objects = const [],
    this.done = const {},
    this.myPoints = 0,
    this.leaderboard = const [],
    this.members = const [],
  });

  factory Realm.fromJson(Map<String, dynamic> j) => Realm(
    code: j['code'] as String,
    title: (j['title'] as String?) ?? '',
    description: (j['description'] as String?) ?? '',
    template: (j['template'] as String?) ?? 'meadow',
    theme: (j['theme'] as String?) ?? 'forest',
    status: (j['status'] as String?) ?? 'draft',
    visibility: (j['visibility'] as String?) ?? 'public',
    plays: (j['plays'] as num?)?.toInt() ?? 0,
    playersNow: (j['playersNow'] as num?)?.toInt() ?? 0,
    aiMade: j['aiMade'] == true,
    activities: ((j['activities'] as List?) ?? const []).cast<String>(),
    owner: FliqUser.fromJson(((j['owner'] as Map?) ?? const {}).cast()),
    role: (j['role'] as String?) ?? 'player',
    version: (j['version'] as num?)?.toInt() ?? 1,
    maxPlayers: (j['maxPlayers'] as num?)?.toInt() ?? 12,
    prompt: j['prompt'] as String?,
    objects: _maps(j['objects']).map(RealmObject.fromJson).toList(),
    done: ((j['done'] as List?) ?? const []).cast<String>().toSet(),
    myPoints: (j['myPoints'] as num?)?.toInt() ?? 0,
    leaderboard: _maps(j['leaderboard']).map(RealmLeader.fromJson).toList(),
    members: _maps(j['members']).map(RealmMember.fromJson).toList(),
  );

  final String code;
  final String title;
  final String description;
  final String template;
  final String theme;
  final String status; // draft | published | hidden
  final String visibility;
  final int plays;
  final int playersNow;
  final bool aiMade;
  final List<String> activities; // collect | quiz | race
  final FliqUser owner;
  final String role; // owner | editor | player
  final int version;
  final int maxPlayers;
  final String? prompt;
  final List<RealmObject> objects;
  final Set<String> done;
  final int myPoints;
  final List<RealmLeader> leaderboard;
  final List<RealmMember> members;

  bool get canEdit => role == 'owner' || role == 'editor';
  bool get isOwner => role == 'owner';
}

class RealmPlayer {
  const RealmPlayer(this.user, this.x, this.z, this.yaw);
  factory RealmPlayer.fromJson(Map<String, dynamic> j) => RealmPlayer(
    FliqUser.fromJson((j['user'] as Map).cast()),
    _num(j['x']),
    _num(j['z']),
    _num(j['yaw']),
  );
  final FliqUser user;
  final double x, z, yaw;
}

class RealmEvent {
  const RealmEvent({
    required this.id,
    required this.kind,
    required this.text,
    required this.user,
    required this.at,
  });
  factory RealmEvent.fromJson(Map<String, dynamic> j) => RealmEvent(
    id: j['id'] as String,
    kind: (j['kind'] as String?) ?? 'chat',
    text: (j['text'] as String?) ?? '',
    user: FliqUser.fromJson((j['user'] as Map).cast()),
    at: DateTime.tryParse((j['at'] as String?) ?? '') ?? DateTime.now(),
  );
  final String id;
  final String kind; // chat | collect | quiz | finish | join
  final String text;
  final FliqUser user;
  final DateTime at;

  /// How the event reads in the world's feed.
  String get line => switch (kind) {
    'chat' => text,
    'join' => 'came in',
    'collect' => 'found a $text',
    'quiz' => 'answered a quiz',
    'finish' => 'finished the race in ${_secs(text)}',
    _ => text,
  };

  static String _secs(String ms) {
    final v = int.tryParse(ms) ?? 0;
    return '${(v / 1000).toStringAsFixed(1)} s';
  }
}

/// One answer from the server while playing.
class RealmTick {
  const RealmTick({
    required this.x,
    required this.z,
    required this.corrected,
    required this.players,
    required this.events,
    required this.leaderboard,
    required this.version,
    required this.now,
  });
  factory RealmTick.fromJson(Map<String, dynamic> j) {
    final you = ((j['you'] as Map?) ?? const {}).cast<String, dynamic>();
    return RealmTick(
      x: _num(you['x']),
      z: _num(you['z']),
      corrected: you['corrected'] == true,
      players: _maps(j['players']).map(RealmPlayer.fromJson).toList(),
      events: _maps(j['events']).map(RealmEvent.fromJson).toList(),
      leaderboard: _maps(j['leaderboard']).map(RealmLeader.fromJson).toList(),
      version: (j['version'] as num?)?.toInt() ?? 1,
      now: (j['now'] as String?) ?? DateTime.now().toUtc().toIso8601String(),
    );
  }
  final double x, z;
  final bool corrected;
  final List<RealmPlayer> players;
  final List<RealmEvent> events;
  final List<RealmLeader> leaderboard;
  final int version;
  final String now;
}

class RealmOptions {
  const RealmOptions({
    this.ai = false,
    this.freeAiLeft = 0,
    this.aiCoinPrice = 1,
    this.radius = 900,
    this.reach = 180,
    this.maxObjects = 40,
  });
  factory RealmOptions.fromJson(Map<String, dynamic> j) {
    final l = ((j['limits'] as Map?) ?? const {}).cast<String, dynamic>();
    return RealmOptions(
      ai: j['ai'] == true,
      freeAiLeft: (j['freeAiLeft'] as num?)?.toInt() ?? 0,
      aiCoinPrice: (j['aiCoinPrice'] as num?)?.toInt() ?? 1,
      radius: _num(l['radius']) == 0 ? 900 : _num(l['radius']),
      reach: _num(l['reach']) == 0 ? 180 : _num(l['reach']),
      maxObjects: (l['objects'] as num?)?.toInt() ?? 40,
    );
  }
  final bool ai;
  final int freeAiLeft;
  final int aiCoinPrice;
  final double radius;
  final double reach;
  final int maxObjects;
}
