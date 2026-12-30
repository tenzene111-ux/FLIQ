import '../auth/fliq_user.dart';

/// FLIQ DREAM: short branching stories written (and optionally drawn or
/// filmed) by AI from a prompt. Everything here comes from the server; the
/// app never makes up scenes or pictures.

FliqUser? _user(Object? j) =>
    j is Map ? FliqUser.fromJson(j.cast<String, dynamic>()) : null;
DateTime? _time(Object? j) =>
    j is String ? DateTime.tryParse(j)?.toLocal() : null;
int _int(Object? j) => (j as num?)?.toInt() ?? 0;
String? _str(Object? j) => j is String && j.isNotEmpty ? j : null;
List<Map<String, dynamic>> _list(Object? j) => j is List
    ? j.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList()
    : const [];

const dreamStyles = {
  'cinematic': 'Cinematic',
  'anime': 'Anime',
  'watercolor': 'Watercolour',
  'comic': 'Comic',
  'storybook': 'Storybook',
  'photo': 'Photo-real',
};

/// Today's free uses and prices, as the server counts them.
class DreamPrices {
  const DreamPrices({
    this.storiesOn = false,
    this.imagesOn = false,
    this.videoOn = false,
    this.freeStoriesLeft = 0,
    this.freeIllustratedLeft = 0,
    this.imageCoins = 0,
    this.videoCoins = 0,
    this.storiesToday = 0,
    this.maxPerDay = 0,
  });

  factory DreamPrices.fromJson(Map<String, dynamic> j) => DreamPrices(
    storiesOn: j['storiesOn'] == true,
    imagesOn: j['imagesOn'] == true,
    videoOn: j['videoOn'] == true,
    freeStoriesLeft: _int(j['freeStoriesLeft']),
    freeIllustratedLeft: _int(j['freeIllustratedLeft']),
    imageCoins: _int(j['imageCoins']),
    videoCoins: _int(j['videoCoins']),
    storiesToday: _int(j['storiesToday']),
    maxPerDay: _int(j['maxPerDay']),
  );

  final bool storiesOn;
  final bool imagesOn;
  final bool videoOn;
  final int freeStoriesLeft;
  final int freeIllustratedLeft;
  final int imageCoins;
  final int videoCoins;
  final int storiesToday;
  final int maxPerDay;
}

/// A dream in a list.
class DreamCard {
  const DreamCard({
    required this.code,
    required this.title,
    this.logline,
    required this.status,
    required this.style,
    required this.visibility,
    this.plays = 0,
    this.cover,
    this.owner,
    this.createdAt,
  });

  factory DreamCard.fromJson(Map<String, dynamic> j) => DreamCard(
    code: j['code'] as String,
    title: (j['title'] as String?) ?? 'Writing your story…',
    logline: _str(j['logline']),
    status: (j['status'] as String?) ?? 'queued',
    style: (j['style'] as String?) ?? 'cinematic',
    visibility: (j['visibility'] as String?) ?? 'private',
    plays: _int(j['plays']),
    cover: _str(j['cover']),
    owner: _user(j['owner']),
    createdAt: _time(j['createdAt']),
  );

  final String code;
  final String title;
  final String? logline;
  final String status;
  final String style;
  final String visibility;
  final int plays;
  final String? cover;
  final FliqUser? owner;
  final DateTime? createdAt;
}

class DreamChoice {
  const DreamChoice(this.label, this.to);
  final String label;
  final String to;
}

class DreamScene {
  const DreamScene({
    required this.key,
    required this.title,
    required this.narration,
    this.choices = const [],
    this.ending,
    this.imageStatus = 'none',
    this.imageUrl,
    this.videoStatus = 'none',
    this.videoUrl,
    this.error,
  });

