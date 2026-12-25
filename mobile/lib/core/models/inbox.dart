import '../auth/fliq_user.dart';
import '../config/app_config.dart';

DateTime _date(Object? v) =>
    DateTime.tryParse(v as String? ?? '')?.toLocal() ?? DateTime.now();

FliqUser? _user(Object? v) =>
    v is Map ? FliqUser.fromJson(v.cast<String, dynamic>()) : null;

/// One row of the Messages list (GET /api/conversations).
class ConversationSummary {
  ConversationSummary({
    required this.id,
    required this.isGroup,
    required this.title,
    this.user,
    this.avatarUrl,
    this.lastText,
    this.lastAt,
    this.lastFromMe = false,
    this.unreadCount = 0,
    this.online = false,
    this.muted = false,
    this.isSaved = false,
    this.pinned = false,
    this.archived = false,
    this.memberCount,
    this.isChannel = false,
  });

  factory ConversationSummary.fromJson(Map<String, dynamic> j, {String? myId}) {
    final user = _user(j['user']);
    final isGroup = (j['isGroup'] as bool?) ?? false;
    final isSaved = (j['isSaved'] as bool?) ?? false;
    final last = (j['lastMessage'] as Map?)?.cast<String, dynamic>();
    return ConversationSummary(
      id: j['id'] as String,
      isGroup: isGroup,
      title: isSaved
          ? 'Saved Messages'
          : isGroup
          ? ((j['name'] as String?) ?? 'Group')
          : (user?.displayName ?? 'FLIQ user'),
      user: user,
      avatarUrl: isGroup
          ? AppConfig.mediaUrl(j['avatarUrl'] as String?)
          : user?.avatarUrl,
      lastText: last == null ? null : previewText(last['type'], last['text']),
      lastAt: last == null ? null : _date(last['createdAt']),
      lastFromMe: last != null && myId != null && last['senderId'] == myId,
      unreadCount: (j['unreadCount'] as num?)?.toInt() ?? 0,
      online: (j['online'] as bool?) ?? false,
      muted: (j['muted'] as bool?) ?? false,
      isSaved: isSaved,
      pinned: (j['pinned'] as bool?) ?? false,
      archived: (j['archived'] as bool?) ?? false,
      memberCount: (j['memberCount'] as num?)?.toInt(),
      isChannel: (j['isChannel'] as bool?) ?? false,
    );
  }

  /// A channel: only its admins post.
  final bool isChannel;

  final String id;
  final bool isGroup;

  /// Your private "Saved Messages" chat.
  final bool isSaved;
  bool pinned;
  bool archived;
  final int? memberCount;
  final String title;
  final FliqUser? user;
  final String? avatarUrl;
  final String? lastText;
  final DateTime? lastAt;
  final bool lastFromMe;
  final int unreadCount;
  final bool online;
  final bool muted;
}

/// What to show for a message in a list: its text, or what kind of thing it is.
String previewText(Object? type, Object? text) {
  if (text is String && text.trim().isNotEmpty) return text;
  return switch (type) {
    'image' => 'Sent a photo',
    'video' => 'Sent a video',
    'audio' => 'Sent a voice message',
    'gif' => 'Sent a GIF',
    'call' => 'Call',
    _ => 'Shared a post',
  };
}

/// One message in a chat (GET /api/conversations/[id]/messages).
class ChatMessage {
  ChatMessage({
    required this.id,
    required this.type,
    required this.sender,
    required this.createdAt,
    this.text,
    this.mediaUrl,
    this.isDeleted = false,
    this.replyToId,
    this.replyToText,
    this.replyToName,
    this.sharedCaption,
    this.editedAt,
    List<ChatReaction>? reactions,
    this.pending = false,
    this.forwardedFrom,
    this.callId,
    this.capsuleId,
  }) : reactions = reactions ?? [];

