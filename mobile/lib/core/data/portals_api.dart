import '../models/portal.dart';
import 'fliq_api.dart';

/// FLIQ PORTALS calls (/api/portals).
extension PortalsApi on FliqApi {
  Future<MyPortals> myPortals() async =>
      MyPortals.fromJson(await client.get('/portals'));

  Future<MyPortal> createPortal(Map<String, Object?> body) async =>
      MyPortal.fromJson(
        ((await client.post('/portals', body: body))['portal'] as Map).cast(),
      );

  Future<MyPortal> updatePortal(String id, Map<String, Object?> body) async =>
      MyPortal.fromJson(
        ((await client.patch('/portals/$id', body: body))['portal'] as Map)
            .cast(),
      );

  Future<void> deletePortal(String id) => client.delete('/portals/$id');

  Future<PortalView> portal(String code, {String? key, String? journey}) async {
    final j = await client.get(
      '/portals/p/$code',
      query: {
        if (key != null && key.isNotEmpty) 'k': key,
        if (journey != null && journey.isNotEmpty) 'j': journey,
      },
    );
    return PortalView(
      portal: PortalCardData.fromJson((j['portal'] as Map).cast()),
      journey: JourneyPlace.fromJson(j['journey']),
      mine: j['mine'] == true,
    );
  }

  /// Goes through a portal: saves it in my history and, with [join], joins
  /// the group chat or community it leads to.
  Future<PortalOpened> openPortal(
    String code, {
    String? key,
    String? journey,
    String? fromKind,
    String? fromId,
    bool join = false,
  }) async {
    final j = await client.post(
      '/portals/p/$code/open',
      body: {
        if (key != null && key.isNotEmpty) 'k': key,
        if (journey != null && journey.isNotEmpty) 'j': journey,
        if (fromKind != null && fromId != null)
          'from': {'kind': fromKind, 'id': fromId},
        if (join) 'join': true,
      },
    );
    return PortalOpened(
      action: (j['action'] as String?) ?? 'open',
      target: j['target'] is Map
          ? PortalTarget.fromJson((j['target'] as Map).cast())
          : null,
      journey: JourneyPlace.fromJson(j['journey']),
    );
  }

  Future<List<PortalCardData>> portalsOnVideo(String videoId) async {
    final j = await client.get('/portals/on/video/$videoId');
    return [
      for (final p in (j['portals'] as List?) ?? const [])
        if (p is Map) PortalCardData.fromJson(p.cast()),
    ];
  }

  Future<({List<PortalCardData> portals, List<JourneyBrief> journeys})>
  portalsOnProfile(String username) async {
    final j = await client.get('/portals/on/user/$username');
    return (
      portals: [
        for (final p in (j['portals'] as List?) ?? const [])
          if (p is Map) PortalCardData.fromJson(p.cast()),
      ],
      journeys: [
        for (final p in (j['journeys'] as List?) ?? const [])
          if (p is Map)
            JourneyBrief(
              code: (p['code'] as String?) ?? '',
              title: (p['title'] as String?) ?? '',
              description: p['description'] as String?,
              steps: (p['steps'] as num?)?.toInt() ?? 0,
            ),
      ],
    );
  }

  Future<List<PortalVisitItem>> portalHistory() async {
    final j = await client.get('/portals/history');
    return [
      for (final h in (j['history'] as List?) ?? const [])
        if (h is Map && h['portal'] is Map)
          PortalVisitItem(
            at:
                DateTime.tryParse((h['at'] as String?) ?? '')?.toLocal() ??
                DateTime.now(),
            portal: PortalCardData.fromJson((h['portal'] as Map).cast()),
          ),
    ];
  }

  Future<void> clearPortalHistory() => client.delete('/portals/history');

  Future<MyJourney> createJourney(Map<String, Object?> body) async =>
      MyJourney.fromJson(
        ((await client.post('/portals/journeys', body: body))['journey'] as Map)
            .cast(),
      );

  Future<MyJourney> updateJourney(String id, Map<String, Object?> body) async =>
      MyJourney.fromJson(
        ((await client.patch('/portals/journeys/$id', body: body))['journey']
                as Map)
            .cast(),
      );

  Future<void> deleteJourney(String id) =>
      client.delete('/portals/journeys/$id');

  Future<JourneyView> journey(String code, {String? key}) async =>
      JourneyView.fromJson(
        await client.get(
          '/portals/j/$code',
          query: {if (key != null && key.isNotEmpty) 'k': key},
        ),
      );
}
