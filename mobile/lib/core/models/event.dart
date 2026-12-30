import '../auth/fliq_user.dart';

/// FLIQ EVENTVERSE: an event made of one or more LIVE rooms.

FliqUser? _user(Object? j) =>
    j is Map ? FliqUser.fromJson(j.cast<String, dynamic>()) : null;
DateTime? _time(Object? j) =>
    j is String ? DateTime.tryParse(j)?.toLocal() : null;
int _int(Object? j) => (j as num?)?.toInt() ?? 0;
List<Map<String, dynamic>> _list(Object? j) => j is List
    ? j.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList()
    : const [];

/// An event in a list.
class EventCard {
  const EventCard({
    required this.code,
    required this.title,
    required this.category,
    required this.startsAt,
    required this.status,
    required this.ticketCoins,
    required this.rooms,
    required this.registered,
    this.endsAt,
    this.owner,
  });

  factory EventCard.fromJson(Map<String, dynamic> j) => EventCard(
    code: (j['code'] as String?) ?? '',
    title: (j['title'] as String?) ?? '',
    category: (j['category'] as String?) ?? 'Other',
    startsAt: _time(j['startsAt']) ?? DateTime.now(),
    endsAt: _time(j['endsAt']),
    status: (j['status'] as String?) ?? 'upcoming',
    ticketCoins: _int(j['ticketCoins']),
    rooms: _int(j['rooms']),
    registered: _int(j['registered']),
    owner: _user(j['owner']),
  );

  final String code;
  final String title;
  final String category;
  final DateTime startsAt;
  final DateTime? endsAt;

  /// upcoming | live | ended | cancelled
  final String status;
  final int ticketCoins;
  final int rooms;
  final int registered;
  final FliqUser? owner;
}

class EventReplay {
  const EventReplay({
    required this.videoId,
    required this.playbackUrl,
    required this.thumbnailUrl,
    required this.duration,
    this.hlsUrl,
  });

  static EventReplay? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final j = raw.cast<String, dynamic>();
    final url = j['playbackUrl'] as String?;
    if (url == null) return null;
    return EventReplay(
      videoId: (j['videoId'] as String?) ?? '',
      playbackUrl: url,
      hlsUrl: j['hlsUrl'] as String?,
      thumbnailUrl: (j['thumbnailUrl'] as String?) ?? '',
      duration: _int(j['duration']),
    );
  }

  final String videoId;
  final String playbackUrl;
  final String? hlsUrl;
  final String thumbnailUrl;
  final int duration;
}

class EventRoomInfo {
  const EventRoomInfo({
    required this.id,
    required this.name,
    required this.kind,
    required this.live,
    required this.viewerCount,
    required this.canStart,
    this.host,
    this.liveStreamId,
    this.replay,
    this.replayVideoId,
  });

  factory EventRoomInfo.fromJson(Map<String, dynamic> j) => EventRoomInfo(
    id: (j['id'] as String?) ?? '',
    name: (j['name'] as String?) ?? '',
    kind: (j['kind'] as String?) ?? 'video',
    host: _user(j['host']),
    live: j['live'] == true,
    liveStreamId: j['liveStreamId'] as String?,
    viewerCount: _int(j['viewerCount']),
    replay: EventReplay.fromJson(j['replay']),
    replayVideoId: j['replayVideoId'] as String?,
    canStart: j['canStart'] == true,
  );

  final String id;
  final String name;

  /// video | audio
  final String kind;
  final FliqUser? host;
  final bool live;

  /// Set when it's live and I may watch.
  final String? liveStreamId;
  final int viewerCount;
  final EventReplay? replay;

  /// For the host: the video set as this room's replay.
  final String? replayVideoId;

  /// I'm this room's host (or the event's) and it can open.
  final bool canStart;
}

class EventCrewMember {
  const EventCrewMember({
    required this.role,
    this.user,
    this.roomId,
    this.label,
    this.status,
  });

  factory EventCrewMember.fromJson(Map<String, dynamic> j) => EventCrewMember(
    user: _user(j['user']),
    role: (j['role'] as String?) ?? 'moderator',
    roomId: j['roomId'] as String?,
    label: j['label'] as String?,
    status: j['status'] as String?,
  );

  final FliqUser? user;

  /// moderator | speaker | camera
  final String role;
  final String? roomId;
  final String? label;

  /// invited | accepted | declined (shown to the host).
  final String? status;
}

class EventDetail {
  const EventDetail({
    required this.code,
    required this.title,
    required this.category,
    required this.startsAt,
    required this.status,
    required this.visibility,
    required this.registration,
    required this.registered,
    required this.ticketCoins,
    required this.audienceSpeak,
    required this.questionsReview,
    required this.replayAccess,
    required this.hasChat,
    required this.link,
    required this.owner,
    required this.rooms,
    required this.crew,
    this.description,
    this.endsAt,
    this.capacity,
    this.spotsLeft,
  });