  factory ChatMessage.fromJson(Map<String, dynamic> j) {
    final reply = (j['replyTo'] as Map?)?.cast<String, dynamic>();
    final shared = (j['sharedVideo'] as Map?)?.cast<String, dynamic>();
    return ChatMessage(
      id: j['id'] as String,
      type: (j['type'] as String?) ?? 'text',
      sender: _user(j['sender'])!,
      createdAt: _date(j['createdAt']),
      text: j['text'] as String?,
      mediaUrl: AppConfig.mediaUrl(j['mediaUrl'] as String?),
      isDeleted: (j['isDeleted'] as bool?) ?? false,
      replyToId: reply?['id'] as String?,
      replyToText: reply == null
          ? null
          : ((reply['text'] as String?)?.isNotEmpty ?? false)
          ? reply['text'] as String
          : 'Media',
      replyToName: _user(reply?['sender'])?.displayName,
      sharedCaption: shared == null
          ? null
          : ((shared['caption'] as String?)?.isNotEmpty ?? false)
          ? shared['caption'] as String
          : 'A FLIQ post',
      editedAt: j['editedAt'] == null ? null : _date(j['editedAt']),
      forwardedFrom: j['forwardedFrom'] as String?,
      callId: j['callId'] as String?,
      capsuleId: j['capsuleId'] as String?,
      reactions: [
        for (final r in (j['reactions'] as List?) ?? const [])
          if (r is Map)
            ChatReaction(
              r['emoji'] as String? ?? '',
              (_user(r['user'])?.id) ?? '',
            ),
      ],
    );
  }

  final String id;
  final String type;
  final FliqUser sender;
  final DateTime createdAt;
  String? text;
  final String? mediaUrl;
  bool isDeleted;
  final String? replyToId;
  final String? replyToText;
  final String? replyToName;
  final String? sharedCaption;
  DateTime? editedAt;
  final List<ChatReaction> reactions;

  /// Who first wrote a forwarded message.
  final String? forwardedFrom;

  /// The call a "call" message is about.
  final String? callId;

  /// The time capsule a "capsule" message says has opened.
  final String? capsuleId;

  /// Shown straight away while it's still being sent.
  final bool pending;

  bool get isMedia =>
      !isDeleted &&
      mediaUrl != null &&
      const {'image', 'gif', 'video', 'audio'}.contains(type);

  /// Reactions grouped by emoji, in the order they were first used.
  Map<String, List<String>> get reactionGroups {
    final out = <String, List<String>>{};
    for (final r in reactions) {
      (out[r.emoji] ??= []).add(r.userId);
    }
    return out;
  }

  /// The words to show in the bubble.
  String get displayText {
    if (isDeleted) return 'Message deleted';
    if (sharedCaption != null) {
      final note = text?.trim() ?? '';
      return note.isEmpty ? '▶ $sharedCaption' : '▶ $sharedCaption\n$note';
    }
    return previewText(type, text);
  }
}

class ChatReaction {
  const ChatReaction(this.emoji, this.userId);
  final String emoji;
  final String userId;
}

/// A message found by search (GET /api/messages/search).
class MessageSearchHit {
  const MessageSearchHit({
    required this.messageId,
    required this.conversationId,
    required this.text,
    required this.createdAt,
    required this.chatName,
    this.sender,
  });

  factory MessageSearchHit.fromJson(Map<String, dynamic> j) => MessageSearchHit(
    messageId: j['messageId'] as String,
    conversationId: j['conversationId'] as String,
    text: (j['text'] as String?) ?? '',
    createdAt: _date(j['createdAt']),
    chatName: (j['chatName'] as String?) ?? '',
    sender: _user(j['sender']),
  );

  final String messageId;
  final String conversationId;
  final String text;
  final DateTime createdAt;
  final String chatName;
  final FliqUser? sender;
}

/// A person in a group chat.
class GroupMember {
  const GroupMember({
    required this.user,
    required this.role,
    this.isMe = false,
  });
  final FliqUser user;

  /// owner, admin or member.
  final String role;
  final bool isMe;

  bool get isAdmin => role == 'owner' || role == 'admin';
}

/// The chat header's details (GET /api/conversations/:id).
class ChatDetails {
  const ChatDetails({
    this.online = false,
    this.lastSeenAt,
    this.otherLastReadAt,
    this.muted = false,
    this.isRequest = false,
    this.otherUserId,
    this.isGroup = false,
    this.isSaved = false,
    this.name,
    this.avatarUrl,
    this.myRole = 'member',
    this.members = const [],
    this.pinnedMessage,
    this.pinned = false,
    this.archived = false,
    this.isChannel = false,
    this.description,
    this.autoDeleteSeconds,
  });

