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

/// A FLIQ FUTURE time capsule (GET /api/capsules). Its note and media are
/// only sent by the server once [unlockAt] has passed.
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
    this.recipientCount = 0,
    this.hasMedia = false,
    this.note,
    this.mediaUrl,
    this.mediaType,
  });

  factory TimeCapsule.fromJson(Map<String, dynamic> j) => TimeCapsule(
    id: j['id'] as String,
    title: (j['title'] as String?) ?? '',
    audience: CapsuleAudience.from(j['audience'] as String?),
    unlockAt:
        DateTime.tryParse(j['unlockAt'] as String? ?? '')?.toLocal() ??
        DateTime.now(),
    createdAt:
        DateTime.tryParse(j['createdAt'] as String? ?? '')?.toLocal() ??
        DateTime.now(),
    locked: (j['locked'] as bool?) ?? true,
    isMine: (j['isMine'] as bool?) ?? false,
    owner: FliqUser.fromJson((j['owner'] as Map).cast<String, dynamic>()),
    recipientCount: (j['recipientCount'] as num?)?.toInt() ?? 0,
    hasMedia: (j['hasMedia'] as bool?) ?? false,
    note: j['note'] as String?,
    mediaUrl: AppConfig.mediaUrl(j['mediaUrl'] as String?),
    mediaType: j['mediaType'] as String?,
  );

  final String id;
  final String title;
  final CapsuleAudience audience;
  final DateTime unlockAt;
  final DateTime createdAt;
  final bool locked;
  final bool isMine;
  final FliqUser owner;
  final int recipientCount;
  final bool hasMedia;
  final String? note;
  final String? mediaUrl;
  final String? mediaType;

  /// Still sealed right now (the server's word, or the clock has not
  /// reached the date yet).
  bool get isSealed => locked && unlockAt.isAfter(DateTime.now());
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