  factory EventDetail.fromJson(Map<String, dynamic> j) => EventDetail(
    code: (j['code'] as String?) ?? '',
    title: (j['title'] as String?) ?? '',
    description: j['description'] as String?,
    category: (j['category'] as String?) ?? 'Other',
    startsAt: _time(j['startsAt']) ?? DateTime.now(),
    endsAt: _time(j['endsAt']),
    status: (j['status'] as String?) ?? 'upcoming',
    visibility: (j['visibility'] as String?) ?? 'public',
    registration: (j['registration'] as String?) ?? 'open',
    capacity: (j['capacity'] as num?)?.toInt(),
    spotsLeft: (j['spotsLeft'] as num?)?.toInt(),
    registered: _int(j['registered']),
    ticketCoins: _int(j['ticketCoins']),
    audienceSpeak: j['audienceSpeak'] != false,
    questionsReview: j['questionsReview'] == true,
    replayAccess: (j['replayAccess'] as String?) ?? 'attendees',
    hasChat: j['hasChat'] == true,
    link: (j['link'] as String?) ?? '',
    owner:
        _user(j['owner']) ??
        FliqUser.fromJson(const {'id': '', 'username': ''}),
    rooms: _list(j['rooms']).map(EventRoomInfo.fromJson).toList(),
    crew: _list(j['crew']).map(EventCrewMember.fromJson).toList(),
  );

  final String code;
  final String title;
  final String? description;
  final String category;
  final DateTime startsAt;
  final DateTime? endsAt;
  final String status;
  final String visibility;
  final String registration;
  final int? capacity;
  final int? spotsLeft;
  final int registered;
  final int ticketCoins;
  final bool audienceSpeak;
  final bool questionsReview;
  final String replayAccess;
  final bool hasChat;
  final String link;
  final FliqUser owner;
  final List<EventRoomInfo> rooms;
  final List<EventCrewMember> crew;

  bool get isLive => status == 'live';
  bool get isOver => status == 'ended' || status == 'cancelled';
}

class EventMe {
  const EventMe({
    required this.canWatch,
    required this.canManage,
    this.role,
    this.registrationStatus,
    this.paidCoins = 0,
    this.watchReason,
    this.chatId,
    this.crewInviteRole,
  });

  factory EventMe.fromJson(Map<String, dynamic> j) {
    final reg = j['registration'] is Map
        ? (j['registration'] as Map).cast<String, dynamic>()
        : null;
    final invite = j['crewInvite'] is Map
        ? (j['crewInvite'] as Map).cast<String, dynamic>()
        : null;
    return EventMe(
      role: j['role'] as String?,
      registrationStatus: reg?['status'] as String?,
      paidCoins: _int(reg?['paidCoins']),
      canWatch: j['canWatch'] == true,
      watchReason: j['watchReason'] as String?,
      canManage: j['canManage'] == true,
      chatId: j['chatId'] as String?,
      crewInviteRole: invite?['role'] as String?,
    );
  }

  /// owner | moderator | speaker | camera | null
  final String? role;

  /// registered | pending | declined | cancelled | removed | null
  final String? registrationStatus;
  final int paidCoins;
  final bool canWatch;
  final String? watchReason;
  final bool canManage;
  final String? chatId;

  /// Set while I've been asked to help and haven't answered.
  final String? crewInviteRole;

  bool get hasPlace =>
      registrationStatus == 'registered' || registrationStatus == 'pending';
}

class EventView {
  const EventView({required this.event, required this.me, this.note});

  factory EventView.fromJson(Map<String, dynamic> j) => EventView(
    event: EventDetail.fromJson((j['event'] as Map).cast()),
    me: EventMe.fromJson(
      j['me'] is Map ? (j['me'] as Map).cast() : const <String, dynamic>{},
    ),
    note: j['note'] as String?,
  );

  final EventDetail event;
  final EventMe me;

  /// A message from the server worth showing, like why a ticket wasn't refunded.
  final String? note;
}

class EventPoll {
  const EventPoll({
    required this.id,
    required this.question,
    required this.options,
    required this.status,
    required this.counts,
    required this.total,
    this.myVote,
  });

  factory EventPoll.fromJson(Map<String, dynamic> j) => EventPoll(
    id: (j['id'] as String?) ?? '',
    question: (j['question'] as String?) ?? '',
    options: ((j['options'] as List?) ?? const []).cast<String>(),
    status: (j['status'] as String?) ?? 'open',
    counts: ((j['counts'] as List?) ?? const [])
        .map((e) => (e as num).toInt())
        .toList(),
    total: _int(j['total']),
    myVote: (j['myVote'] as num?)?.toInt(),
  );

