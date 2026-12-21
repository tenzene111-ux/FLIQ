import '../auth/fliq_user.dart';

/// FLIQ PORTALS: a doorway to one FLIQ experience, as the server lets this
/// person see it.

/// What a portal leads to.
class PortalTarget {
  const PortalTarget({
    required this.kind,
    required this.id,
    required this.title,
    required this.subtitle,
    this.imageUrl,
    this.owner,
    this.status,
    this.startsAt,
    this.open = const {},
  });

  factory PortalTarget.fromJson(Map<String, dynamic> j) => PortalTarget(
    kind: (j['kind'] as String?) ?? '',
    id: (j['id'] as String?) ?? '',
    title: (j['title'] as String?) ?? '',
    subtitle: (j['subtitle'] as String?) ?? '',
    imageUrl: j['imageUrl'] as String?,
    owner: j['owner'] is Map
        ? FliqUser.fromJson((j['owner'] as Map).cast<String, dynamic>())
        : null,
    status: j['status'] as String?,
    startsAt: DateTime.tryParse((j['startsAt'] as String?) ?? '')?.toLocal(),
    open: j['open'] is Map
        ? (j['open'] as Map).cast<String, dynamic>()
        : const {},
  );

  final String kind;
  final String id;
  final String title;
  final String subtitle;
  final String? imageUrl;
  final FliqUser? owner;
  final String? status;
  final DateTime? startsAt;

  /// What the app needs to open it (videoId, username, conversationId,
  /// room, capsuleId...).
  final Map<String, dynamic> open;
}

/// A portal card: what it is, and whether this person can go through.
class PortalCardData {
  const PortalCardData({
    required this.code,
    required this.kind,
    required this.title,
    required this.url,
    required this.canOpen,
    this.note,
    this.owner,
    this.action,
    this.reason,
    this.need,
    this.target,
    this.fallbackUsername,
    this.fallbackTitle,
  });

  factory PortalCardData.fromJson(Map<String, dynamic> j) {
    final can = (j['can'] as Map?)?.cast<String, dynamic>() ?? const {};
    final fb = (j['fallback'] as Map?)?.cast<String, dynamic>();
    return PortalCardData(
      code: (j['code'] as String?) ?? '',
      kind: (j['kind'] as String?) ?? '',
      title: (j['title'] as String?) ?? '',
      note: j['note'] as String?,
      url: (j['url'] as String?) ?? '',
      owner: j['owner'] is Map
          ? FliqUser.fromJson((j['owner'] as Map).cast<String, dynamic>())
          : null,
      canOpen: can['ok'] == true,
      action: can['action'] as String?,
      reason: can['reason'] as String?,
      need: can['need'] as String?,
      target: j['target'] is Map
          ? PortalTarget.fromJson((j['target'] as Map).cast<String, dynamic>())
          : null,
      fallbackUsername: fb?['username'] as String?,
      fallbackTitle: fb?['title'] as String?,
    );
  }

  final String code;
  final String kind;
  final String title;
  final String? note;
  final String url;
  final FliqUser? owner;
  final bool canOpen;

  /// open | join | wait
  final String? action;
  final String? reason;

  /// sign_in | follow
  final String? need;
  final PortalTarget? target;

  /// When it can't open (a LIVE that ended...), the creator's profile.
  final String? fallbackUsername;
  final String? fallbackTitle;
}

/// Where a portal sits in a journey.
class JourneyPlace {
  const JourneyPlace({
    required this.code,
    required this.title,
    required this.step,
    required this.total,
    this.prevCode,
    this.prevTitle,
    this.nextCode,
    this.nextTitle,
  });

  static JourneyPlace? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final j = raw.cast<String, dynamic>();
    final prev = (j['prev'] as Map?)?.cast<String, dynamic>();
    final next = (j['next'] as Map?)?.cast<String, dynamic>();
    return JourneyPlace(
      code: (j['code'] as String?) ?? '',
      title: (j['title'] as String?) ?? '',
      step: (j['step'] as num?)?.toInt() ?? 0,
      total: (j['total'] as num?)?.toInt() ?? 0,
      prevCode: prev?['code'] as String?,
      prevTitle: prev?['title'] as String?,
      nextCode: next?['code'] as String?,
      nextTitle: next?['title'] as String?,
    );
  }

  final String code;
  final String title;
  final int step;
  final int total;
  final String? prevCode;
  final String? prevTitle;
  final String? nextCode;
  final String? nextTitle;
}

/// GET /portals/p/:code
class PortalView {
  const PortalView({required this.portal, this.journey, this.mine = false});
  final PortalCardData portal;
  final JourneyPlace? journey;
  final bool mine;
}

/// POST /portals/p/:code/open
class PortalOpened {
  const PortalOpened({required this.action, this.target, this.journey});
  final String action;
  final PortalTarget? target;
  final JourneyPlace? journey;
}

/// One of my portals, with its settings.
class MyPortal {
  const MyPortal({
    required this.id,
    required this.code,
    required this.kind,
    required this.targetId,
    required this.title,
    required this.access,
    required this.link,
    required this.enabled,
    required this.opens,
    this.note,
    this.invited = const [],
    this.onVideoId,
    this.onProfile = false,
    this.target,
    this.problem,
  });