  factory ChatDetails.fromJson(Map<String, dynamic> j) => ChatDetails(
    online: (j['online'] as bool?) ?? false,
    lastSeenAt: j['lastSeenAt'] == null ? null : _date(j['lastSeenAt']),
    otherLastReadAt: j['otherLastReadAt'] == null
        ? null
        : _date(j['otherLastReadAt']),
    muted: (j['myMuted'] as bool?) ?? false,
    isRequest: (j['isRequest'] as bool?) ?? false,
    otherUserId: _user(j['user'])?.id,
    isGroup: (j['isGroup'] as bool?) ?? false,
    isSaved: (j['isSaved'] as bool?) ?? false,
    name: j['name'] as String?,
    avatarUrl: AppConfig.mediaUrl(j['avatarUrl'] as String?),
    myRole: (j['myRole'] as String?) ?? 'member',
    members: [
      for (final m in (j['members'] as List?) ?? const [])
        if (m is Map && _user(m) != null)
          GroupMember(
            user: _user(m)!,
            role: (m['role'] as String?) ?? 'member',
            isMe: (m['isMe'] as bool?) ?? false,
          ),
    ],
    pinnedMessage: j['pinnedMessage'] is Map
        ? ChatMessage.fromJson(
            (j['pinnedMessage'] as Map).cast<String, dynamic>(),
          )
        : null,
    pinned: (j['pinned'] as bool?) ?? false,
    archived: (j['archived'] as bool?) ?? false,
    isChannel: (j['isChannel'] as bool?) ?? false,
    description: j['description'] as String?,
    autoDeleteSeconds: (j['autoDeleteSeconds'] as num?)?.toInt(),
  );

  ChatDetails copyWith({
    bool? muted,
    bool? isRequest,
    bool? pinned,
    bool? archived,
    ChatMessage? pinnedMessage,
    bool clearPinnedMessage = false,
    String? name,
    int? autoDeleteSeconds,
    bool clearAutoDelete = false,
  }) => ChatDetails(
    online: online,
    lastSeenAt: lastSeenAt,
    otherLastReadAt: otherLastReadAt,
    muted: muted ?? this.muted,
    isRequest: isRequest ?? this.isRequest,
    otherUserId: otherUserId,
    isGroup: isGroup,
    isSaved: isSaved,
    name: name ?? this.name,
    avatarUrl: avatarUrl,
    myRole: myRole,
    members: members,
    pinnedMessage: clearPinnedMessage
        ? null
        : pinnedMessage ?? this.pinnedMessage,
    pinned: pinned ?? this.pinned,
    archived: archived ?? this.archived,
    isChannel: isChannel,
    description: description,
    autoDeleteSeconds: clearAutoDelete
        ? null
        : autoDeleteSeconds ?? this.autoDeleteSeconds,
  );

  final bool isChannel;
  final String? description;

  /// The chat's auto-delete timer in seconds (null = off).
  final int? autoDeleteSeconds;

  /// In channels only admins post.
  bool get canPost => !isChannel || canManage;

  final bool online;
  final DateTime? lastSeenAt;

  /// When the other person last read the chat (null if read receipts are off).
  final DateTime? otherLastReadAt;
  final bool muted;

  /// Someone you don't follow wrote first: accept or delete.
  final bool isRequest;
  final String? otherUserId;

  final bool isGroup;
  final bool isSaved;
  final String? name;
  final String? avatarUrl;

  /// Your role in a group: owner, admin or member.
  final String myRole;
  final List<GroupMember> members;

  /// The message pinned at the top of the chat.
  final ChatMessage? pinnedMessage;

  /// You pinned this chat in your inbox / archived it.
  final bool pinned;
  final bool archived;

  bool get canManage => isGroup && (myRole == 'owner' || myRole == 'admin');

  /// Who can pin messages: anyone in a one-to-one chat, admins in groups.
  bool get canPinMessages => !isGroup || canManage;
}

/// One row of the notifications list (GET /api/notifications).
class FliqNotification {
  FliqNotification({
    required this.id,
    required this.type,
    required this.isRead,
    required this.createdAt,
    this.actor,
    this.secondActor,
    this.othersCount = 0,
    this.commentText,
    this.videoThumb,
    this.liveId,
    this.capsuleId,
    this.videoId,
    this.coProjectId,
  });

