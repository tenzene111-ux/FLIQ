import '../auth/fliq_user.dart';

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

/// One line in a room's chat: a message, a reaction, a join or a gift.
class LiveChatEvent {
  LiveChatEvent({
    required this.id,
    required this.type,
    required this.username,
    this.text,
    this.emoji,
    this.giftName,
    this.giftEmoji,
    this.quantity = 1,
  });

  factory LiveChatEvent.fromJson(Map<String, dynamic> j) => LiveChatEvent(
    id: j['id'] as String,
    type: (j['type'] as String?) ?? 'chat',
    username: (j['username'] as String?) ?? '',
    text: j['text'] as String?,
    emoji: j['emoji'] as String?,
    giftName: j['giftName'] as String?,
    giftEmoji: j['giftEmoji'] as String?,
    quantity: (j['quantity'] as num?)?.toInt() ?? 1,
  );

  final String id;
  final String type; // chat | reaction | join | gift
  final String username;
  final String? text;
  final String? emoji;
  final String? giftName;
  final String? giftEmoji;
  final int quantity;
}

class GiftItem {
  GiftItem({
    required this.id,
    required this.name,
    required this.emoji,
    required this.coinCost,
  });

  factory GiftItem.fromJson(Map<String, dynamic> j) => GiftItem(
    id: j['id'] as String,
    name: j['name'] as String,
    emoji: j['emoji'] as String,
    coinCost: (j['coinCost'] as num).toInt(),
  );

  final String id;
  final String name;
  final String emoji;
  final int coinCost;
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
