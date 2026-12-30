import '../auth/fliq_user.dart';
import 'live_fans.dart';
import 'live_host.dart';

/// A LIVE room as the server describes it.
class LiveRoom {
  LiveRoom({
    required this.id,
    required this.title,
    required this.category,
    required this.host,
    required this.viewerCount,
    required this.giftsEnabled,
    required this.commentsOn,
    required this.videoProvider,
    this.roomType = 'video',
    this.guestsEnabled = false,
  });

  factory LiveRoom.fromJson(Map<String, dynamic> j) => LiveRoom(
    id: j['id'] as String,
    title: (j['title'] as String?) ?? '',
    category: (j['category'] as String?) ?? '',
    host: FliqUser.fromJson((j['user'] as Map).cast<String, dynamic>()),
    viewerCount: (j['viewerCount'] as num?)?.toInt() ?? 0,
    giftsEnabled: (j['giftsEnabled'] as bool?) ?? false,
    commentsOn: (j['commentsOn'] as bool?) ?? true,
    videoProvider: (j['videoProvider'] as String?) ?? 'cloudflare',
    roomType: (j['roomType'] as String?) ?? 'video',
    guestsEnabled: (j['guestsEnabled'] as bool?) ?? false,
  );

  final String id;
  final String title;
  final String category;
  final FliqUser host;
  int viewerCount;
  final bool giftsEnabled;
  final bool commentsOn;

  /// 'agora' rooms were started from the phone app and play here;
  /// 'cloudflare' rooms were started on the website.
  final String videoProvider;
  bool get playsInApp => videoProvider == 'agora';

  /// 'audio' rooms are voice-only with seats; 'video' rooms show cameras.
  final String roomType;
  bool get isAudio => roomType == 'audio';

  /// Whether viewers may ask to join the stage.
  final bool guestsEnabled;
}

/// Someone on stage next to the host.
class StageSeat {
  StageSeat({required this.user, required this.uid, required this.mutedByHost});

  factory StageSeat.fromJson(Map<String, dynamic> j) => StageSeat(
    user: FliqUser.fromJson((j['user'] as Map).cast<String, dynamic>()),
    uid: (j['uid'] as num).toInt(),
    mutedByHost: (j['mutedByHost'] as bool?) ?? false,
  );

  final FliqUser user;
  final int uid;
  final bool mutedByHost;
}

/// Who is on stage, who is asking to join (host only) and where I stand.
class StageState {
  StageState({
    required this.status,
    required this.hostUid,
    required this.maxGuests,
    required this.viewerCount,
    required this.seats,
    required this.requests,
    required this.myStatus,
    required this.myMutedByHost,
    this.pk,
    this.goal,
    this.topGifters = const [],
    this.fanClub,
    this.commentsOn,
    this.giftsEnabled,
    this.guestsEnabled,
    this.pinned,
    this.removed = const {},
    this.canModerate = false,
  });

  factory StageState.fromJson(Map<String, dynamic> j) => StageState(
    status: (j['status'] as String?) ?? 'live',
    hostUid: (j['hostUid'] as num).toInt(),
    maxGuests: (j['maxGuests'] as num?)?.toInt() ?? 3,
    viewerCount: (j['viewerCount'] as num?)?.toInt() ?? 0,
    seats: ((j['seats'] as List?) ?? const [])
        .map((s) => StageSeat.fromJson((s as Map).cast<String, dynamic>()))
        .toList(),
    requests: ((j['requests'] as List?) ?? const [])
        .map(
          (r) => FliqUser.fromJson(
            ((r as Map)['user'] as Map).cast<String, dynamic>(),
          ),
        )
        .toList(),
    myStatus: (j['myStatus'] as String?) ?? 'none',
    myMutedByHost: (j['myMutedByHost'] as bool?) ?? false,
    pk: j['pk'] is Map
        ? PkBattle.fromJson((j['pk'] as Map).cast<String, dynamic>())
        : null,
    goal: LiveGoal.fromJson(j['goal']),
    topGifters: giversFromJson(j['topGifters']),
    fanClub: RoomFanClub.fromJson(j['fanClub']),
    commentsOn: j['commentsOn'] as bool?,
    giftsEnabled: j['giftsEnabled'] as bool?,
    guestsEnabled: j['guestsEnabled'] as bool?,
    pinned: pinnedFromJson(j['pinned']),
    removed: {...((j['removed'] as List?) ?? const []).cast<String>()},
    canModerate: (j['canModerate'] as bool?) ?? false,
  );