  factory FliqNotification.fromJson(Map<String, dynamic> j) {
    final video = (j['video'] as Map?)?.cast<String, dynamic>();
    final live = (j['liveStream'] as Map?)?.cast<String, dynamic>();
    return FliqNotification(
      id: j['id'] as String,
      type: (j['type'] as String?) ?? '',
      isRead: (j['isRead'] as bool?) ?? true,
      createdAt: _date(j['createdAt']),
      actor: _user(j['actor']),
      secondActor: _user(j['secondActor']),
      othersCount: (j['othersCount'] as num?)?.toInt() ?? 0,
      commentText: j['commentText'] as String?,
      videoThumb: AppConfig.mediaUrl(video?['thumbnailUrl'] as String?),
      liveId: live?['status'] == 'live' ? live!['id'] as String? : null,
      capsuleId: j['capsuleId'] as String?,
      videoId: video?['id'] as String?,
      coProjectId: j['coProjectId'] as String?,
    );
  }

  final String id;
  final String type;
  final bool isRead;
  final DateTime createdAt;
  final FliqUser? actor;
  final FliqUser? secondActor;
  final int othersCount;
  final String? commentText;
  final String? videoThumb;
  final String? liveId;

  /// The FLIQ FUTURE time capsule this is about (opened, invited, ...).
  final String? capsuleId;

  /// The video a notification is about (DNA updates open its lineage).
  final String? videoId;

  /// The FLIQ CO-CREATE project this is about (invites, comments, posts).
  final String? coProjectId;

  /// A FLIQ DNA update (credits, remix requests, claims, video gifts).
  bool get isDna => type == 'dna';
  bool get isProof => type == 'proof';

  /// A FLIQ PORTALS invite: the private portal ("p") or journey ("j") it
  /// shares, from "… [p:CODE]".
  ({String path, String code})? get portalLink {
    if (type != 'portal') return null;
    final m = RegExp(r'\[(p|j):([A-Z0-9]{4,20})\]')
        .firstMatch(commentText ?? '');
    return m == null ? null : (path: m.group(1)!, code: m.group(2)!);
  }

  /// A FLIQ EVENTVERSE update: the event's code, from "… [e:CODE]".
  String? get eventCode {
    if (type != 'event') return null;
    return RegExp(r'\[e:([A-Z0-9]{4,20})\]')
        .firstMatch(commentText ?? '')
        ?.group(1);
  }

  /// A FLIQ SPOT left just for you: "… [s:CODE]".
  String? get spotCode {
    if (type != 'spot') return null;
    return RegExp(r'\[s:([A-Z0-9]{4,20})\]')
        .firstMatch(commentText ?? '')
        ?.group(1);
  }

  /// A FLIQ DREAM update about one of your dreams: "… [d:CODE]".
  String? get dreamCode {
    if (type != 'dream') return null;
    return RegExp(r'\[d:([A-Z0-9]{4,20})\]')
        .firstMatch(commentText ?? '')
        ?.group(1);
  }

  /// A FLIQ OPPORTUNITY update: a listing ("o") or contract ("k"), from
  /// "… [o:CODE]".
  ({String path, String code})? get opportunityLink {
    if (type != 'opportunity') return null;
    final m = RegExp(r'\[(o|k):([A-Z0-9]{4,20})\]')
        .firstMatch(commentText ?? '');
    return m == null ? null : (path: m.group(1)!, code: m.group(2)!);
  }

