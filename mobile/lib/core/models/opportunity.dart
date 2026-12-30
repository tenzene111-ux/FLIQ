import '../auth/fliq_user.dart';

/// FLIQ OPPORTUNITY: brand deals, creative projects and services, with
/// contracts paid milestone by milestone through coin escrow.

FliqUser? _user(Object? j) =>
    j is Map ? FliqUser.fromJson(j.cast<String, dynamic>()) : null;
DateTime? _time(Object? j) =>
    j is String ? DateTime.tryParse(j)?.toLocal() : null;
int _int(Object? j) => (j as num?)?.toInt() ?? 0;
List<Map<String, dynamic>> _list(Object? j) => j is List
    ? j.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList()
    : const [];
List<String> _strings(Object? j) =>
    j is List ? j.whereType<String>().toList() : const [];

const opportunityKinds = {
  'brand': 'Brand deal',
  'project': 'Creative project',
  'service': 'Service',
};

const opportunityCategories = [
  'Video editing',
  'Content creation',
  'Music',
  'Dance',
  'Photography',
  'Design',
  'Voice-over',
  'Writing',
  'Comedy',
  'Fashion & beauty',
  'Gaming',
  'Education',
  'Other',
];

class Listing {
  const Listing({
    required this.code,
    required this.kind,
    required this.kindLabel,
    required this.title,
    required this.description,
    required this.category,
    required this.skills,
    required this.budgetCoins,
    required this.remote,
    required this.status,
    required this.mine,
    required this.link,
    this.deadline,
    this.location,
    this.maxApplicants,
    this.holdReason,
    this.applications,
    this.views,
    this.owner,
    this.why = const [],
    this.myApplicationId,
    this.myApplicationStatus,
  });

  factory Listing.fromJson(Map<String, dynamic> j) {
    final app = j['myApplication'] is Map
        ? (j['myApplication'] as Map).cast<String, dynamic>()
        : null;
    final kind = (j['kind'] as String?) ?? 'brand';
    return Listing(
      code: (j['code'] as String?) ?? '',
      kind: kind,
      kindLabel: (j['kindLabel'] as String?) ?? opportunityKinds[kind] ?? '',
      title: (j['title'] as String?) ?? '',
      description: (j['description'] as String?) ?? '',
      category: (j['category'] as String?) ?? 'Other',
      skills: _strings(j['skills']),
      budgetCoins: _int(j['budgetCoins']),
      deadline: _time(j['deadline']),
      remote: j['remote'] != false,
      location: j['location'] as String?,
      maxApplicants: (j['maxApplicants'] as num?)?.toInt(),
      status: (j['status'] as String?) ?? 'open',
      holdReason: j['holdReason'] as String?,
      applications: (j['applications'] as num?)?.toInt(),
      views: (j['views'] as num?)?.toInt(),
      owner: _user(j['owner']),
      mine: j['mine'] == true,
      link: (j['link'] as String?) ?? '',
      why: _strings(j['why']),
      myApplicationId: app?['id'] as String?,
      myApplicationStatus: app?['status'] as String?,
    );
  }

  final String code;
  final String kind;
  final String kindLabel;
  final String title;
  final String description;
  final String category;
  final List<String> skills;
  final int budgetCoins;
  final DateTime? deadline;
  final bool remote;
  final String? location;
  final int? maxApplicants;
  final String status;
  final String? holdReason;
  final int? applications;
  final int? views;
  final FliqUser? owner;
  final bool mine;
  final String link;
  final List<String> why;
  final String? myApplicationId;
  final String? myApplicationStatus;

  bool get isService => kind == 'service';
}

class Application {
  const Application({
    required this.id,
    required this.status,
    required this.message,
    required this.proposedCoins,
    required this.plan,
    this.warning,
    this.applicant,
    this.verifiedSkills = const [],
    this.contractCode,
    this.contractStatus,
  });

  factory Application.fromJson(Map<String, dynamic> j) {
    final c = j['contract'] is Map
        ? (j['contract'] as Map).cast<String, dynamic>()
        : null;
    return Application(
      id: (j['id'] as String?) ?? '',
      status: (j['status'] as String?) ?? 'pending',
      message: (j['message'] as String?) ?? '',
      proposedCoins: _int(j['proposedCoins']),
      plan: _list(j['plan'])
          .map(
            (p) =>
                (title: (p['title'] as String?) ?? '', coins: _int(p['coins'])),
          )
          .toList(),
      warning: j['warning'] as String?,
      applicant: _user(j['applicant']),
      verifiedSkills: _strings(j['verifiedSkills']),
      contractCode: c?['code'] as String?,
      contractStatus: c?['status'] as String?,
    );
  }