  final String status; // live | ended
  final int hostUid;
  final int maxGuests;
  final int viewerCount;
  final List<StageSeat> seats;
  final List<FliqUser> requests;

  /// host | none | requested | invited | accepted
  final String myStatus;
  final bool myMutedByHost;

  /// The PK battle this room is in (or just finished), if any.
  final PkBattle? pk;

  /// The host's gift goal, the 3 people who gave the most, and the host's Fan
  /// Club (null when it's switched off).
  final LiveGoal? goal;
  final List<GiverRow> topGifters;
  final RoomFanClub? fanClub;

  /// What the host allows right now (null from an older server).
  final bool? commentsOn;
  final bool? giftsEnabled;
  final bool? guestsEnabled;

  /// The comment kept over the chat, and the ones that were taken down.
  final PinnedComment? pinned;
  final Set<String> removed;

  /// I'm the host or one of their moderators.
  final bool canModerate;
}

/// One side of a PK battle.
class PkSide {
  PkSide({
    required this.host,
    required this.score,
    required this.topGifters,
    this.roomId,
    this.uid,
  });

  factory PkSide.fromJson(Map<String, dynamic> j) => PkSide(
    host: FliqUser.fromJson((j['host'] as Map).cast<String, dynamic>()),
    score: (j['score'] as num?)?.toInt() ?? 0,
    roomId: j['roomId'] as String?,
    uid: (j['uid'] as num?)?.toInt(),
    topGifters: ((j['topGifters'] as List?) ?? const [])
        .map(
          (g) => (
            user: FliqUser.fromJson(
              ((g as Map)['user'] as Map).cast<String, dynamic>(),
            ),
            coins: (g['coins'] as num?)?.toInt() ?? 0,
          ),
        )
        .toList(),
  );

  final FliqUser host;
  final int score;
  final List<({FliqUser user, int coins})> topGifters;

  /// The other room and its host's Agora id (only for the opponent side).
  final String? roomId;
  final int? uid;
}

/// A PK battle as this room sees it: "us" is this room's host.
class PkBattle {
  PkBattle({
    required this.id,
    required this.status,
    required this.endsAt,
    required this.us,
    required this.them,
    required this.result,
    required this.canRespond,
    required this.canEnd,
    required this.waitingForAnswer,
  });

  factory PkBattle.fromJson(Map<String, dynamic> j) {
    final left = (j['secondsLeft'] as num?)?.toInt();
    return PkBattle(
      id: j['id'] as String,
      status: (j['status'] as String?) ?? 'invited',
      // Counted from the phone's own clock, so a wrong clock can't skew it.
      endsAt: left == null ? null : DateTime.now().add(Duration(seconds: left)),
      us: PkSide.fromJson((j['us'] as Map).cast<String, dynamic>()),
      them: PkSide.fromJson((j['them'] as Map).cast<String, dynamic>()),
      result: j['result'] as String?,
      canRespond: (j['canRespond'] as bool?) ?? false,
      canEnd: (j['canEnd'] as bool?) ?? false,
      waitingForAnswer: (j['waitingForAnswer'] as bool?) ?? false,
    );
  }

  final String id;
  final String status; // invited | active | ended
  final DateTime? endsAt;
  final PkSide us;
  final PkSide them;
  final String? result; // us | them | draw (once ended)
  final bool canRespond;
  final bool canEnd;
  final bool waitingForAnswer;

  bool get isActive => status == 'active';

