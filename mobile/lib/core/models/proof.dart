import '../auth/fliq_user.dart';

// FLIQ PROOF: credentials the person controls (/api/proof). No scores: each
// credential is one fact that anyone with its code can check.

FliqUser? _user(Object? j) =>
    j is Map ? FliqUser.fromJson(j.cast<String, dynamic>()) : null;
DateTime? _date(Object? s) => s is String ? DateTime.tryParse(s) : null;

const proofVisibility = ['private', 'followers', 'public'];
const proofVisibilityLabel = {
  'private': 'Only me',
  'followers': 'Followers',
  'public': 'Everyone',
};
const proofKindLabel = {
  'skill': 'Skill',
  'project': 'Project',
  'achievement': 'Achievement',
};
const proofIssuerLabel = {
  'peer': 'Vouched for by people you worked with',
  'system': 'Given by FLIQ from your activity',
  'team': 'Given by the FLIQ team',
};

class ProofVouch {
  const ProofVouch({required this.user, required this.relation, this.note});
  factory ProofVouch.fromJson(Map<String, dynamic> j) => ProofVouch(
    user: _user(j['user'])!,
    relation: (j['relation'] as String?) ?? '',
    note: j['note'] as String?,
  );
  final FliqUser user;
  final String relation;
  final String? note;
}

class ProofAsk {
  const ProofAsk({this.user, required this.status});
  factory ProofAsk.fromJson(Map<String, dynamic> j) =>
      ProofAsk(user: _user(j['user']), status: (j['status'] as String?) ?? '');
  final FliqUser? user;
  final String status; // waiting | vouched | declined
}

class Credential {
  const Credential({
    required this.id,
    required this.kind,
    required this.title,
    this.detail,
    required this.issuer,
    required this.code,
    required this.status,
    required this.statusText,
    this.issuedAt,
    this.expiresAt,
    this.vouchedBy = const [],
    this.visibility,
    this.revokedReason,
    this.vouchesNeeded = 0,
    this.asked = const [],
    this.claims = const {},
  });

  factory Credential.fromJson(Map<String, dynamic> j) => Credential(
    id: j['id'] as String,
    kind: (j['kind'] as String?) ?? 'skill',
    title: (j['title'] as String?) ?? '',
    detail: j['detail'] as String?,
    issuer: (j['issuer'] as String?) ?? '',
    code: (j['code'] as String?) ?? '',
    status: (j['status'] as String?) ?? 'pending',
    statusText: (j['statusText'] as String?) ?? '',
    issuedAt: _date(j['issuedAt']),
    expiresAt: _date(j['expiresAt']),
    vouchedBy: ((j['vouchedBy'] as List?) ?? const [])
        .map((v) => ProofVouch.fromJson((v as Map).cast<String, dynamic>()))
        .toList(),
    visibility: j['visibility'] as String?,
    revokedReason: j['revokedReason'] as String?,
    vouchesNeeded: (j['vouchesNeeded'] as num?)?.toInt() ?? 0,
    asked: ((j['asked'] as List?) ?? const [])
        .map((v) => ProofAsk.fromJson((v as Map).cast<String, dynamic>()))
        .toList(),
    claims: ((j['claims'] as Map?) ?? const {}).cast<String, dynamic>(),
  );

  final String id;
  final String kind;
  final String title;
  final String? detail;
  final String issuer;
  final String code;
  final String
  status; // active | pending | flagged | revoked | expired | tampered
  final String statusText;
  final DateTime? issuedAt;
  final DateTime? expiresAt;
  final List<ProofVouch> vouchedBy;
  final String? visibility;
  final String? revokedReason;
  final int vouchesNeeded;
  final List<ProofAsk> asked;
  final Map<String, dynamic> claims;

  bool get isActive => status == 'active';
  bool get isSkill => kind == 'skill';
  String? get videoId => claims['videoId'] as String?;

  Credential withVisibility(String v) => Credential(
    id: id,
    kind: kind,
    title: title,
    detail: detail,
    issuer: issuer,
    code: code,
    status: status,
    statusText: statusText,
    issuedAt: issuedAt,
    expiresAt: expiresAt,
    vouchedBy: vouchedBy,
    visibility: v,
    revokedReason: revokedReason,
    vouchesNeeded: vouchesNeeded,
    asked: asked,
    claims: claims,
  );
}

