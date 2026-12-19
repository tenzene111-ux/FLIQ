/// FLIQ MEMORY: private search of your own FLIQ history.
library;

/// Kinds you switch on or off. Chats aren't here: each chat is allowed on
/// its own (MemoryOverview.chatIds).
const memorySources = [
  'liked',
  'saved',
  'collection',
  'watched',
  'posted',
  'comment',
];

const memorySourceLabel = {
  'liked': 'Videos you liked',
  'saved': 'Videos you saved',
  'watched': 'Videos you watched',
  'posted': 'Your own posts',
  'comment': 'Your comments',
  'collection': 'Your collections',
  'message': 'Chats you allowed',
};

const memorySourceShort = {
  'liked': 'Liked',
  'saved': 'Saved',
  'watched': 'Watched',
  'posted': 'Posted',
  'comment': 'Comment',
  'collection': 'Collection',
  'message': 'Chat',
};

DateTime? _date(Object? v) =>
    v is String ? DateTime.tryParse(v)?.toLocal() : null;
List<String> _strings(Object? v) =>
    v is List ? v.map((e) => '$e').toList() : const [];

class MemoryOverview {
  const MemoryOverview({
    required this.enabled,
    required this.paused,
    required this.sources,
    required this.aiSearch,
    required this.counts,
    required this.total,
    required this.embedded,
    this.chatIds = const [],
    this.maxChats = 50,
    this.lastIndexedAt,
  });

  final bool enabled;
  final bool paused;
  final List<String> sources;
  final bool aiSearch;
  final Map<String, int> counts;
  final int total;
  final int embedded;

  /// Chats you allowed one by one. No chat is read without this.
  final List<String> chatIds;
  final int maxChats;
  final DateTime? lastIndexedAt;

  factory MemoryOverview.fromJson(Map<String, dynamic> j) => MemoryOverview(
    enabled: j['enabled'] == true,
    paused: j['paused'] == true,
    sources: _strings(j['sources']),
    aiSearch: j['aiSearch'] == true,
    counts: {
      for (final e in ((j['counts'] as Map?) ?? const {}).entries)
        '${e.key}': (e.value as num?)?.toInt() ?? 0,
    },
    total: (j['total'] as num?)?.toInt() ?? 0,
    embedded: (j['embedded'] as num?)?.toInt() ?? 0,
    chatIds: _strings(j['chatIds']),
    maxChats: (j['maxChats'] as num?)?.toInt() ?? 50,
    lastIndexedAt: _date(j['lastIndexedAt']),
  );
}

class MemoryPerson {
  const MemoryPerson({
    required this.id,
    required this.username,
    required this.displayName,
    this.avatarUrl,
  });
  final String id;
  final String username;
  final String displayName;
  final String? avatarUrl;

  String get name => displayName.isNotEmpty ? displayName : username;

  factory MemoryPerson.fromJson(Map<String, dynamic> j) => MemoryPerson(
    id: '${j['id']}',
    username: '${j['username'] ?? ''}',
    displayName: '${j['displayName'] ?? ''}',
    avatarUrl: j['avatarUrl'] as String?,
  );
}

class MemoryVideo {
  const MemoryVideo({
    required this.id,
    required this.caption,
    required this.thumbnailUrl,
    this.user,
  });
  final String id;
  final String caption;
  final String thumbnailUrl;
  final MemoryPerson? user;

  factory MemoryVideo.fromJson(Map<String, dynamic> j) => MemoryVideo(
    id: '${j['id']}',
    caption: '${j['caption'] ?? ''}',
    thumbnailUrl: '${j['thumbnailUrl'] ?? ''}',
    user: j['user'] is Map
        ? MemoryPerson.fromJson((j['user'] as Map).cast<String, dynamic>())
        : null,
  );
}

class MemoryResult {
  const MemoryResult({
    required this.id,
    required this.source,
    required this.sources,
    required this.text,
    required this.happenedAt,
    this.conversationId,
    this.messageId,
    this.commentId,
    this.video,
    this.person,
    this.why = const [],
  });

  final String id;
  final String source;
  final List<String> sources;
  final String text;
  final DateTime happenedAt;
  final String? conversationId;
  final String? messageId;
  final String? commentId;
  final MemoryVideo? video;
  final MemoryPerson? person;

  /// Plain reasons this came up, like "You liked this on 12 Dec 2026".
  final List<String> why;

  factory MemoryResult.fromJson(Map<String, dynamic> j) => MemoryResult(
    id: '${j['id']}',
    source: '${j['source']}',
    sources: _strings(j['sources']),
    text: '${j['text'] ?? ''}',
    happenedAt: _date(j['happenedAt']) ?? DateTime.now(),
    conversationId: j['conversationId'] as String?,
    messageId: j['messageId'] as String?,
    commentId: j['commentId'] as String?,
    video: j['video'] is Map
        ? MemoryVideo.fromJson((j['video'] as Map).cast<String, dynamic>())
        : null,
    person: j['person'] is Map
        ? MemoryPerson.fromJson((j['person'] as Map).cast<String, dynamic>())
        : null,
    why: _strings(j['why']),
  );
}

/// A chat you can allow into your memory.
class MemoryChat {
  const MemoryChat({
    required this.id,
    required this.title,
    required this.isGroup,
    required this.allowed,
  });
  final String id;
  final String title;
  final bool isGroup;
  final bool allowed;

  factory MemoryChat.fromJson(Map<String, dynamic> j) => MemoryChat(
    id: '${j['id']}',
    title: '${j['title'] ?? 'Chat'}',
    isGroup: j['isGroup'] == true,
    allowed: j['allowed'] == true,
  );
}

class MemorySearch {
  const MemorySearch({
    required this.byMeaning,
    required this.results,
    required this.words,
    required this.sources,
    required this.people,
    this.when,
  });

  /// True when the server searched by meaning (AI), false for matching words.
  final bool byMeaning;
  final List<MemoryResult> results;
  final List<String> words;
  final List<String> sources;
  final List<MemoryPerson> people;
  final String? when;

  factory MemorySearch.fromJson(Map<String, dynamic> j) {
    final u = ((j['understood'] as Map?) ?? const {}).cast<String, dynamic>();
    return MemorySearch(
      byMeaning: j['mode'] == 'ai',
      results: [
        for (final r in (j['results'] as List?) ?? const [])
          MemoryResult.fromJson((r as Map).cast<String, dynamic>()),
      ],
      words: _strings(u['words']),
      sources: _strings(u['sources']),
      people: [
        for (final p in (u['people'] as List?) ?? const [])
          MemoryPerson.fromJson((p as Map).cast<String, dynamic>()),
      ],
      when: u['when'] as String?,
    );
  }
}
