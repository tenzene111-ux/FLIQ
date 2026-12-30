import '../auth/fliq_user.dart';
import '../config/app_config.dart';

// FLIQ DNA: where a video comes from, who made it, what others may do with
// it and who earns from it (GET /api/videos/:id/dna).

Map<String, dynamic> _map(Object? o) =>
    (o as Map?)?.cast<String, dynamic>() ?? const {};
List<Map<String, dynamic>> _list(Object? o) =>
    ((o as List?) ?? const []).map((e) => _map(e)).toList();
DateTime? _date(Object? o) => o == null ? null : DateTime.tryParse('$o');
FliqUser? _user(Object? o) => o == null ? null : FliqUser.fromJson(_map(o));

const creditRoles = <String, String>{
  'co_creator': 'Co-creator',
  'editor': 'Editor',
  'camera': 'Camera',
  'music': 'Music',
  'writer': 'Writer',
  'featured': 'Featured',
  'other': 'Other',
};
String creditRoleLabel(String role) => creditRoles[role] ?? role;

String originLabel(String kind) => switch (kind) {
  'duet' => 'Duet',
  'stitch' => 'Stitch',
  'remix' => 'Remix',
  'reply' => 'Video reply',
  _ => 'Original',
};

/// A box in the family tree.
class TreeNode {
  TreeNode.fromJson(Map<String, dynamic> j)
    : id = j['id'] as String,
      parentId = j['parentId'] as String?,
      kind = (j['kind'] as String?) ?? 'original',
      depth = (j['depth'] as num?)?.toInt() ?? 0,
      isCurrent = (j['isCurrent'] as bool?) ?? false,
      hidden = (j['hidden'] as bool?) ?? false,
      removed = (j['removed'] as bool?) ?? false,
      user = _user(j['user']),
      caption = (j['caption'] as String?) ?? '',
      thumbnailUrl = AppConfig.mediaUrl(j['thumbnailUrl'] as String?);

  final String id;
  final String? parentId;
  final String kind;
  final int depth;
  final bool isCurrent;
  final bool hidden;
  final bool removed;
  final FliqUser? user;
  final String caption;
  final String? thumbnailUrl;
}

class DnaCredit {
  DnaCredit.fromJson(Map<String, dynamic> j)
    : user = FliqUser.fromJson(_map(j['user'])),
      role = (j['role'] as String?) ?? 'other',
      status = (j['status'] as String?) ?? 'invited',
      sharePct = (j['sharePct'] as num?)?.toInt();

  final FliqUser user;
  final String role;

  /// invited | accepted | declined
  final String status;

  /// Only shown to the people in the video's gift shares.
  final int? sharePct;
}

class DnaSplit {
  DnaSplit.fromJson(Map<String, dynamic> j)
    : user = FliqUser.fromJson(_map(j['user'])),
      reason = (j['reason'] as String?) ?? 'owner',
      pct = (j['pct'] as num?)?.toInt() ?? 0;
  final FliqUser user;

  /// owner | contributor | original
  final String reason;
  final int pct;
}

class RemixOption {
  RemixOption.fromJson(Map<String, dynamic> j)
    : kind = j['kind'] as String,
      state = (j['state'] as String?) ?? 'no';
  final String kind;

  /// yes | ask | asked | approved | declined | no
  final String state;
}

class RemixRequestInfo {
  RemixRequestInfo.fromJson(Map<String, dynamic> j)
    : id = j['id'] as String,
      kind = (j['kind'] as String?) ?? 'remix',
      note = j['note'] as String?,
      status = (j['status'] as String?) ?? 'pending',
      sharePct = (j['sharePct'] as num?)?.toInt() ?? 0,
      requester = _user(j['requester']),
      sourceId = _map(j['source'])['id'] as String?,
      sourceCaption = (_map(j['source'])['caption'] as String?) ?? '',
      sourceOwner = _user(_map(j['source'])['user']);
  final String id;
  final String kind;
  final String? note;
  final String status;
  final int sharePct;
  final FliqUser? requester;
  final String? sourceId;
  final String sourceCaption;
  final FliqUser? sourceOwner;
}

class CopyrightClaimInfo {
  CopyrightClaimInfo.fromJson(Map<String, dynamic> j)
    : id = j['id'] as String,
      status = (j['status'] as String?) ?? 'open',
      description = (j['description'] as String?) ?? '',
      originalUrl = j['originalUrl'] as String?,
      originalVideoId = j['originalVideoId'] as String?,
      counterText = j['counterText'] as String?,
      resolution = j['resolution'] as String?,
      claimant = FliqUser.fromJson(_map(j['claimant'])),
      videoId = _map(j['video'])['id'] as String,
      videoCaption = (_map(j['video'])['caption'] as String?) ?? '',
      videoOwner = _user(_map(j['video'])['user']),
      createdAt = _date(j['createdAt']) ?? DateTime.now();
  final String id;

  /// open | countered | upheld | rejected | withdrawn
  final String status;
  final String description;
  final String? originalUrl;
  final String? originalVideoId;
  final String? counterText;
  final String? resolution;
  final FliqUser claimant;
  final String videoId;
  final String videoCaption;
  final FliqUser? videoOwner;
  final DateTime createdAt;

