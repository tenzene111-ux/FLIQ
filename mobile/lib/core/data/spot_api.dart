import '../models/spot.dart';
import 'fliq_api.dart';

/// FLIQ SPOT calls (/api/spot).
extension SpotApi on FliqApi {
  Future<SpotSettings> spotSettings() async => SpotSettings.fromJson(
    ((await client.get('/spot/settings'))['settings'] as Map).cast(),
  );

  Future<SpotSettings> updateSpotSettings({
    bool? approximate,
    String? peopleSpots,
  }) async => SpotSettings.fromJson(
    ((await client.patch(
              '/spot/settings',
              body: {'approximate': ?approximate, 'peopleSpots': ?peopleSpots},
            ))['settings']
            as Map)
        .cast(),
  );

  Future<NearbySpots> nearbySpots(double lat, double lng) async {
    final j = await client.get(
      '/spot/nearby',
      query: {'lat': '$lat', 'lng': '$lng'},
    );
    return NearbySpots(
      spots: _spots(j['spots']),
      approximate: j['approximate'] == true,
      radiusM: (j['radiusM'] as num?)?.toInt() ?? 1500,
    );
  }

  Future<List<Spot>> mySpots() async =>
      _spots((await client.get('/spot/mine'))['spots']);

  Future<Spot> spot(String code, {double? lat, double? lng}) async {
    final j = await client.get(
      '/spot/$code',
      query: {if (lat != null) 'lat': '$lat', if (lng != null) 'lng': '$lng'},
    );
    return Spot.fromJson((j['spot'] as Map).cast());
  }

  /// Leaves a spot exactly where you are. Returns the spot and when others
  /// will start seeing it.
  Future<({Spot spot, DateTime? showsAt})> leaveSpot({
    required String kind,
    String? text,
    String? videoId,
    required double lat,
    required double lng,
    required double accuracyM,
    required int radiusM,
    required String visibility,
    List<String> people = const [],
    required String duration,
  }) async {
    final j = await client.post(
      '/spot',
      body: {
        'kind': kind,
        'text': ?text,
        'videoId': ?videoId,
        'lat': lat,
        'lng': lng,
        'accuracyM': accuracyM,
        'radiusM': radiusM,
        'visibility': visibility,
        if (people.isNotEmpty) 'people': people,
        'duration': duration,
      },
    );
    return (
      spot: Spot.fromJson((j['spot'] as Map).cast()),
      showsAt: j['showsAt'] is String
          ? DateTime.tryParse(j['showsAt'] as String)?.toLocal()
          : null,
    );
  }

  Future<Spot> openSpot(
    String code, {
    required double lat,
    required double lng,
    required double accuracyM,
  }) async {
    final j = await client.post(
      '/spot/$code/open',
      body: {'lat': lat, 'lng': lng, 'accuracyM': accuracyM},
    );
    return Spot.fromJson((j['spot'] as Map).cast());
  }

  Future<void> reportSpot(String code, String reason) =>
      client.post('/spot/$code/report', body: {'reason': reason});

  Future<void> deleteSpot(String code) => client.delete('/spot/$code');

  List<Spot> _spots(Object? j) => ((j as List?) ?? const [])
      .whereType<Map>()
      .map((e) => Spot.fromJson(e.cast()))
      .toList();
}
