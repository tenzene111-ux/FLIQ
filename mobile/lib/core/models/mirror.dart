import '../auth/fliq_user.dart';

/// FLIQ MIRROR: a creator's explorable 3D space. What's in it, and who may
/// see each piece, comes from the server; the app draws the space from one
/// of the reusable templates.

String? _str(Object? j) => j is String && j.isNotEmpty ? j : null;

const mirrorTemplates = {
  'gallery': 'Gallery',
  'studio': 'Studio',
  'garden': 'Garden',
  'orbit': 'Orbit',
};

const mirrorTemplateHints = {
  'gallery': 'A room with your work on the walls',
  'studio': 'A curved wall of screens',
  'garden': 'Pieces on stands in an open garden',
  'orbit': 'Floating all around you in space',
};

const mirrorThemes = {
  'violet': 'Violet',
  'ocean': 'Ocean',
  'sunset': 'Sunset',
  'forest': 'Forest',
  'gold': 'Gold',
  'mono': 'Mono',
};

const mirrorKinds = {
  'video': 'Video',
  'collection': 'Collection',
  'project': 'Made together',
  'community': 'Community',
};

class MirrorObject {
  const MirrorObject({
    required this.kind,
    required this.id,
    required this.title,
    this.subtitle = '',
    this.imageUrl,
    this.open = const {},
  });

  factory MirrorObject.fromJson(Map<String, dynamic> j) => MirrorObject(
    kind: (j['kind'] as String?) ?? 'video',
    id: j['id'] as String,
    title: (j['title'] as String?) ?? '',
    subtitle: (j['subtitle'] as String?) ?? '',
    imageUrl: _str(j['imageUrl']),
    open: ((j['open'] as Map?) ?? const {}).cast<String, dynamic>(),
  );

  final String kind; // video | collection | project | community
  final String id;
  final String title;
  final String subtitle;
  final String? imageUrl;
  final Map<String, dynamic> open;
}

class MirrorSpace {
  const MirrorSpace({
    required this.owner,
    required this.objects,
    this.mine = false,
    this.enabled = true,
    this.customised = false,
    this.template = 'gallery',
    this.theme = 'violet',
    this.title = '',
    this.welcome,
    this.visits,
    this.taps,
  });

  factory MirrorSpace.fromJson(Map<String, dynamic> j) => MirrorSpace(
    owner: FliqUser.fromJson(((j['owner'] as Map?) ?? const {}).cast()),
    objects: ((j['objects'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => MirrorObject.fromJson(e.cast()))
        .toList(),
    mine: j['mine'] == true,
    enabled: j['enabled'] != false,
    customised: j['customised'] == true,
    template: (j['template'] as String?) ?? 'gallery',
    theme: (j['theme'] as String?) ?? 'violet',
    title: (j['title'] as String?) ?? '',
    welcome: _str(j['welcome']),
    visits: (j['visits'] as num?)?.toInt(),
    taps: (j['taps'] as num?)?.toInt(),
  );

  final FliqUser owner;
  final List<MirrorObject> objects;
  final bool mine;
  final bool enabled;
  final bool customised;
  final String template;
  final String theme;
  final String title;
  final String? welcome;
  final int? visits;
  final int? taps;
}

class MirrorItem {
  const MirrorItem(this.kind, this.id);
  final String kind;
  final String id;
  Map<String, dynamic> toJson() => {'kind': kind, 'id': id};
  @override
  bool operator ==(Object other) =>
      other is MirrorItem && other.kind == kind && other.id == id;
  @override
  int get hashCode => Object.hash(kind, id);
}

class MirrorOption {
  const MirrorOption({
    required this.kind,
    required this.id,
    required this.title,
    this.subtitle,
    this.imageUrl,
  });
  factory MirrorOption.fromJson(Map<String, dynamic> j) => MirrorOption(
    kind: j['kind'] as String,
    id: j['id'] as String,
    title: (j['title'] as String?) ?? '',
    subtitle: _str(j['subtitle']),
    imageUrl: _str(j['imageUrl']),
  );
  final String kind;
  final String id;
  final String title;
  final String? subtitle;
  final String? imageUrl;
  MirrorItem get item => MirrorItem(kind, id);
}

class MirrorSettings {
  const MirrorSettings({
    this.enabled = true,
    this.template = 'gallery',
    this.theme = 'violet',
    this.title,
    this.welcome,
    this.items = const [],
  });
  factory MirrorSettings.fromJson(Map<String, dynamic> j) => MirrorSettings(
    enabled: j['enabled'] != false,
    template: (j['template'] as String?) ?? 'gallery',
    theme: (j['theme'] as String?) ?? 'violet',
    title: _str(j['title']),
    welcome: _str(j['welcome']),
    items: ((j['items'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => MirrorItem(e['kind'] as String, e['id'] as String))
        .toList(),
  );
  final bool enabled;
  final String template;
  final String theme;
  final String? title;
  final String? welcome;
  final List<MirrorItem> items;
}

class MirrorMine {
  const MirrorMine({
    required this.settings,
    required this.options,
    this.visits = 0,
    this.taps = 0,
  });
  final MirrorSettings settings;
  final List<MirrorOption> options;
  final int visits;
  final int taps;
}
