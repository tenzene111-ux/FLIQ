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
