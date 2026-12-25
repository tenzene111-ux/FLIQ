import '../auth/fliq_user.dart';

/// FLIQ SPOT: messages and videos people leave at real places. Positions,
/// distances and what's inside all come from the server, which blurs other
/// people's spots and keeps them locked until you're standing there.

double? _double(Object? j) => (j as num?)?.toDouble();
int? _intOrNull(Object? j) => (j as num?)?.toInt();
DateTime? _time(Object? j) =>
    j is String ? DateTime.tryParse(j)?.toLocal() : null;
String? _str(Object? j) => j is String && j.isNotEmpty ? j : null;

/// Who can find a spot, as the server names it.
const spotVisibilities = {
  'public': 'Everyone nearby',
  'followers': 'My followers',
  'mutuals': 'People I follow back',
  'people': 'Only people I choose',
  'private': 'Only me',
};

/// How long a spot stays, as the server names it.
const spotDurations = {
  '3h': '3 hours',
  '24h': '1 day',
  '7d': '1 week',
  '30d': '30 days',
  'forever': 'Until I delete it',
};

class SpotVideo {
  const SpotVideo({required this.id, this.thumbnailUrl, this.caption});
  final String id;
  final String? thumbnailUrl;
  final String? caption;
}

class Spot {
  const Spot({
    required this.code,
    required this.kind,
    required this.mine,
    required this.lat,
    required this.lng,
    this.owner,
    this.radiusM = 50,
    this.visibility = 'public',
    this.expiresAt,
    this.distance,
    this.distanceM,
    this.bearing,
    this.canOpen = false,
    this.found = false,
    this.finds,
    this.people,
    this.text,
    this.video,
  });

  factory Spot.fromJson(Map<String, dynamic> j) {
    final v = j['video'];
    return Spot(
      code: j['code'] as String,
      kind: (j['kind'] as String?) ?? 'message',
      mine: j['mine'] == true,
      owner: j['owner'] is Map
          ? FliqUser.fromJson((j['owner'] as Map).cast<String, dynamic>())
          : null,
      lat: _double(j['lat']) ?? 0,
      lng: _double(j['lng']) ?? 0,
      radiusM: _intOrNull(j['radiusM']) ?? 50,
      visibility: (j['visibility'] as String?) ?? 'public',
      expiresAt: _time(j['expiresAt']),
      distance: _str(j['distance']),
      distanceM: _intOrNull(j['distanceM']),
      bearing: _double(j['bearing']),
      canOpen: j['canOpen'] == true,
      found: j['found'] == true,
      finds: _intOrNull(j['finds']),
      people: _intOrNull(j['people']),
      text: _str(j['text']),
      video: v is Map
          ? SpotVideo(
              id: v['id'] as String,
              thumbnailUrl: _str(v['thumbnailUrl']),
              caption: _str(v['caption']),
            )
          : null,
    );
  }

  final String code;
  final String kind; // message | video
  final bool mine;
  final FliqUser? owner;
  final double lat;
  final double lng;
  final int radiusM;
  final String visibility;
  final DateTime? expiresAt;

  /// Rounded on purpose ("under 100 m", "350 m", "1.2 km").
  final String? distance;
  final int? distanceM;

  /// Compass direction from you to the spot, in degrees (0 = north).
  final double? bearing;
  final bool canOpen;
  final bool found;

  /// For your own spots: how many people found it (never who).
  final int? finds;
  final int? people;
  final String? text;
  final SpotVideo? video;

  bool get isOpen => mine || found;
  bool get isVideo => kind == 'video';
}

class SpotSettings {
  const SpotSettings({this.approximate = true, this.peopleSpots = 'mutuals'});
  factory SpotSettings.fromJson(Map<String, dynamic> j) => SpotSettings(
    approximate: j['approximate'] != false,
    peopleSpots: (j['peopleSpots'] as String?) ?? 'mutuals',
  );

  /// On by default: searches use a rough position, and spots can't be left
  /// or opened until it's switched off.
  final bool approximate;

  /// Whether people you follow each other with can leave spots just for you
  /// (mutuals) or not (nobody).
  final String peopleSpots;
}

class NearbySpots {
  const NearbySpots({
    required this.spots,
    required this.approximate,
    required this.radiusM,
  });
  final List<Spot> spots;
  final bool approximate;
  final int radiusM;
}