  final String id;
  final String status;
  final String message;
  final int proposedCoins;
  final List<({String title, int coins})> plan;
  final String? warning;
  final FliqUser? applicant;
  final List<String> verifiedSkills;
  final String? contractCode;
  final String? contractStatus;
}

class CreatorMatch {
  const CreatorMatch({
    required this.user,
    required this.why,
    required this.skills,
    required this.verifiedSkills,
    required this.applied,
    this.headline,
  });

  factory CreatorMatch.fromJson(Map<String, dynamic> j) => CreatorMatch(
    user: _user(j['user'])!,
    headline: j['headline'] as String?,
    why: _strings(j['why']),
    skills: _strings(j['skills']),
    verifiedSkills: _strings(j['verifiedSkills']),
    applied: j['applied'] == true,
  );

  final FliqUser user;
  final String? headline;
  final List<String> why;
  final List<String> skills;
  final List<String> verifiedSkills;
  final bool applied;
}

class MarketProfile {
  const MarketProfile({
    required this.openToWork,
    required this.skills,
    required this.verifiedSkills,
    required this.commissionPct,
    this.headline,
    this.rateNote,
  });

  factory MarketProfile.fromJson(Map<String, dynamic> j) {
    final p = (j['profile'] as Map?)?.cast<String, dynamic>() ?? const {};
    return MarketProfile(
      openToWork: p['openToWork'] == true,
      headline: p['headline'] as String?,
      skills: _strings(p['skills']),
      rateNote: p['rateNote'] as String?,
      verifiedSkills: _strings(j['verifiedSkills']),
      commissionPct: _int(j['commissionPct']),
    );
  }

  final bool openToWork;
  final String? headline;
  final List<String> skills;
  final String? rateNote;
  final List<String> verifiedSkills;
  final int commissionPct;
}

class Milestone {
  const Milestone({
    required this.id,
    required this.title,
    required this.coins,
    required this.creatorGets,
    required this.status,
    required this.actions,
    required this.paidDiamonds,
    required this.commissionCoins,
    required this.refundedCoins,
    this.description,
    this.dueAt,
    this.submissionNote,
    this.submissionLink,
    this.changesNote,
    this.autoReleaseAt,
  });

  factory Milestone.fromJson(Map<String, dynamic> j) => Milestone(
    id: (j['id'] as String?) ?? '',
    title: (j['title'] as String?) ?? '',
    description: j['description'] as String?,
    coins: _int(j['coins']),
    creatorGets: _int(j['creatorGets']),
    dueAt: _time(j['dueAt']),
    status: (j['status'] as String?) ?? 'pending',
    submissionNote: j['submissionNote'] as String?,
    submissionLink: j['submissionLink'] as String?,
    changesNote: j['changesNote'] as String?,
    autoReleaseAt: _time(j['autoReleaseAt']),
    paidDiamonds: _int(j['paidDiamonds']),
    commissionCoins: _int(j['commissionCoins']),
    refundedCoins: _int(j['refundedCoins']),
    actions: _strings(j['actions']),
  );

  final String id;
  final String title;
  final String? description;
  final int coins;
  final int creatorGets;
  final DateTime? dueAt;
  final String status;
  final String? submissionNote;
  final String? submissionLink;
  final String? changesNote;
  final DateTime? autoReleaseAt;
  final int paidDiamonds;
  final int commissionCoins;
  final int refundedCoins;
  final List<String> actions;
}

class Dispute {
  const Dispute({
    required this.id,
    required this.openedBy,
    required this.reason,
    required this.details,
    required this.status,
    this.milestoneId,
    this.resolution,
    this.note,
  });

  factory Dispute.fromJson(Map<String, dynamic> j) => Dispute(
    id: (j['id'] as String?) ?? '',
    milestoneId: j['milestoneId'] as String?,
    openedBy: (j['openedBy'] as String?) ?? '',
    reason: (j['reason'] as String?) ?? '',
    details: (j['details'] as String?) ?? '',
    status: (j['status'] as String?) ?? 'open',
    resolution: j['resolution'] as String?,
    note: j['note'] as String?,
  );

  final String id;
  final String? milestoneId;
  final String openedBy;
  final String reason;
  final String details;
  final String status;
  final String? resolution;
  final String? note;
}

class ContractStep {
  const ContractStep({required this.kind, required this.by, this.at});
  factory ContractStep.fromJson(Map<String, dynamic> j) => ContractStep(
    kind: (j['kind'] as String?) ?? '',
    by: (j['by'] as String?) ?? '',
    at: _time(j['at']),
  );
  final String kind;
  final String by;
  final DateTime? at;
}