  /// "Alex, Maya and 3 others liked your video."
  String get sentence {
    if (type == 'capsule' && actor == null) {
      return 'Your time capsule is open: ${commentText ?? ''}';
    }
    if (type == 'capsule_failed') {
      return "We couldn't deliver your time capsule to ${commentText ?? 'someone'}.";
    }
    if ((type == 'dna' || type == 'proof') && actor == null) {
      return commentText ?? 'You have a new update.';
    }
    if (type == 'dream') {
      return (commentText ?? 'Your dream has an update.').replaceAll(
        RegExp(r'\s*\[d:[A-Z0-9]+\]'),
        '',
      );
    }
    if (type == 'capsule_cancelled' && actor == null) {
      return 'A time capsule for you was cancelled: ${commentText ?? ''}';
    }
    final who = StringBuffer(actor?.displayName ?? 'FLIQ');
    if (secondActor != null) {
      who.write(
        othersCount > 0
            ? ', ${secondActor!.displayName}'
            : ' and ${secondActor!.displayName}',
      );
    }
    if (othersCount > 0) {
      who.write(' and $othersCount ${othersCount == 1 ? 'other' : 'others'}');
    }
    final action = switch (type) {
      'like' => 'liked your video.',
      'comment' => 'commented: ${commentText ?? ''}',
      'follow' => 'started following you.',
      'follow_request' => 'wants to follow you.',
      'share' => 'shared your video.',
      'mention' => 'mentioned you: ${commentText ?? ''}',
      'live' => 'is live now.',
      'live_guest_invite' => 'invited you to co-host their LIVE.',
      'capsule' => 'opened a time capsule for you: ${commentText ?? ''}',
      'capsule_invite' =>
        'sealed a time capsule for you: ${commentText ?? ''}. '
            'It stays locked until its date.',
      'capsule_collab' =>
        'invited you to add to a time capsule: ${commentText ?? ''}',
      'capsule_cancelled' => 'cancelled a time capsule: ${commentText ?? ''}',
      'portal' => (commentText ?? 'shared a portal with you.').replaceAll(
        RegExp(r'\s*\[(p|j):[A-Z0-9]+\]'),
        '',
      ),
      'opportunity' =>
        (commentText ?? 'sent you a marketplace update.').replaceAll(
          RegExp(r'\s*\[(o|k):[A-Z0-9]+\]'),
          '',
        ),
      'spot' => (commentText ?? 'left a spot just for you.').replaceAll(
        RegExp(r'\s*\[s:[A-Z0-9]+\]'),
        '',
      ),
      'event' => (commentText ?? 'sent you an event update.').replaceAll(
        RegExp(r'\s*\[e:[A-Z0-9]+\]'),
        '',
      ),
      _ => commentText ?? 'sent you an update.',
    };
    return '$who $action';
  }
}

/// Unread badges: notifications, and conversations with unread messages.
class UnreadCounts {
  const UnreadCounts({this.notifications = 0, this.messages = 0});
  final int notifications;
  final int messages;
  int get total => notifications + messages;
}

/// A voice or video call (GET /api/calls/:id).
class CallInfo {
  const CallInfo({
    required this.id,
    required this.conversationId,
    required this.callerId,
    required this.type,
    required this.status,
    this.answeredAt,
  });

  factory CallInfo.fromJson(Map<String, dynamic> j) => CallInfo(
    id: j['id'] as String,
    conversationId: j['conversationId'] as String,
    callerId: j['callerId'] as String,
    type: (j['type'] as String?) ?? 'voice',
    status: (j['status'] as String?) ?? 'ringing',
    answeredAt: j['answeredAt'] == null ? null : _date(j['answeredAt']),
  );

  final String id;
  final String conversationId;
  final String callerId;

  /// voice or video.
  final String type;

  /// ringing, active, ended, missed or declined.
  final String status;
  final DateTime? answeredAt;

  bool get isVideo => type == 'video';
  bool get isOver => status != 'ringing' && status != 'active';
}

/// What the phone needs to join a call's sound and pictures (Agora).
class CallPass {
  const CallPass({
    required this.appId,
    required this.channel,
    required this.uid,
    required this.token,
  });

  factory CallPass.fromJson(Map<String, dynamic> j) => CallPass(
    appId: j['appId'] as String,
    channel: j['channel'] as String,
    uid: (j['uid'] as num).toInt(),
    token: j['token'] as String,
  );

  final String appId;
  final String channel;
  final int uid;
  final String token;
}

/// A channel you can find and join.
class ChannelCard {
  const ChannelCard({
    required this.id,
    required this.name,
    required this.subscriberCount,
    required this.joined,
    this.description,
    this.avatarUrl,
  });

  factory ChannelCard.fromJson(Map<String, dynamic> j) => ChannelCard(
    id: j['id'] as String,
    name: (j['name'] as String?) ?? 'Channel',
    description: j['description'] as String?,
    avatarUrl: AppConfig.mediaUrl(j['avatarUrl'] as String?),
    subscriberCount: (j['subscriberCount'] as num?)?.toInt() ?? 0,
    joined: (j['joined'] as bool?) ?? false,
  );

  final String id;
  final String name;
  final String? description;
  final String? avatarUrl;
  final int subscriberCount;
  final bool joined;
}

/// A message waiting to be sent later.
class ScheduledItem {
  const ScheduledItem({
    required this.id,
    required this.text,
    required this.sendAt,
  });

  factory ScheduledItem.fromJson(Map<String, dynamic> j) => ScheduledItem(
    id: j['id'] as String,
    text: (j['text'] as String?) ?? '',
    sendAt: _date(j['sendAt']),
  );

  final String id;
  final String text;
  final DateTime sendAt;
}
