import 'video.dart';

/// A choice button in a FLIQ CHOICE story: at the end of clip [from], plays
/// clip [to]. [picks] is how many people chose it (shown like a poll).
class StoryChoice {
  StoryChoice({
    required this.id,
    required this.from,
    required this.to,
    required this.label,
    this.picks = 0,
  });

  factory StoryChoice.fromJson(Map<String, dynamic> j) => StoryChoice(
    id: j['id'] as String,
    from: j['from'] as String,
    to: j['to'] as String,
    label: (j['label'] as String?) ?? '',
    picks: (j['picks'] as num?)?.toInt() ?? 0,
  );

  final String id;
  final String from;
  final String to;
  String label;
  int picks;
}

/// How one clip behaves: when its choices show ([showAt] seconds in, or at
/// the end when null), an optional [countdown] after which [defaultTo] (or
/// the first choice) plays, and a name for it when it's an ending.
class StoryScene {
  StoryScene({
    required this.videoId,
    this.showAt,
    this.countdown,
    this.defaultTo,
    this.endingTitle,
  });

  factory StoryScene.fromJson(Map<String, dynamic> j) => StoryScene(
    videoId: j['videoId'] as String,
    showAt: (j['showAt'] as num?)?.toInt(),
    countdown: (j['countdown'] as num?)?.toInt(),
    defaultTo: j['defaultTo'] as String?,
    endingTitle: j['endingTitle'] as String?,
  );

  final String videoId;
  int? showAt;
  int? countdown;
  String? defaultTo;
  String? endingTitle;

  bool get isEmpty =>
      showAt == null &&
      countdown == null &&
      defaultTo == null &&
      (endingTitle == null || endingTitle!.trim().isEmpty);

  Map<String, dynamic> toJson() => {
    'videoId': videoId,
    'showAt': showAt,
    'countdown': countdown,
    'defaultTo': defaultTo,
    'endingTitle': endingTitle,
  };
}

/// Where the viewer got to in a story.
class StoryProgress {
  StoryProgress({
    required this.currentVideoId,
    this.path = const [],
    this.completedAt,
    this.endingVideoId,
  });

  static StoryProgress? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final j = raw.cast<String, dynamic>();
    return StoryProgress(
      currentVideoId: j['currentVideoId'] as String,
      path: ((j['path'] as List?) ?? const []).cast<String>(),
      completedAt: DateTime.tryParse(j['completedAt'] as String? ?? ''),
      endingVideoId: j['endingVideoId'] as String?,
    );
  }

  final String currentVideoId;
  final List<String> path;
  final DateTime? completedAt;
  final String? endingVideoId;

  bool get finished => completedAt != null;
}

/// A FLIQ CHOICE branching story (GET /api/videos/:id/choices).
class ChoiceStory {
  ChoiceStory({
    required this.rootId,
    required this.isMine,
    required this.clips,
    required this.choices,
    required this.scenes,
    this.myPicks = const {},
    this.progress,
  });

  factory ChoiceStory.fromJson(Map<String, dynamic> j) {
    final clips = <String, FliqVideo>{};
    for (final c in (j['clips'] as List?) ?? const []) {
      final v = FliqVideo.fromJson((c as Map).cast<String, dynamic>());
      clips[v.id] = v;
    }
    return ChoiceStory(
      rootId: j['rootId'] as String,
      isMine: (j['isMine'] as bool?) ?? false,
      clips: clips,
      choices: ((j['choices'] as List?) ?? const [])
          .map((c) => StoryChoice.fromJson((c as Map).cast<String, dynamic>()))
          .toList(),
      scenes: {
        for (final s in (j['scenes'] as List?) ?? const [])
          (s as Map)['videoId'] as String: StoryScene.fromJson(
            s.cast<String, dynamic>(),
          ),
      },
      myPicks: ((j['myPicks'] as List?) ?? const []).cast<String>().toSet(),
      progress: StoryProgress.fromJson(j['progress']),
    );
  }

  /// An empty story starting at [root] (for the editor).
  factory ChoiceStory.startingAt(FliqVideo root) => ChoiceStory(
    rootId: root.id,
    isMine: true,
    clips: {root.id: root},
    choices: [],
    scenes: {},
  );

  final String rootId;
  final bool isMine;
  final Map<String, FliqVideo> clips;
  final List<StoryChoice> choices;
  final Map<String, StoryScene> scenes;
  final Set<String> myPicks;
  StoryProgress? progress;

  FliqVideo get root => clips[rootId]!;

  List<StoryChoice> choicesFrom(String videoId) =>
      choices.where((c) => c.from == videoId).toList();

  StoryScene sceneOf(String videoId) =>
      scenes[videoId] ?? StoryScene(videoId: videoId);

  bool isEnding(String videoId) => choicesFrom(videoId).isEmpty;

  /// Every clip that a choice leads to from [videoId], and on from there.
  Set<String> clipsAfter(String videoId) {
    final out = <String>{};
    final todo = [videoId];
    while (todo.isNotEmpty) {
      for (final c in choicesFrom(todo.removeLast())) {
        if (out.add(c.to)) todo.add(c.to);
      }
    }
    return out;
  }

  /// Steps from the start to [videoId] (0 for the start).
  int depthOf(String videoId) {
    var depth = 0;
    var at = videoId;
    while (at != rootId) {
      final parent = choices.where((c) => c.to == at).firstOrNull;
      if (parent == null) return depth;
      at = parent.from;
      depth++;
    }
    return depth;
  }
}

/// The creator's numbers for a story.
class StoryAnalytics {
  StoryAnalytics({
    required this.started,
    required this.finished,
    required this.completionRate,
    required this.replays,
    required this.endings,
    required this.choices,
    required this.stoppedAt,
  });

  factory StoryAnalytics.fromJson(Map<String, dynamic> j) => StoryAnalytics(
    started: (j['started'] as num?)?.toInt() ?? 0,
    finished: (j['finished'] as num?)?.toInt() ?? 0,
    completionRate: (j['completionRate'] as num?)?.toInt() ?? 0,
    replays: (j['replays'] as num?)?.toInt() ?? 0,
    endings: [
      for (final e in (j['endings'] as List?) ?? const [])
        (
          videoId: (e as Map)['videoId'] as String,
          title: e['title'] as String?,
          reached: (e['reached'] as num?)?.toInt() ?? 0,
        ),
    ],
    choices: ((j['choices'] as List?) ?? const [])
        .map((c) => StoryChoice.fromJson((c as Map).cast<String, dynamic>()))
        .toList(),
    stoppedAt: {
      for (final s in (j['stoppedAt'] as List?) ?? const [])
        (s as Map)['videoId'] as String: (s['people'] as num?)?.toInt() ?? 0,
    },
  );

  final int started;
  final int finished;
  final int completionRate;
  final int replays;
  final List<({String videoId, String? title, int reached})> endings;
  final List<StoryChoice> choices;
  final Map<String, int> stoppedAt;
}
