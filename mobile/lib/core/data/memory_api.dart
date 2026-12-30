import '../models/memory.dart';
import 'fliq_api.dart';

/// FLIQ MEMORY calls (/api/memory).
extension MemoryApi on FliqApi {
  Future<MemoryOverview> memoryOverview() async =>
      MemoryOverview.fromJson(await client.get('/memory'));

  Future<MemoryOverview> memorySettings({
    bool? enabled,
    bool? paused,
    List<String>? sources,
    List<String>? chatIds,
  }) async => MemoryOverview.fromJson(
    await client.patch(
      '/memory/settings',
      body: {
        'enabled': ?enabled,
        'paused': ?paused,
        'sources': ?sources,
        'chatIds': ?chatIds,
      },
    ),
  );

  /// Your chats, each marked with whether you allowed it.
  Future<List<MemoryChat>> memoryChats() async {
    final j = await client.get('/memory/chats');
    return [
      for (final c in (j['chats'] as List?) ?? const [])
        MemoryChat.fromJson((c as Map).cast<String, dynamic>()),
    ];
  }

  /// Everything in your memory as data you can keep.
  Future<Map<String, dynamic>> memoryExport() async =>
      (await client.get('/memory/export')).cast<String, dynamic>();

  /// Adds your newest history to your memory now (it also happens on its
  /// own every few minutes).
  Future<MemoryOverview> memoryRefresh() async =>
      MemoryOverview.fromJson(await client.post('/memory/refresh'));

  Future<MemorySearch> memorySearch(String q) async => MemorySearch.fromJson(
    await client.post('/memory/search', body: {'q': q}),
  );

  Future<void> memoryForget(String id) => client.delete('/memory/items/$id');

  Future<MemoryOverview> memoryForgetAll() async =>
      MemoryOverview.fromJson(await client.delete('/memory/items'));
}
