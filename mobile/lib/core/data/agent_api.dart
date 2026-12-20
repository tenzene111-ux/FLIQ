import '../models/agent.dart';
import 'fliq_api.dart';

/// FLIQ AGENT calls (/api/agent).
extension AgentApi on FliqApi {
  // ---- your own AI ----
  Future<AgentDashboard> agentDashboard() async =>
      AgentDashboard.fromJson(await client.get('/agent'));

  Future<AgentDashboard> agentUpdate(Map<String, Object?> changes) async =>
      AgentDashboard.fromJson(await client.patch('/agent', body: changes));

  /// Your public videos, and whether every one is used (no choice made).
  Future<(bool, List<AgentVideo>)> agentVideos() async {
    final j = await client.get('/agent/videos');
    return (
      j['allVideos'] == true,
      [
        for (final v in (j['videos'] as List?) ?? const [])
          AgentVideo.fromJson((v as Map).cast<String, dynamic>()),
      ],
    );
  }

  Future<AgentAnswer> agentAddAnswer(String question, String answer) async =>
      AgentAnswer.fromJson(
        ((await client.post(
                  '/agent/answers',
                  body: {'question': question, 'answer': answer},
                ))['answer']
                as Map)
            .cast<String, dynamic>(),
      );

  Future<AgentAnswer> agentEditAnswer(
    String id, {
    String? question,
    String? answer,
    bool? enabled,
  }) async => AgentAnswer.fromJson(
    ((await client.patch(
              '/agent/answers/$id',
              body: {
                'question': ?question,
                'answer': ?answer,
                'enabled': ?enabled,
              },
            ))['answer']
            as Map)
        .cast<String, dynamic>(),
  );

  Future<void> agentDeleteAnswer(String id) =>
      client.delete('/agent/answers/$id');

  Future<List<AgentConversation>> agentConversations() async {
    final j = await client.get('/agent/conversations');
    return [
      for (final c in (j['conversations'] as List?) ?? const [])
        AgentConversation.fromJson((c as Map).cast<String, dynamic>()),
    ];
  }

  Future<List<AgentMessage>> agentConversation(String id) async =>
      _messages(await client.get('/agent/conversations/$id'));

  Future<void> agentDeleteConversation(String id) =>
      client.delete('/agent/conversations/$id');

  Future<void> agentBlock(String userId, bool blocked) => client.post(
    '/agent/blocked',
    body: {'userId': userId, 'blocked': blocked},
  );

  /// Ask your own AI, to see how it answers. Not saved.
  Future<AgentMessage> agentTry(String q) async => AgentMessage.fromJson(
    ((await client.post('/agent/try', body: {'q': q}))['reply'] as Map)
        .cast<String, dynamic>(),
  );

  // ---- someone else's AI ----
  Future<AgentCard?> agentCard(String username) async =>
      AgentCard.fromJson(await client.get('/agent/u/$username'));

  Future<List<AgentMessage>> agentChat(String username) async =>
      _messages(await client.get('/agent/u/$username/chat'));

  /// Returns the question and the AI's reply, and free questions left today.
  Future<(List<AgentMessage>, int)> agentAsk(String username, String q) async {
    final j = await client.post('/agent/u/$username/ask', body: {'q': q});
    return (_messages(j), (j['freeLeft'] as num?)?.toInt() ?? 0);
  }

  Future<void> agentClearChat(String username) =>
      client.delete('/agent/u/$username/chat');
}

List<AgentMessage> _messages(Map<String, dynamic> j) => [
  for (final m in (j['messages'] as List?) ?? const [])
    AgentMessage.fromJson((m as Map).cast<String, dynamic>()),
];
