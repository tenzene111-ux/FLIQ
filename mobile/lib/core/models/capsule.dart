import '../auth/fliq_user.dart';
import '../config/app_config.dart';

/// Who can see a time capsule.
enum CapsuleAudience {
  self('self', 'Only me'),
  people('people', 'Chosen people'),
  followers('followers', 'My followers'),
  everyone('public', 'Everyone');

  const CapsuleAudience(this.wire, this.label);
  final String wire;
  final String label;

  static CapsuleAudience from(String? v) =>
      values.firstWhere((a) => a.wire == v, orElse: () => self);
}

/// What a capsule is for: shown on it, and sets a suggested date.
enum CapsuleOccasion {
  birthday('birthday', 'Birthday', '🎂'),
  anniversary('anniversary', 'Anniversary', '💞'),
  newYear('new_year', 'New Year', '🎆'),
  graduation('graduation', 'Graduation', '🎓'),
  wedding('wedding', 'Wedding', '💍'),
  other('other', 'Something else', '✨');

  const CapsuleOccasion(this.wire, this.label, this.emoji);
  final String wire;
  final String label;
  final String emoji;

  static CapsuleOccasion? from(String? v) {
    for (final o in values) {
      if (o.wire == v) return o;
    }
    return null;
  }
}

/// An invited person's part: [recipient] sees it when it opens,
/// [contributor] can also add to it until then.
enum CapsuleRole {
  recipient('recipient', 'Receives it'),
  contributor('contributor', 'Can add to it');

  const CapsuleRole(this.wire, this.label);
  final String wire;
  final String label;

  static CapsuleRole from(String? v) =>
      v == 'contributor' ? contributor : recipient;
}

/// One note, photo, video or audio clip inside a capsule.
class CapsuleItem {
  CapsuleItem({
    required this.id,
    required this.kind,
    required this.addedBy,
    this.text,
    this.url,
    this.mine = false,
  });

  factory CapsuleItem.fromJson(Map<String, dynamic> j) => CapsuleItem(
    id: j['id'] as String,
    kind: (j['kind'] as String?) ?? 'text',
    text: j['text'] as String?,
    url: AppConfig.mediaUrl(j['url'] as String?),
    addedBy: FliqUser.fromJson((j['addedBy'] as Map).cast<String, dynamic>()),
    mine: (j['mine'] as bool?) ?? false,
  );

  final String id;

  /// text | image | video | audio
  final String kind;
  final String? text;
  final String? url;
  final FliqUser addedBy;
  final bool mine;
}

/// Someone invited to a capsule, as its owner or a contributor sees them.
class CapsulePerson {
  CapsulePerson({
    required this.user,
    required this.role,
    this.openedAt,
    this.deliveredAt,
    this.deliveryProblem,
  });

  factory CapsulePerson.fromJson(Map<String, dynamic> j) => CapsulePerson(
    user: FliqUser.fromJson((j['user'] as Map).cast<String, dynamic>()),
    role: CapsuleRole.from(j['role'] as String?),
    openedAt: DateTime.tryParse(j['openedAt'] as String? ?? '')?.toLocal(),
    deliveredAt: DateTime.tryParse(j['deliveredAt'] as String? ?? '')
        ?.toLocal(),
    deliveryProblem: j['deliveryProblem'] as String?,
  );

  final FliqUser user;
  final CapsuleRole role;
  final DateTime? openedAt;
  final DateTime? deliveredAt;

  /// Why it couldn't be delivered (owner only), e.g. they blocked you.
  final String? deliveryProblem;
}

/// A FLIQ FUTURE time capsule (GET /api/capsules). While it's sealed the
/// server only sends the items the viewer added themselves.
class TimeCapsule {
  TimeCapsule({
    required this.id,
    required this.title,
    required this.audience,
    required this.unlockAt,
    required this.createdAt,
    required this.locked,
    required this.isMine,
    required this.owner,
    this.occasion,
    this.myRole,
    this.canAdd = false,
    this.itemCount = 0,
    this.kinds = const [],
    this.items = const [],
    this.recipientCount = 0,
    this.contributorCount = 0,
    this.people = const [],
  });

  factory TimeCapsule.fromJson(Map<String, dynamic> j) => TimeCapsule(
    id: j['id'] as String,
    title: (j['title'] as String?) ?? '',
    occasion: CapsuleOccasion.from(j['occasion'] as String?),
    audience: CapsuleAudience.from(j['audience'] as String?),
    unlockAt:
        DateTime.tryParse(j['unlockAt'] as String? ?? '')?.toLocal() ??
        DateTime.now(),
    createdAt:
        DateTime.tryParse(j['createdAt'] as String? ?? '')?.toLocal() ??
        DateTime.now(),
    locked: (j['locked'] as bool?) ?? true,
    isMine: (j['isMine'] as bool?) ?? false,
    myRole: j['myRole'] as String?,
    canAdd: (j['canAdd'] as bool?) ?? false,
    owner: FliqUser.fromJson((j['owner'] as Map).cast<String, dynamic>()),
    itemCount: (j['itemCount'] as num?)?.toInt() ?? 0,
    kinds: ((j['kinds'] as List?) ?? const []).cast<String>(),
    items: ((j['items'] as List?) ?? const [])
        .map((i) => CapsuleItem.fromJson((i as Map).cast<String, dynamic>()))
        .toList(),
    recipientCount: (j['recipientCount'] as num?)?.toInt() ?? 0,
    contributorCount: (j['contributorCount'] as num?)?.toInt() ?? 0,
    people: ((j['people'] as List?) ?? const [])
        .map((p) => CapsulePerson.fromJson((p as Map).cast<String, dynamic>()))
        .toList(),
  );

  final String id;
  final String title;
  final CapsuleOccasion? occasion;
  final CapsuleAudience audience;
  final DateTime unlockAt;
  final DateTime createdAt;
  final bool locked;
  final bool isMine;

  /// owner | contributor | recipient | null (sees it as a follower/public).
  final String? myRole;
  final bool canAdd;
  final FliqUser owner;
  final int itemCount;

  /// The kinds of things inside (text, image, video, audio).
  final List<String> kinds;
  final List<CapsuleItem> items;
  final int recipientCount;
  final int contributorCount;
  final List<CapsulePerson> people;

  /// Still sealed right now (the server's word, or the clock has not
  /// reached the date yet).
  bool get isSealed => locked && unlockAt.isAfter(DateTime.now());

  bool get isMember => myRole == 'recipient' || myRole == 'contributor';
}

/// "3 years", "5 days", "2 h 10 min", "45 s": the time left until [to].
String timeUntil(DateTime to, {DateTime? now}) {
  final d = to.difference(now ?? DateTime.now());
  if (d.isNegative) return 'now';
  if (d.inDays >= 365) {
    final y = d.inDays ~/ 365;
    return '$y ${y == 1 ? 'year' : 'years'}';
  }
  if (d.inDays >= 60) return '${d.inDays ~/ 30} months';
  if (d.inDays >= 1) return '${d.inDays} ${d.inDays == 1 ? 'day' : 'days'}';
  if (d.inHours >= 1) return '${d.inHours} h ${d.inMinutes % 60} min';
  if (d.inMinutes >= 1) return '${d.inMinutes} min';
  return '${d.inSeconds} s';
}
