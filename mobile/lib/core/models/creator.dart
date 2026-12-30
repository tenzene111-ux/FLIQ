/// Creator tools: wallet history, earnings and analytics.
library;

class WalletEntry {
  WalletEntry({
    required this.id,
    required this.kind,
    required this.title,
    required this.coins,
    required this.diamonds,
    required this.incoming,
    required this.createdAt,
  });

  /// One row of GET /api/wallet/transactions: a gift sent or received, or a
  /// coin purchase.
  factory WalletEntry.fromJson(Map<String, dynamic> j) {
    final kind = j['kind'] as String? ?? 'gift';
    final coins = (j['coinAmount'] as num?)?.toInt() ?? 0;
    final createdAt =
        DateTime.tryParse(j['createdAt'] as String? ?? '') ?? DateTime.now();
    if (kind == 'purchase') {
      return WalletEntry(
        id: j['id'] as String,
        kind: kind,
        title: 'Bought ${j['packageName'] ?? 'coins'}',
        coins: coins,
        diamonds: 0,
        incoming: true,
        createdAt: createdAt,
      );
    }
    final received = j['direction'] == 'received';
    final gift = (j['gift'] as Map?)?.cast<String, dynamic>() ?? const {};
    final other = (j['otherUser'] as Map?)?['username'] as String?;
    final qty = (j['quantity'] as num?)?.toInt() ?? 1;
    final what =
        '${gift['emoji'] ?? '🎁'} ${gift['name'] ?? 'Gift'}'
        '${qty > 1 ? ' ×$qty' : ''}';
    final who = other == null ? '' : ' ${received ? 'from' : 'to'} @$other';
    return WalletEntry(
      id: j['id'] as String,
      kind: kind,
      title: '$what$who',
      coins: coins,
      diamonds: (j['diamondAmount'] as num?)?.toInt() ?? 0,
      incoming: received,
      createdAt: createdAt,
    );
  }

  final String id;
  final String kind;
  final String title;
  final int coins;
  final int diamonds;

  /// True when this added to the balance (a purchase or a gift received).
  final bool incoming;
  final DateTime createdAt;
}

class EligibilityCheck {
  EligibilityCheck(this.label, this.have, this.need, this.met);
  final String label;
  final int have;
  final int need;
  final bool met;
}

class CreatorEarnings {
  CreatorEarnings({
    required this.joined,
    required this.eligible,
    required this.checks,
    required this.sharePercent,
    required this.cashableCents,
    required this.cashableDiamonds,
    required this.last30DaysDiamonds,
    required this.lifetimeCents,
    required this.payoutsAvailable,
    required this.payoutsEnabled,
    required this.minPayoutCents,
    this.bankFeeCents = 0,
    this.taxCents = 0,
    this.netCents = 0,
  });

  /// GET /api/creator/monetization.
  factory CreatorEarnings.fromJson(Map<String, dynamic> j) {
    final elig =
        (j['eligibility'] as Map?)?.cast<String, dynamic>() ?? const {};
    final earn = (j['earnings'] as Map?)?.cast<String, dynamic>() ?? const {};
    final pay = (j['payouts'] as Map?)?.cast<String, dynamic>() ?? const {};
    int n(Object? v) => (v as num?)?.toInt() ?? 0;
    return CreatorEarnings(
      joined: j['joined'] == true,
      eligible: elig['eligible'] == true,
      checks: ((elig['checks'] as List?) ?? const [])
          .map((c) => (c as Map).cast<String, dynamic>())
          .map(
            (c) => EligibilityCheck(
              c['label'] as String? ?? '',
              n(c['have']),
              n(c['need']),
              c['met'] == true,
            ),
          )
          .toList(),
      sharePercent: n(j['creatorSharePercent']),
      cashableCents: n(earn['cashableCents']),
      cashableDiamonds: n(earn['cashableDiamonds']),
      last30DaysDiamonds: n(earn['last30DaysDiamonds']),
      lifetimeCents: n(earn['lifetimeCents']),
      payoutsAvailable: pay['available'] == true,
      payoutsEnabled: pay['enabled'] == true,
      minPayoutCents: n(pay['minCents']),
      bankFeeCents: n((pay['breakdown'] as Map?)?['bankFeeCents']),
      taxCents: n((pay['breakdown'] as Map?)?['taxCents']),
      netCents: n((pay['breakdown'] as Map?)?['netCents']),
    );
  }

  final bool joined;
  final bool eligible;
  final List<EligibilityCheck> checks;
  final int sharePercent;
  final int cashableCents;
  final int cashableDiamonds;
  final int last30DaysDiamonds;
  final int lifetimeCents;
  final bool payoutsAvailable;
  final bool payoutsEnabled;
  final int minPayoutCents;

  /// What a cash-out now would lose to the bank and tax, and what is left.
  final int bankFeeCents;
  final int taxCents;
  final int netCents;
}

class DayPoint {
  DayPoint(this.date, this.value);
  final String date;
  final int value;
}

class AnalyticsOverview {
  AnalyticsOverview({
    required this.views,
    required this.followers,
    required this.likes,
    required this.comments,
    required this.shares,
    required this.viewsByDay,
    required this.followersByDay,
  });

  /// GET /api/analytics/overview.
  factory AnalyticsOverview.fromJson(Map<String, dynamic> j) {
    final t = (j['totals'] as Map?)?.cast<String, dynamic>() ?? const {};
    final s = (j['series'] as Map?)?.cast<String, dynamic>() ?? const {};
    int n(Object? v) => (v as num?)?.toInt() ?? 0;
    List<DayPoint> series(Object? list) => ((list as List?) ?? const [])
        .map((p) => (p as Map).cast<String, dynamic>())
        .map((p) => DayPoint(p['date'] as String? ?? '', n(p['value'])))
        .toList();
    return AnalyticsOverview(
      views: n(t['views']),
      followers: n(t['followers']),
      likes: n(t['likes']),
      comments: n(t['comments']),
      shares: n(t['shares']),
      viewsByDay: series(s['views']),
      followersByDay: series(s['followers']),
    );
  }

  final int views;
  final int followers;
  final int likes;
  final int comments;
  final int shares;
  final List<DayPoint> viewsByDay;
  final List<DayPoint> followersByDay;
}
