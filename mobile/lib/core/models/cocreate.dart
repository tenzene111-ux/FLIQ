import '../auth/fliq_user.dart';

// FLIQ CO-CREATE: projects several creators edit together (/api/cocreate).

Map<String, dynamic> _map(Object? o) =>
    (o as Map?)?.cast<String, dynamic>() ?? const {};
List<Map<String, dynamic>> _list(Object? o) =>
    ((o as List?) ?? const []).map((e) => _map(e)).toList();
DateTime _date(Object? o) => DateTime.tryParse('$o') ?? DateTime.now();
FliqUser? _user(Object? o) => o == null ? null : FliqUser.fromJson(_map(o));

/// What each kind of member can do.
const coPermissions = <String, String>{
  'owner': 'Owner',
  'editor': 'Editor',
  'commenter': 'Commenter',
  'viewer': 'Viewer',
};
const coPermissionHelp = <String, String>{
  'editor': 'Edits the video with you',
  'commenter': 'Comments and suggests changes',
  'viewer': 'Watches how it comes along',
};
String coPermissionLabel(String p) => coPermissions[p] ?? p;

class CoMember {
  CoMember.fromJson(Map<String, dynamic> j)
    : user = FliqUser.fromJson(_map(j['user'])),
      permission = (j['permission'] as String?) ?? 'viewer',
      creditRole = (j['creditRole'] as String?) ?? 'co_creator',
      status = (j['status'] as String?) ?? 'active',
      sharePct = (j['sharePct'] as num?)?.toInt() ?? 0,
      shareStatus = (j['shareStatus'] as String?) ?? 'none',
      editingNow = (j['editingNow'] as bool?) ?? false;

  final FliqUser user;
  final String permission;
  final String creditRole;
  final String status;
  final int sharePct;
  final String shareStatus;
  final bool editingNow;

  bool get isOwner => permission == 'owner';
  bool get invited => status == 'invited';
}

class CoMe {
  CoMe.fromJson(Map<String, dynamic> j)
    : permission = (j['permission'] as String?) ?? 'viewer',
      status = (j['status'] as String?) ?? 'active',
      sharePct = (j['sharePct'] as num?)?.toInt() ?? 0,
      shareStatus = (j['shareStatus'] as String?) ?? 'none',
      creditRole = (j['creditRole'] as String?) ?? 'co_creator';

  final String permission;
  final String status;
  final int sharePct;
  final String shareStatus;
  final String creditRole;

  bool get isOwner => permission == 'owner';
  bool get canEdit => permission == 'owner' || permission == 'editor';
  bool get canComment => canEdit || permission == 'commenter';
  bool get invited => status == 'invited';
}

class CoProject {
  CoProject.fromJson(Map<String, dynamic> j)
    : id = j['id'] as String,
      title = (j['title'] as String?) ?? '',
      status = (j['status'] as String?) ?? 'active',
      version = (j['version'] as num?)?.toInt() ?? 0,
      videoId = j['videoId'] as String?,
      owner = _user(j['owner']),
      me = CoMe.fromJson(_map(j['me'])),
      members = _list(j['members']).map(CoMember.fromJson).toList(),
      ownerSharePct = (j['ownerSharePct'] as num?)?.toInt() ?? 100,
      openComments = (j['openComments'] as num?)?.toInt() ?? 0,
      pendingSuggestions = (j['pendingSuggestions'] as num?)?.toInt() ?? 0,
      hasEdit = (j['hasEdit'] as bool?) ?? false,
      doc = j['doc'] is Map ? Map<String, Object?>.from(j['doc'] as Map) : null,
      updatedAt = _date(j['updatedAt']);

  final String id;
  final String title;
  final String status;
  final int version;
  final String? videoId;
  final FliqUser? owner;
  final CoMe me;
  final List<CoMember> members;
  final int ownerSharePct;
  final int openComments;
  final int pendingSuggestions;
  final bool hasEdit;
  final Map<String, Object?>? doc;
  final DateTime updatedAt;

  bool get published => status == 'published';
  List<CoMember> get editingNow => members.where((m) => m.editingNow).toList();
}

class CoProjectList {
  CoProjectList.fromJson(Map<String, dynamic> j)
    : projects = _list(j['projects']).map(CoProject.fromJson).toList(),
      invites = _list(j['invites']).map(CoProject.fromJson).toList();
  final List<CoProject> projects;
  final List<CoProject> invites;
}

class CoVersion {
  CoVersion.fromJson(Map<String, dynamic> j)
    : version = (j['version'] as num?)?.toInt() ?? 0,
      summary = (j['summary'] as String?) ?? '',
      author = _user(j['author']),
      current = (j['current'] as bool?) ?? false,
      createdAt = _date(j['createdAt']);
  final int version;
  final String summary;
  final FliqUser? author;
  final bool current;
  final DateTime createdAt;
}

