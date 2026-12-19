/// FLIQ AGENT: a creator's AI representative.
library;

DateTime _date(Object? v) =>
    (v is String ? DateTime.tryParse(v)?.toLocal() : null) ?? DateTime.now();
List<String> _strings(Object? v) =>
    v is List ? v.map((e) => '$e').toList() : const [];
Map<String, dynamic> _map(Object? v) =>
    v is Map ? v.cast<String, dynamic>() : const {};
int _int(Object? v) => (v as num?)?.toInt() ?? 0;

const agentStyles = ['friendly', 'professional', 'playful', 'short'];
const agentStyleLabel = {
  'friendly': 'Friendly',
  'professional': 'Professional',
  'playful': 'Playful',
  'short': 'Short and direct',
};
const agentAudiences = ['mutuals', 'followers', 'everyone'];
const agentAudienceLabel = {
  'mutuals': 'People who follow each other with you',
  'followers': 'Your followers',
  'everyone': 'Anyone signed in to FLIQ',
};

class AgentSettings {
  const AgentSettings({
    required this.enabled,
    required this.name,
    required this.greeting,
    required this.personality,
    required this.style,
    required this.audience,
    required this.answerWhen,
    required this.knowProfile,
    required this.knowVideos,
    required this.videoIds,
    required this.notes,
    required this.recommend,
    required this.blockedIds,
  });

  final bool enabled;
  final String name;
  final String greeting;
  final String personality;
  final String style;
  final String audience;

  /// always | offline
  final String answerWhen;
  final bool knowProfile;
  final bool knowVideos;

  /// Chosen videos. Empty means all your public videos.
  final List<String> videoIds;
  final String notes;
  final bool recommend;
  final List<String> blockedIds;

  factory AgentSettings.fromJson(Map<String, dynamic> j) => AgentSettings(
    enabled: j['enabled'] == true,
    name: '${j['name'] ?? ''}',
    greeting: '${j['greeting'] ?? ''}',
    personality: '${j['personality'] ?? ''}',
    style: '${j['style'] ?? 'friendly'}',
    audience: '${j['audience'] ?? 'mutuals'}',
    answerWhen: '${j['answerWhen'] ?? 'always'}',
    knowProfile: j['knowProfile'] != false,
    knowVideos: j['knowVideos'] != false,
    videoIds: _strings(j['videoIds']),
    notes: '${j['notes'] ?? ''}',
    recommend: j['recommend'] != false,
    blockedIds: _strings(j['blockedIds']),
  );
}

class AgentAnswer {
  const AgentAnswer({
    required this.id,
    required this.question,
    required this.answer,
    required this.enabled,
    required this.uses,
  });
  final String id;
  final String question;
  final String answer;
  final bool enabled;
  final int uses;

  factory AgentAnswer.fromJson(Map<String, dynamic> j) => AgentAnswer(
    id: '${j['id']}',
    question: '${j['question'] ?? ''}',
    answer: '${j['answer'] ?? ''}',
    enabled: j['enabled'] != false,
    uses: _int(j['uses']),
  );
}

class AgentDashboard {
  const AgentDashboard({
    required this.agent,
    required this.aiAvailable,
    required this.freePerDay,
    required this.coinPrice,
    required this.conversations,
    required this.questionsThisWeek,
    required this.approvedThisWeek,
    required this.paidQuestions,
    required this.answers,
  });

  final AgentSettings agent;
  final bool aiAvailable;
  final int freePerDay;
  final int coinPrice;
  final int conversations;
  final int questionsThisWeek;
  final int approvedThisWeek;
  final int paidQuestions;
  final List<AgentAnswer> answers;

  factory AgentDashboard.fromJson(Map<String, dynamic> j) {
    final s = _map(j['stats']);
    return AgentDashboard(
      agent: AgentSettings.fromJson(_map(j['agent'])),
      aiAvailable: j['aiAvailable'] == true,
      freePerDay: _int(j['freePerDay']),
      coinPrice: _int(j['coinPrice']),
      conversations: _int(s['conversations']),
      questionsThisWeek: _int(s['questionsThisWeek']),
      approvedThisWeek: _int(s['approvedThisWeek']),
      paidQuestions: _int(s['paidQuestions']),
      answers: [
        for (final a in (j['answers'] as List?) ?? const [])
          AgentAnswer.fromJson(_map(a)),
      ],
    );
  }
}