class Collaborator {
  const Collaborator({
    required this.user,
    required this.relations,
    required this.projects,
    required this.credits,
  });
  factory Collaborator.fromJson(Map<String, dynamic> j) => Collaborator(
    user: _user(j['user'])!,
    relations: ((j['relations'] as List?) ?? const []).cast<String>(),
    projects: (j['projects'] as num?)?.toInt() ?? 0,
    credits: (j['credits'] as num?)?.toInt() ?? 0,
  );
  final FliqUser user;
  final List<String> relations;
  final int projects;
  final int credits;

  String get summary => [
    if (projects > 0) '$projects shared project${projects == 1 ? '' : 's'}',
    if (credits > 0) '$credits credit${credits == 1 ? '' : 's'}',
  ].join(' · ');
}

class ProofShareLink {
  const ProofShareLink({
    required this.id,
    required this.token,
    this.label,
    required this.credentialIds,
    required this.includeCollabs,
    this.expiresAt,
    required this.expired,
    required this.views,
  });
  factory ProofShareLink.fromJson(Map<String, dynamic> j) => ProofShareLink(
    id: j['id'] as String,
    token: j['token'] as String,
    label: j['label'] as String?,
    credentialIds: ((j['credentialIds'] as List?) ?? const []).cast<String>(),
    includeCollabs: (j['includeCollabs'] as bool?) ?? false,
    expiresAt: _date(j['expiresAt']),
    expired: (j['expired'] as bool?) ?? false,
    views: (j['views'] as num?)?.toInt() ?? 0,
  );
  final String id;
  final String token;
  final String? label;
  final List<String> credentialIds;
  final bool includeCollabs;
  final DateTime? expiresAt;
  final bool expired;
  final int views;
}

class VouchRequest {
  const VouchRequest({
    required this.credentialId,
    required this.title,
    this.detail,
    required this.holder,
  });
  factory VouchRequest.fromJson(Map<String, dynamic> j) => VouchRequest(
    credentialId: j['credentialId'] as String,
    title: (j['title'] as String?) ?? '',
    detail: j['detail'] as String?,
    holder: _user(j['holder'])!,
  );
  final String credentialId;
  final String title;
  final String? detail;
  final FliqUser holder;
}

class ProofSettings {
  const ProofSettings({
    this.showOnProfile = true,
    this.collabVisibility = 'private',
  });
  factory ProofSettings.fromJson(Map<String, dynamic> j) => ProofSettings(
    showOnProfile: (j['showOnProfile'] as bool?) ?? true,
    collabVisibility: (j['collabVisibility'] as String?) ?? 'private',
  );
  final bool showOnProfile;
  final String collabVisibility;
}

class ProofOverview {
  const ProofOverview({
    required this.credentials,
    required this.collaborators,
    required this.settings,
    required this.shares,
    required this.askedOfMe,
    this.vouchesNeeded = 2,
    this.minVoucherAgeDays = 7,
  });
  factory ProofOverview.fromJson(Map<String, dynamic> j) {
    List<T> list<T>(String k, T Function(Map<String, dynamic>) f) =>
        ((j[k] as List?) ?? const [])
            .map((e) => f((e as Map).cast<String, dynamic>()))
            .toList();
    final rules = ((j['rules'] as Map?) ?? const {}).cast<String, dynamic>();
    return ProofOverview(
      credentials: list('credentials', Credential.fromJson),
      collaborators: list('collaborators', Collaborator.fromJson),
      settings: ProofSettings.fromJson(
        ((j['settings'] as Map?) ?? const {}).cast<String, dynamic>(),
      ),
      shares: list('shares', ProofShareLink.fromJson),
      askedOfMe: list('askedOfMe', VouchRequest.fromJson),
      vouchesNeeded: (rules['vouchesNeeded'] as num?)?.toInt() ?? 2,
      minVoucherAgeDays: (rules['minVoucherAgeDays'] as num?)?.toInt() ?? 7,
    );
  }
  final List<Credential> credentials;
  final List<Collaborator> collaborators;
  final ProofSettings settings;
  final List<ProofShareLink> shares;
  final List<VouchRequest> askedOfMe;
  final int vouchesNeeded;
  final int minVoucherAgeDays;
}

/// What another person can see on someone's profile.
class ProfileProof {
  const ProfileProof({required this.credentials, this.collaborators});
  factory ProfileProof.fromJson(Map<String, dynamic> j) => ProfileProof(
    credentials: ((j['credentials'] as List?) ?? const [])
        .map((e) => Credential.fromJson((e as Map).cast<String, dynamic>()))
        .toList(),
    collaborators: (j['collaborators'] as List?)
        ?.map((e) => Collaborator.fromJson((e as Map).cast<String, dynamic>()))
        .toList(),
  );
  final List<Credential> credentials;
  final List<Collaborator>? collaborators;
}