  final String id;
  final String question;
  final List<String> options;
  final String status;
  final List<int> counts;
  final int total;
  final int? myVote;

  bool get isOpen => status == 'open';
}

class EventQuestion {
  const EventQuestion({
    required this.id,
    required this.text,
    required this.status,
    required this.upvotes,
    required this.upvoted,
    required this.mine,
    required this.anonymous,
    this.user,
  });

  factory EventQuestion.fromJson(Map<String, dynamic> j) => EventQuestion(
    id: (j['id'] as String?) ?? '',
    text: (j['text'] as String?) ?? '',
    status: (j['status'] as String?) ?? 'visible',
    upvotes: _int(j['upvotes']),
    upvoted: j['upvoted'] == true,
    mine: j['mine'] == true,
    anonymous: j['anonymous'] == true,
    user: _user(j['user']),
  );

  final String id;
  final String text;

  /// pending | visible | answered
  final String status;
  final int upvotes;
  final bool upvoted;
  final bool mine;
  final bool anonymous;
  final FliqUser? user;
}

class EventLiveState {
  const EventLiveState({
    required this.polls,
    required this.questions,
    required this.canManage,
    this.sentForReview = false,
  });

  factory EventLiveState.fromJson(Map<String, dynamic> j) => EventLiveState(
    polls: _list(j['polls']).map(EventPoll.fromJson).toList(),
    questions: _list(j['questions']).map(EventQuestion.fromJson).toList(),
    canManage: j['canManage'] == true,
    sentForReview: j['sentForReview'] == true,
  );

  final List<EventPoll> polls;
  final List<EventQuestion> questions;
  final bool canManage;
  final bool sentForReview;
}

/// A camera angle in an event room: whose video it is, by Agora id.
class EventCamera {
  const EventCamera({required this.uid, required this.label, this.user});

  factory EventCamera.fromJson(Map<String, dynamic> j) => EventCamera(
    uid: _int(j['uid']),
    label: (j['label'] as String?) ?? 'Camera',
    user: _user(j['user']),
  );

  final int uid;
  final String label;
  final FliqUser? user;
}

/// What a LIVE room screen needs to know when the LIVE is an event's room.
class EventRoomContext {
  const EventRoomContext({
    required this.code,
    required this.title,
    required this.roomId,
    required this.roomName,
    required this.rooms,
    required this.cameras,
    required this.canManage,
  });

  static EventRoomContext? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final j = raw.cast<String, dynamic>();
    return EventRoomContext(
      code: (j['code'] as String?) ?? '',
      title: (j['title'] as String?) ?? '',
      roomId: (j['roomId'] as String?) ?? '',
      roomName: (j['roomName'] as String?) ?? '',
      rooms: _list(j['rooms'])
          .map(
            (r) => (
              id: (r['id'] as String?) ?? '',
              name: (r['name'] as String?) ?? '',
              live: r['live'] == true,
              liveStreamId: r['liveStreamId'] as String?,
            ),
          )
          .toList(),
      cameras: _list(j['cameras']).map(EventCamera.fromJson).toList(),
      canManage: j['canManage'] == true,
    );
  }

  final String code;
  final String title;
  final String roomId;
  final String roomName;
  final List<({String id, String name, bool live, String? liveStreamId})> rooms;
  final List<EventCamera> cameras;
  final bool canManage;
}

class EventPerson {
  const EventPerson({
    required this.user,
    required this.status,
    required this.paidCoins,
  });

  factory EventPerson.fromJson(Map<String, dynamic> j) => EventPerson(
    user:
        _user(j['user']) ?? FliqUser.fromJson(const {'id': '', 'username': ''}),
    status: (j['status'] as String?) ?? 'registered',
    paidCoins: _int(j['paidCoins']),
  );

  final FliqUser user;
  final String status;
  final int paidCoins;
}

class EventStats {
  const EventStats(this.raw);
  final Map<String, dynamic> raw;

  int n(String key) => _int(raw[key]);
  List<Map<String, dynamic>> get rooms => _list(raw['rooms']);
  List<Map<String, dynamic>> get polls => _list(raw['polls']);
  Map<String, dynamic> get questions =>
      raw['questions'] is Map ? (raw['questions'] as Map).cast() : const {};
  Map<String, dynamic> get tickets =>
      raw['tickets'] is Map ? (raw['tickets'] as Map).cast() : const {};
  int? get attendanceRate => (raw['attendanceRate'] as num?)?.toInt();
}