  factory MyPortal.fromJson(Map<String, dynamic> j) => MyPortal(
    id: j['id'] as String,
    code: (j['code'] as String?) ?? '',
    kind: (j['kind'] as String?) ?? '',
    targetId: (j['targetId'] as String?) ?? '',
    title: (j['title'] as String?) ?? '',
    note: j['note'] as String?,
    access: (j['access'] as String?) ?? 'everyone',
    invited: ((j['invited'] as List?) ?? const []).cast<String>(),
    link: (j['link'] as String?) ?? '',
    enabled: j['enabled'] != false,
    onVideoId: j['onVideoId'] as String?,
    onProfile: j['onProfile'] == true,
    opens: (j['opens'] as num?)?.toInt() ?? 0,
    target: j['target'] is Map
        ? PortalTarget.fromJson((j['target'] as Map).cast<String, dynamic>())
        : null,
    problem: j['problem'] as String?,
  );

  final String id;
  final String code;
  final String kind;
  final String targetId;
  final String title;
  final String? note;
  final String access;
  final List<String> invited;
  final String link;
  final bool enabled;
  final String? onVideoId;
  final bool onProfile;
  final int opens;
  final PortalTarget? target;

  /// Why it doesn't open right now (the LIVE ended...).
  final String? problem;
}

class MyJourneyStep {
  const MyJourneyStep({required this.portalId, this.label});
  final String portalId;
  final String? label;
}

class MyJourney {
  const MyJourney({
    required this.id,
    required this.code,
    required this.title,
    required this.access,
    required this.link,
    required this.enabled,
    required this.steps,
    this.description,
    this.invited = const [],
    this.onProfile = false,
    this.starts = 0,
    this.finishes = 0,
  });

  factory MyJourney.fromJson(Map<String, dynamic> j) => MyJourney(
    id: j['id'] as String,
    code: (j['code'] as String?) ?? '',
    title: (j['title'] as String?) ?? '',
    description: j['description'] as String?,
    access: (j['access'] as String?) ?? 'everyone',
    invited: ((j['invited'] as List?) ?? const []).cast<String>(),
    link: (j['link'] as String?) ?? '',
    enabled: j['enabled'] != false,
    onProfile: j['onProfile'] == true,
    starts: (j['starts'] as num?)?.toInt() ?? 0,
    finishes: (j['finishes'] as num?)?.toInt() ?? 0,
    steps: [
      for (final s in (j['steps'] as List?) ?? const [])
        if (s is Map)
          MyJourneyStep(
            portalId: s['portalId'] as String,
            label: s['label'] as String?,
          ),
    ],
  );

  final String id;
  final String code;
  final String title;
  final String? description;
  final String access;
  final List<String> invited;
  final String link;
  final bool enabled;
  final bool onProfile;
  final int starts;
  final int finishes;
  final List<MyJourneyStep> steps;
}

class ComingKind {
  const ComingKind(this.kind, this.label, this.arrivesWith);
  final String kind;
  final String label;
  final String arrivesWith;
}

/// GET /portals
class MyPortals {
  const MyPortals({
    required this.portals,
    required this.journeys,
    this.coming = const [],
  });

  factory MyPortals.fromJson(Map<String, dynamic> j) => MyPortals(
    portals: [
      for (final p in (j['portals'] as List?) ?? const [])
        if (p is Map) MyPortal.fromJson(p.cast()),
    ],
    journeys: [
      for (final p in (j['journeys'] as List?) ?? const [])
        if (p is Map) MyJourney.fromJson(p.cast()),
    ],
    coming: [
      for (final c in (j['coming'] as List?) ?? const [])
        if (c is Map)
          ComingKind(
            (c['kind'] as String?) ?? '',
            (c['label'] as String?) ?? '',
            (c['arrivesWith'] as String?) ?? '',
          ),
    ],
  );

  final List<MyPortal> portals;
  final List<MyJourney> journeys;
  final List<ComingKind> coming;
}

/// A journey as someone following it sees it.
class JourneyView {
  const JourneyView({
    required this.code,
    required this.title,
    required this.url,
    required this.steps,
    this.description,
    this.owner,
    this.progressStep,
    this.done = false,
    this.mine = false,
  });

  factory JourneyView.fromJson(Map<String, dynamic> body) {
    final j = (body['journey'] as Map).cast<String, dynamic>();
    final progress = (j['progress'] as Map?)?.cast<String, dynamic>();
    return JourneyView(
      code: (j['code'] as String?) ?? '',
      title: (j['title'] as String?) ?? '',
      description: j['description'] as String?,
      url: (j['url'] as String?) ?? '',
      owner: j['owner'] is Map
          ? FliqUser.fromJson((j['owner'] as Map).cast<String, dynamic>())
          : null,
      steps: [
        for (final s in (j['steps'] as List?) ?? const [])
          if (s is Map)
            (
              label: s['label'] as String?,
              portal: PortalCardData.fromJson(
                (s['portal'] as Map).cast<String, dynamic>(),
              ),
            ),
      ],
      progressStep: (progress?['step'] as num?)?.toInt(),
      done: progress?['done'] == true,
      mine: body['mine'] == true,
    );
  }

  final String code;
  final String title;
  final String? description;
  final String url;
  final FliqUser? owner;
  final List<({String? label, PortalCardData portal})> steps;
  final int? progressStep;
  final bool done;
  final bool mine;
}

/// A journey shown on a profile.
class JourneyBrief {
  const JourneyBrief({
    required this.code,
    required this.title,
    required this.steps,
    this.description,
  });
  final String code;
  final String title;
  final String? description;
  final int steps;
}

/// Something I went through.
class PortalVisitItem {
  const PortalVisitItem({required this.at, required this.portal});
  final DateTime at;
  final PortalCardData portal;
}
