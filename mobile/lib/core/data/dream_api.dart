import '../models/dream.dart';
import 'fliq_api.dart';

/// FLIQ DREAM calls (/api/dream).
extension DreamApi on FliqApi {
  Future<({List<DreamCard> dreams, DreamPrices prices})> myDreams() async {
    final j = await client.get('/dream');
    return (
      dreams: _cards(j['dreams']),
      prices: DreamPrices.fromJson(((j['prices'] as Map?) ?? const {}).cast()),
    );
  }

  Future<List<DreamCard>> exploreDreams() async =>
      _cards((await client.get('/dream/explore'))['dreams']);

  Future<Dream> createDream({
    required String prompt,
    required String style,
    required String media,
  }) async {
    final j = await client.post(
      '/dream',
      body: {'prompt': prompt, 'style': style, 'media': media},
    );
    return Dream.fromJson((j['dream'] as Map).cast());
  }

  Future<Dream> dream(String code, {String? key}) async {
    final j = await client.get('/dream/$code', query: {'k': ?key});
    return Dream.fromJson((j['dream'] as Map).cast());
  }

  Future<Dream> updateDream(String code, {String? visibility, String? title}) =>
      _one(
        client.patch(
          '/dream/$code',
          body: {'visibility': ?visibility, 'title': ?title},
        ),
      );

  Future<void> deleteDream(String code) => client.delete('/dream/$code');

  Future<Dream> cancelDream(String code) =>
      _one(client.post('/dream/$code/cancel'));

  Future<Dream> retryDream(String code) =>
      _one(client.post('/dream/$code/retry'));

  Future<Dream> newDreamLink(String code) =>
      _one(client.post('/dream/$code/new-link'));

  Future<Dream> makeSceneVideo(String code, String sceneKey) =>
      _one(client.post('/dream/$code/scenes/$sceneKey/video'));

  Future<void> saveDreamProgress(
    String code,
    List<String> path, {
    String? key,
  }) => client.post('/dream/$code/progress${_k(key)}', body: {'path': path});

  Future<void> reportDream(String code, String reason, {String? key}) =>
      client.post('/dream/$code/report${_k(key)}', body: {'reason': reason});

  String _k(String? key) =>
      key == null ? '' : '?k=${Uri.encodeQueryComponent(key)}';

  Future<Dream> _one(Future<Map<String, dynamic>> call) async =>
      Dream.fromJson(((await call)['dream'] as Map).cast());

  List<DreamCard> _cards(Object? j) => ((j as List?) ?? const [])
      .whereType<Map>()
      .map((e) => DreamCard.fromJson(e.cast()))
      .toList();
}