class AgentVideo {
  const AgentVideo({
    required this.id,
    required this.caption,
    required this.thumbnailUrl,
    this.chosen = false,
  });
  final String id;
  final String caption;
  final String thumbnailUrl;
  final bool chosen;

  factory AgentVideo.fromJson(Map<String, dynamic> j) => AgentVideo(
    id: '${j['id']}',
    caption: '${j['caption'] ?? ''}',
    thumbnailUrl: '${j['thumbnailUrl'] ?? ''}',
    chosen: j['chosen'] == true,
  );
}

class AgentMessage {
  const AgentMessage({
    required this.id,
    required this.role,
    required this.text,
    required this.kind,
    required this.label,
    required this.videos,
    required this.paid,
    required this.createdAt,
  });

  final String id;

  /// visitor | agent
  final String role;
  final String text;

  /// ai | approved | notice
  final String kind;

  /// Always set on the AI's replies, e.g. "AI-generated".
  final String? label;
  final List<AgentVideo> videos;
  final bool paid;
  final DateTime createdAt;

  bool get fromAI => role == 'agent';

  factory AgentMessage.fromJson(Map<String, dynamic> j) => AgentMessage(
    id: '${j['id']}',
    role: '${j['role']}',
    text: '${j['text'] ?? ''}',
    kind: '${j['kind'] ?? 'ai'}',
    // The server always labels AI replies; never show one without a label.
    label: j['role'] == 'agent'
        ? (j['label'] as String? ?? 'AI-generated')
        : null,
    videos: [
      for (final v in (j['videos'] as List?) ?? const [])
        AgentVideo.fromJson(_map(v)),
    ],
    paid: j['paid'] == true,
    createdAt: _date(j['createdAt']),
  );
}

/// What a visitor sees about someone's AI.
class AgentCard {
  const AgentCard({
    required this.name,
    required this.greeting,
    required this.ownerUsername,
    required this.ownerName,
    this.ownerAvatarUrl,
    required this.canAsk,
    this.reason,
    required this.freeLeft,
    required this.coinPrice,
    required this.aiAvailable,
  });
  final String name;
  final String greeting;
  final String ownerUsername;
  final String ownerName;
  final String? ownerAvatarUrl;
  final bool canAsk;
  final String? reason;
  final int freeLeft;
  final int coinPrice;
  final bool aiAvailable;

  /// Null when the person has no AI switched on.
  static AgentCard? fromJson(Map<String, dynamic> j) {
    final a = j['agent'];
    if (a is! Map) return null;
    final o = _map(a['owner']);
    return AgentCard(
      name: '${a['name'] ?? 'AI'}',
      greeting: '${a['greeting'] ?? ''}',
      ownerUsername: '${o['username'] ?? ''}',
      ownerName:
          '${(o['displayName'] as String?)?.isNotEmpty == true ? o['displayName'] : o['username']}',
      ownerAvatarUrl: o['avatarUrl'] as String?,
      canAsk: j['canAsk'] == true,
      reason: j['reason'] as String?,
      freeLeft: _int(j['freeLeft']),
      coinPrice: _int(j['coinPrice']),
      aiAvailable: j['aiAvailable'] == true,
    );
  }
}

class AgentConversation {
  const AgentConversation({
    required this.id,
    required this.visitorId,
    required this.visitorUsername,
    required this.visitorName,
    this.visitorAvatarUrl,
    required this.blocked,
    required this.lastText,
    required this.count,
    required this.updatedAt,
  });
  final String id;
  final String visitorId;
  final String visitorUsername;
  final String visitorName;
  final String? visitorAvatarUrl;
  final bool blocked;
  final String lastText;
  final int count;
  final DateTime updatedAt;

  factory AgentConversation.fromJson(Map<String, dynamic> j) {
    final v = _map(j['visitor']);
    final name = '${v['displayName'] ?? ''}';
    return AgentConversation(
      id: '${j['id']}',
      visitorId: '${v['id']}',
      visitorUsername: '${v['username'] ?? ''}',
      visitorName: name.isNotEmpty ? name : '${v['username'] ?? ''}',
      visitorAvatarUrl: v['avatarUrl'] as String?,
      blocked: j['blocked'] == true,
      lastText: '${j['lastText'] ?? ''}',
      count: _int(j['count']),
      updatedAt: _date(j['updatedAt']),
    );
  }
}