  int get secondsLeft => endsAt == null
      ? 0
      : endsAt!.difference(DateTime.now()).inSeconds.clamp(0, 3600);
}

/// A host who can be challenged to a PK.
class PkCandidate {
  PkCandidate({
    required this.roomId,
    required this.title,
    required this.viewerCount,
    required this.host,
  });

  factory PkCandidate.fromJson(Map<String, dynamic> j) => PkCandidate(
    roomId: j['roomId'] as String,
    title: (j['title'] as String?) ?? '',
    viewerCount: (j['viewerCount'] as num?)?.toInt() ?? 0,
    host: FliqUser.fromJson((j['host'] as Map).cast<String, dynamic>()),
  );

  final String roomId;
  final String title;
  final int viewerCount;
  final FliqUser host;
}

/// A short-lived pass to join a room's video, from /api/live/:id/rtc.
class RoomPass {
  RoomPass({
    required this.appId,
    required this.channel,
    required this.uid,
    required this.token,
    required this.canSendVideo,
    required this.hostUid,
  });

  factory RoomPass.fromJson(Map<String, dynamic> j) => RoomPass(
    appId: j['appId'] as String,
    channel: j['channel'] as String,
    uid: (j['uid'] as num).toInt(),
    token: j['token'] as String,
    canSendVideo: j['role'] == 'publisher',
    hostUid: (j['hostUid'] as num).toInt(),
  );

  final String appId;
  final String channel;
  final int uid;
  final String token;
  final bool canSendVideo;
  final int hostUid;
}

/// One line in a room's chat: a message, a reaction, a join, a gift, Fan Club
/// news or the goal being reached.
class LiveChatEvent {
  LiveChatEvent({
    required this.id,
    required this.type,
    required this.username,
    this.userId = '',
    this.avatarUrl,
    this.text,
    this.emoji,
    this.giftId,
    this.giftName,
    this.giftEmoji,
    this.giftTier = 1,
    this.giftAnimationUrl,
    this.giftSoundUrl,
    this.giftIconUrl,
    this.quantity = 1,
    this.giftCoins,
    this.fanLevel,
    this.fanClub,
    this.createdAt,
    this.deleted = false,
  });

  factory LiveChatEvent.fromJson(Map<String, dynamic> j) => LiveChatEvent(
    id: j['id'] as String,
    type: (j['type'] as String?) ?? 'chat',
    username: (j['username'] as String?) ?? '',
    userId: (j['userId'] as String?) ?? '',
    avatarUrl: j['avatarUrl'] as String?,
    text: j['text'] as String?,
    emoji: j['emoji'] as String?,
    giftId: j['giftId'] as String?,
    giftName: j['giftName'] as String?,
    giftEmoji: j['giftEmoji'] as String?,
    giftTier: ((j['giftTier'] as num?)?.toInt() ?? 1).clamp(1, 4),
    giftAnimationUrl: j['giftAnimationUrl'] as String?,
    giftSoundUrl: j['giftSoundUrl'] as String?,
    giftIconUrl: j['giftIconUrl'] as String?,
    quantity: (j['quantity'] as num?)?.toInt() ?? 1,
    giftCoins: (j['giftCoins'] as num?)?.toInt(),
    fanLevel: (j['fanLevel'] as num?)?.toInt(),
    fanClub: j['fanClub'] as String?,
    createdAt: j['createdAt'] is num
        ? DateTime.fromMillisecondsSinceEpoch((j['createdAt'] as num).toInt())
        : null,
    deleted: (j['deleted'] as bool?) ?? false,
  );

  final String id;
  final String type; // chat | reaction | join | gift | fan | goal
  final String username;
  final String userId;
  final String? avatarUrl;
  final String? text;
  final String? emoji;
  final String? giftId;
  final String? giftName;
  final String? giftEmoji;

  /// 1 small, 2 medium, 3 large (full screen), 4 legendary.
  final int giftTier;
  final String? giftAnimationUrl; // Lottie .json, or a transparent .mp4
  final String? giftSoundUrl;
  final String? giftIconUrl;
  final int quantity;