class Contract {
  const Contract({
    required this.code,
    required this.title,
    required this.terms,
    required this.status,
    required this.commissionPct,
    required this.totalCoins,
    required this.creatorGets,
    required this.me,
    required this.proposedBy,
    required this.canAnswerOffer,
    required this.milestones,
    required this.disputes,
    required this.history,
    this.client,
    this.creator,
    this.conversationId,
    this.listingCode,
    this.listingTitle,
  });

  factory Contract.fromJson(Map<String, dynamic> j) {
    final l = j['listing'] is Map
        ? (j['listing'] as Map).cast<String, dynamic>()
        : null;
    return Contract(
      code: (j['code'] as String?) ?? '',
      title: (j['title'] as String?) ?? '',
      terms: (j['terms'] as String?) ?? '',
      status: (j['status'] as String?) ?? 'offered',
      commissionPct: _int(j['commissionPct']),
      totalCoins: _int(j['totalCoins']),
      creatorGets: _int(j['creatorGets']),
      client: _user(j['client']),
      creator: _user(j['creator']),
      me: (j['me'] as String?) ?? '',
      proposedBy: (j['proposedBy'] as String?) ?? '',
      canAnswerOffer: j['canAnswerOffer'] == true,
      conversationId: j['conversationId'] as String?,
      listingCode: l?['code'] as String?,
      listingTitle: l?['title'] as String?,
      milestones: _list(j['milestones']).map(Milestone.fromJson).toList(),
      disputes: _list(j['disputes']).map(Dispute.fromJson).toList(),
      history: _list(j['history']).map(ContractStep.fromJson).toList(),
    );
  }

  final String code;
  final String title;
  final String terms;
  final String status;
  final int commissionPct;
  final int totalCoins;
  final int creatorGets;
  final FliqUser? client;
  final FliqUser? creator;
  final String me;
  final String proposedBy;
  final bool canAnswerOffer;
  final String? conversationId;
  final String? listingCode;
  final String? listingTitle;
  final List<Milestone> milestones;
  final List<Dispute> disputes;
  final List<ContractStep> history;

  FliqUser? get other => me == 'client' ? creator : client;
}

class DealSummary {
  const DealSummary(this.j);
  final Map<String, dynamic> j;
  int get earnedDiamonds => _int(j['earnedDiamonds']);
  int get commissionPaid => _int(j['commissionPaid']);
  int get heldForMe => _int(j['heldForMe']);
  int get spentCoins => _int(j['spentCoins']);
  int get heldFromMe => _int(j['heldFromMe']);
  int get refundedToMe => _int(j['refundedToMe']);
}

class DealCard {
  const DealCard({
    required this.code,
    required this.title,
    required this.status,
    required this.me,
    required this.totalCoins,
    required this.milestones,
    required this.done,
    required this.waitingOnMe,
    this.other,
  });

  factory DealCard.fromJson(Map<String, dynamic> j) => DealCard(
    code: (j['code'] as String?) ?? '',
    title: (j['title'] as String?) ?? '',
    status: (j['status'] as String?) ?? '',
    me: (j['me'] as String?) ?? '',
    other: _user(j['other']),
    totalCoins: _int(j['totalCoins']),
    milestones: _int(j['milestones']),
    done: _int(j['done']),
    waitingOnMe: j['waitingOnMe'] == true,
  );

  final String code;
  final String title;
  final String status;
  final String me;
  final FliqUser? other;
  final int totalCoins;
  final int milestones;
  final int done;
  final bool waitingOnMe;
}

class Deals {
  const Deals({
    required this.contracts,
    required this.summary,
    required this.commissionPct,
  });
  factory Deals.fromJson(Map<String, dynamic> j) => Deals(
    contracts: _list(j['contracts']).map(DealCard.fromJson).toList(),
    summary: DealSummary((j['summary'] as Map?)?.cast() ?? const {}),
    commissionPct: _int(j['commissionPct']),
  );
  final List<DealCard> contracts;
  final DealSummary summary;
  final int commissionPct;
}

String contractStatusLabel(String s) => switch (s) {
  'offered' => 'Offer sent',
  'active' => 'In progress',
  'completed' => 'Completed',
  'cancelled' => 'Cancelled',
  'declined' => 'Declined',
  'disputed' => 'In dispute',
  _ => s,
};

String milestoneStatusLabel(String s) => switch (s) {
  'pending' => 'Not funded yet',
  'funded' => 'Funded · coins held by FLIQ',
  'submitted' => 'Delivered · waiting for approval',
  'disputed' => 'In dispute · coins held',
  'released' => 'Paid',
  'refunded' => 'Refunded',
  'split' => 'Split by the FLIQ team',
  _ => s,
};