  bool get isOpen => status == 'open' || status == 'countered';
}

class HistoryLine {
  HistoryLine.fromJson(Map<String, dynamic> j)
    : seq = (j['seq'] as num).toInt(),
      type = j['type'] as String,
      text = (j['text'] as String?) ?? '',
      actor = _user(j['actor']),
      hash = (j['hash'] as String?) ?? '',
      createdAt = _date(j['createdAt']) ?? DateTime.now();
  final int seq;
  final String type;
  final String text;
  final FliqUser? actor;
  final String hash;
  final DateTime createdAt;
}

class DnaRights {
  DnaRights.fromJson(Map<String, dynamic> j)
    : remixPolicy = (j['remixPolicy'] as String?) ?? 'open',
      requireCredit = (j['requireCredit'] as bool?) ?? true,
      remixSharePct = (j['remixSharePct'] as num?)?.toInt() ?? 0,
      allowDuet = (j['allowDuet'] as bool?) ?? true,
      allowStitch = (j['allowStitch'] as bool?) ?? true,
      allowSoundReuse = (j['allowSoundReuse'] as bool?) ?? true,
      allowDownload = (j['allowDownload'] as bool?) ?? true,
      allowReuse = (j['allowReuse'] as bool?) ?? true;
  final String remixPolicy;
  final bool requireCredit;
  final int remixSharePct;
  final bool allowDuet;
  final bool allowStitch;
  final bool allowSoundReuse;
  final bool allowDownload;
  final bool allowReuse;
}

class VideoDna {
  VideoDna.fromJson(Map<String, dynamic> j)
    : videoId = _map(j['video'])['id'] as String,
      caption = (_map(j['video'])['caption'] as String?) ?? '',
      thumbnailUrl = AppConfig.mediaUrl(
        _map(j['video'])['thumbnailUrl'] as String?,
      ),
      status = (_map(j['video'])['status'] as String?) ?? 'published',
      owner = FliqUser.fromJson(_map(_map(j['video'])['user'])),
      isOwner = (j['isOwner'] as bool?) ?? false,
      originKind = (_map(j['origin'])['kind'] as String?) ?? 'original',
      parent = j['origin'] is Map && _map(j['origin'])['parent'] != null
          ? TreeNode.fromJson(_map(_map(j['origin'])['parent']))
          : null,
      root = j['origin'] is Map && _map(j['origin'])['root'] != null
          ? TreeNode.fromJson(_map(_map(j['origin'])['root']))
          : null,
      soundTitle = j['sound'] == null
          ? null
          : '${_map(j['sound'])['title']} · ${_map(j['sound'])['artist']}',
      soundOwner = _user(_map(j['sound'])['owner']),
      rights = DnaRights.fromJson(_map(j['rights'])),
      remix = _list(j['remix']).map(RemixOption.fromJson).toList(),
      incoming = _list(j['incomingRequests'])
          .map(RemixRequestInfo.fromJson)
          .toList(),
      credits = _list(j['credits']).map(DnaCredit.fromJson).toList(),
      split = j['split'] == null
          ? null
          : _list(j['split']).map(DnaSplit.fromJson).toList(),
      links = _list(j['attributions']),
      claims = _list(j['claims']).map(CopyrightClaimInfo.fromJson).toList(),
      rootId = _map(j['tree'])['rootId'] as String?,
      tree = _list(_map(j['tree'])['nodes']).map(TreeNode.fromJson).toList(),
      history = _list(j['history']).map(HistoryLine.fromJson).toList(),
      verified = (_map(j['verify'])['ok'] as bool?) ?? false,
      verifiedLines = (_map(j['verify'])['lines'] as num?)?.toInt() ?? 0,
      link = (j['link'] as String?) ?? '',
      creditText = (j['creditText'] as String?) ?? '';

  final String videoId;
  final String caption;
  final String? thumbnailUrl;
  final String status;
  final FliqUser owner;
  final bool isOwner;
  final String originKind;
  final TreeNode? parent;
  final TreeNode? root;
  final String? soundTitle;
  final FliqUser? soundOwner;
  final DnaRights rights;
  final List<RemixOption> remix;
  final List<RemixRequestInfo> incoming;
  final List<DnaCredit> credits;
  final List<DnaSplit>? split;

  /// Source links: {id, label, url}.
  final List<Map<String, dynamic>> links;
  final List<CopyrightClaimInfo> claims;
  final String? rootId;
  final List<TreeNode> tree;
  final List<HistoryLine> history;
  final bool verified;
  final int verifiedLines;
  final String link;
  final String creditText;
}

/// A credit someone gave you (GET /api/dna/credits).
class MyCredit {
  MyCredit.fromJson(Map<String, dynamic> j)
    : role = (j['role'] as String?) ?? 'other',
      sharePct = (j['sharePct'] as num?)?.toInt() ?? 0,
      status = (j['status'] as String?) ?? 'invited',
      videoId = _map(j['video'])['id'] as String,
      caption = (_map(j['video'])['caption'] as String?) ?? '',
      owner = _user(_map(j['video'])['user']);
  final String role;
  final int sharePct;
  final String status;
  final String videoId;
  final String caption;
  final FliqUser? owner;
}