  /// Coins the sender paid for the whole gift.
  final int? giftCoins;

  /// Their level in the host's Fan Club, and its name, for the badge.
  final int? fanLevel;
  final String? fanClub;
  final DateTime? createdAt;

  /// Taken down by the host or a moderator.
  final bool deleted;
}

/// One gift the host received in a LIVE.
class ReceivedGift {
  ReceivedGift({
    required this.user,
    required this.giftName,
    required this.giftEmoji,
    required this.quantity,
    required this.coins,
    required this.createdAt,
  });

  factory ReceivedGift.fromJson(Map<String, dynamic> j) {
    final gift = (j['gift'] as Map).cast<String, dynamic>();
    return ReceivedGift(
      user: FliqUser.fromJson((j['user'] as Map).cast<String, dynamic>()),
      giftName: (gift['name'] as String?) ?? 'a gift',
      giftEmoji: (gift['emoji'] as String?) ?? '🎁',
      quantity: (j['quantity'] as num?)?.toInt() ?? 1,
      coins: (j['coins'] as num?)?.toInt() ?? 0,
      createdAt: DateTime.parse(j['createdAt'] as String).toLocal(),
    );
  }

  final FliqUser user;
  final String giftName;
  final String giftEmoji;
  final int quantity;
  final int coins;
  final DateTime createdAt;
}

/// Everything a host received in one LIVE. Only the host can load it.
class LiveGiftSummary {
  LiveGiftSummary({
    required this.coins,
    required this.diamonds,
    required this.giftCount,
    required this.topGifters,
    required this.gifts,
  });

  factory LiveGiftSummary.fromJson(Map<String, dynamic> j) => LiveGiftSummary(
    coins: (j['coins'] as num?)?.toInt() ?? 0,
    diamonds: (j['diamonds'] as num?)?.toInt() ?? 0,
    giftCount: (j['giftCount'] as num?)?.toInt() ?? 0,
    topGifters: ((j['topGifters'] as List?) ?? const [])
        .map(
          (g) => (
            user: FliqUser.fromJson(
              ((g as Map)['user'] as Map).cast<String, dynamic>(),
            ),
            coins: (g['coins'] as num?)?.toInt() ?? 0,
          ),
        )
        .toList(),
    gifts: ((j['gifts'] as List?) ?? const [])
        .map((g) => ReceivedGift.fromJson((g as Map).cast<String, dynamic>()))
        .toList(),
  );

  final int coins;
  final int diamonds;
  final int giftCount;
  final List<({FliqUser user, int coins})> topGifters;
  final List<ReceivedGift> gifts;
}

class GiftItem {
  GiftItem({
    required this.id,
    required this.name,
    required this.emoji,
    required this.coinCost,
    this.tier = 1,
    this.iconUrl,
    this.animationUrl,
  });

  factory GiftItem.fromJson(Map<String, dynamic> j) => GiftItem(
    id: j['id'] as String,
    name: j['name'] as String,
    emoji: j['emoji'] as String,
    coinCost: (j['coinCost'] as num).toInt(),
    tier: ((j['tier'] as num?)?.toInt() ?? 1).clamp(1, 4),
    iconUrl: j['iconUrl'] as String?,
    animationUrl: j['animationUrl'] as String?,
  );

  final String id;
  final String name;
  final String emoji;
  final int coinCost;
  final String? animationUrl;
  final int tier;
  final String? iconUrl;

  /// Large and legendary gifts play over the whole LIVE.
  bool get fillsScreen => tier >= 3;
}

class WalletBalance {
  WalletBalance({required this.coins, required this.diamonds});

  factory WalletBalance.fromJson(Map<String, dynamic> j) => WalletBalance(
    coins: (j['balance'] as num?)?.toInt() ?? 0,
    diamonds: (j['diamonds'] as num?)?.toInt() ?? 0,
  );

  final int coins;
  final int diamonds;
}