  factory DreamScene.fromJson(Map<String, dynamic> j) => DreamScene(
    key: j['key'] as String,
    title: (j['title'] as String?) ?? '',
    narration: (j['narration'] as String?) ?? '',
    choices: [
      for (final c in _list(j['choices']))
        if (c['label'] is String && c['to'] is String)
          DreamChoice(c['label'] as String, c['to'] as String),
    ],
    ending: _str(j['ending']),
    imageStatus: (j['imageStatus'] as String?) ?? 'none',
    imageUrl: _str(j['imageUrl']),
    videoStatus: (j['videoStatus'] as String?) ?? 'none',
    videoUrl: _str(j['videoUrl']),
    error: _str(j['error']),
  );

  final String key;
  final String title;
  final String narration;
  final List<DreamChoice> choices;
  final String? ending;
  final String imageStatus;
  final String? imageUrl;
  final String videoStatus;
  final String? videoUrl;
  final String? error;

  bool get isEnding => choices.isEmpty;
}

class Dream {
  const Dream({
    required this.code,
    this.title,
    this.logline,
    this.prompt,
    required this.style,
    required this.media,
    required this.status,
    this.error,
    required this.visibility,
    this.mine = false,
    this.owner,
    this.link,
    required this.ai,
    this.startScene,
    this.plays = 0,
    this.coinsCharged = 0,
    this.coinsRefunded = 0,
    this.queued = 0,
    this.running = 0,
    this.done = 0,
    this.failed = 0,
    this.scenes = const [],
    this.path = const [],
    this.finished = false,
    this.createdAt,
  });

  factory Dream.fromJson(Map<String, dynamic> j) {
    final jobs = (j['jobs'] as Map?)?.cast<String, dynamic>() ?? const {};
    final progress = (j['progress'] as Map?)?.cast<String, dynamic>();
    return Dream(
      code: j['code'] as String,
      title: _str(j['title']),
      logline: _str(j['logline']),
      prompt: _str(j['prompt']),
      style: (j['style'] as String?) ?? 'cinematic',
      media: (j['media'] as String?) ?? 'text',
      status: (j['status'] as String?) ?? 'queued',
      error: _str(j['error']),
      visibility: (j['visibility'] as String?) ?? 'private',
      mine: j['mine'] == true,
      owner: _user(j['owner']),
      link: _str(j['link']),
      ai: (j['ai'] as String?) ?? 'Made with AI.',
      startScene: _str(j['startScene']),
      plays: _int(j['plays']),
      coinsCharged: _int(j['coinsCharged']),
      coinsRefunded: _int(j['coinsRefunded']),
      queued: _int(jobs['queued']),
      running: _int(jobs['running']),
      done: _int(jobs['done']),
      failed: _int(jobs['failed']),
      scenes: [for (final s in _list(j['scenes'])) DreamScene.fromJson(s)],
      path: progress?['path'] is List
          ? (progress!['path'] as List).whereType<String>().toList()
          : const [],
      finished: progress?['finished'] == true,
      createdAt: _time(j['createdAt']),
    );
  }

  final String code;
  final String? title;
  final String? logline;
  final String? prompt;
  final String style;
  final String media;
  final String status;
  final String? error;
  final String visibility;
  final bool mine;
  final FliqUser? owner;
  final String? link;
  final String ai;
  final String? startScene;
  final int plays;
  final int coinsCharged;
  final int coinsRefunded;
  final int queued;
  final int running;
  final int done;
  final int failed;
  final List<DreamScene> scenes;
  final List<String> path;
  final bool finished;
  final DateTime? createdAt;

  /// Still being written or drawn: worth checking again soon.
  bool get working =>
      status == 'queued' ||
      status == 'writing' ||
      status == 'drawing' ||
      queued + running > 0;
  bool get ready => status == 'ready';

  DreamScene? scene(String? key) {
    for (final s in scenes) {
      if (s.key == key) return s;
    }
    return null;
  }
}

/// What the status means, in plain words.
String dreamStatusText(String status) => switch (status) {
  'queued' => 'Waiting to start',
  'writing' => 'Writing the story',
  'drawing' => 'Drawing the scenes',
  'ready' => 'Ready',
  'failed' => "Couldn't be made",
  'blocked' => 'Stopped by the safety check',
  'cancelled' => 'Cancelled',
  _ => status,
};