class CoComment {
  CoComment.fromJson(Map<String, dynamic> j)
    : id = j['id'] as String,
      text = (j['text'] as String?) ?? '',
      atSecond = (j['atSecond'] as num?)?.toDouble(),
      version = (j['version'] as num?)?.toInt() ?? 0,
      resolved = (j['resolved'] as bool?) ?? false,
      author = _user(j['author']),
      mine = (j['mine'] as bool?) ?? false,
      createdAt = _date(j['createdAt']);
  final String id;
  final String text;
  final double? atSecond;
  final int version;
  final bool resolved;
  final FliqUser? author;
  final bool mine;
  final DateTime createdAt;
}

class CoSuggestion {
  CoSuggestion.fromJson(Map<String, dynamic> j)
    : id = j['id'] as String,
      note = (j['note'] as String?) ?? '',
      summary = (j['summary'] as String?) ?? '',
      status = (j['status'] as String?) ?? 'pending',
      author = _user(j['author']),
      decidedBy = _user(j['decidedBy']),
      mine = (j['mine'] as bool?) ?? false,
      createdAt = _date(j['createdAt']);
  final String id;
  final String note;
  final String summary;
  final String status;
  final FliqUser? author;
  final FliqUser? decidedBy;
  final bool mine;
  final DateTime createdAt;
  bool get pending => status == 'pending';
}

/// A part of the edit two people changed differently at the same time.
class CoConflict {
  CoConflict.fromJson(Map<String, dynamic> j)
    : path = (j['path'] as String?) ?? '',
      label = (j['label'] as String?) ?? 'a part of the edit',
      mine = j['mine'],
      theirs = j['theirs'];
  final String path;
  final String label;
  final Object? mine;
  final Object? theirs;
}

/// The server's answer to a save that clashed: nothing was saved.
class CoConflictReply {
  CoConflictReply.fromJson(Map<String, dynamic> j)
    : conflicts = _list(j['conflicts']).map(CoConflict.fromJson).toList(),
      merged = Map<String, Object?>.from(_map(j['merged'])),
      version = (j['version'] as num?)?.toInt() ?? 0,
      message = (j['error'] as String?) ?? 'Someone changed the same part.';
  final List<CoConflict> conflicts;
  final Map<String, Object?> merged;
  final int version;
  final String message;
}

/// The shared edit as the server has it.
class CoDoc {
  CoDoc({
    required this.version,
    required this.changed,
    this.doc,
    this.editingNow = const [],
    this.merged = false,
  });
  factory CoDoc.fromJson(Map<String, dynamic> j) => CoDoc(
    version: (j['version'] as num?)?.toInt() ?? 0,
    changed: (j['changed'] as bool?) ?? true,
    doc: j['doc'] is Map ? Map<String, Object?>.from(j['doc'] as Map) : null,
    editingNow: _list(j['editingNow']).map(FliqUser.fromJson).toList(),
    merged: (j['merged'] as bool?) ?? false,
  );
  final int version;
  final bool changed;
  final Map<String, Object?>? doc;
  final List<FliqUser> editingNow;
  final bool merged;
}

/// Settles conflicts one by one: [picks] maps a conflict's path to true
/// for "keep mine", false for "keep theirs" (the server's merge rules).
Map<String, Object?> settleConflicts(
  Map<String, Object?> merged,
  List<CoConflict> conflicts,
  Map<String, bool> picks,
) {
  final doc = _deepCopy(merged) as Map<String, Object?>;
  for (final c in conflicts) {
    final value = (picks[c.path] ?? false) ? c.mine : c.theirs;
    final parts = c.path.split('/');
    final key = parts.first;
    if (parts.length == 1) {
      if (value == null) {
        doc.remove(key);
      } else {
        doc[key] = _deepCopy(value);
      }
      continue;
    }
    final id = parts[1];
    final list = [...((doc[key] as List?) ?? const [])];
    final at = list.indexWhere((e) => e is Map && e['id'] == id);
    if (value == null) {
      if (at >= 0) list.removeAt(at);
    } else if (at >= 0) {
      list[at] = _deepCopy(value);
    } else {
      list.add(_deepCopy(value));
    }
    doc[key] = list;
  }
  return doc;
}

Object? _deepCopy(Object? v) {
  if (v is Map) {
    return <String, Object?>{
      for (final e in v.entries) '${e.key}': _deepCopy(e.value),
    };
  }
  if (v is List) return [for (final x in v) _deepCopy(x)];
  return v;
}
