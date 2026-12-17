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
  });

  factory ConversationSummary.fromJson(Map<String, dynamic> j, {String? myId}) {
    final user = _user(j['user']);
    final isGroup = (j['isGroup'] as bool?) ?? false;
    final last = (j['lastMessage'] as Map?)?.cast<String, dynamic>();
    return ConversationSummary(
      id: j['id'] as String,
      isGroup: isGroup,
      title: isGroup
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
    );
  }

  final String id;
  final bool isGroup;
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

/// The chat header's details (GET /api/conversations/:id).
class ChatDetails {
  const ChatDetails({
    this.online = false,
    this.lastSeenAt,
    this.otherLastReadAt,
    this.muted = false,
    this.isRequest = false,
    this.otherUserId,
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
  );

  final bool online;
  final DateTime? lastSeenAt;

  /// When the other person last read the chat (null if read receipts are off).
  final DateTime? otherLastReadAt;
  final bool muted;

  /// Someone you don't follow wrote first: accept or delete.
  final bool isRequest;
  final String? otherUserId;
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

  /// "Alex, Maya and 3 others liked your video."
  String get sentence {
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
