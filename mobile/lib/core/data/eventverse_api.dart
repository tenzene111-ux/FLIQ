import '../models/event.dart';
import '../models/live.dart';
import 'fliq_api.dart';

/// FLIQ EVENTVERSE calls (/api/eventverse).
extension EventverseApi on FliqApi {
  Future<List<EventCard>> events({String tab = 'upcoming'}) async {
    final j = await client.get('/eventverse', query: {'tab': tab});
    return ((j['events'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => EventCard.fromJson(e.cast()))
        .toList();
  }

  Future<List<EventCard>> eventsOf(String username) async {
    final j = await client.get('/eventverse/on/user/$username');
    return ((j['events'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => EventCard.fromJson(e.cast()))
        .toList();
  }

  Future<EventView> event(String code, {String? key}) async =>
      EventView.fromJson(
        await client.get(
          '/eventverse/$code',
          query: {if (key != null && key.isNotEmpty) 'k': key},
        ),
      );

  Future<EventView> createEvent(Map<String, Object?> body) async =>
      EventView.fromJson(await client.post('/eventverse', body: body));

  Future<EventView> updateEvent(String code, Map<String, Object?> body) async =>
      EventView.fromJson(await client.patch('/eventverse/$code', body: body));

  Future<EventView> cancelEvent(String code) async =>
      EventView.fromJson(await client.post('/eventverse/$code/cancel'));

  Future<EventView> endEvent(String code) async =>
      EventView.fromJson(await client.post('/eventverse/$code/end'));

  Future<EventView> registerForEvent(String code, {String? key}) async =>
      EventView.fromJson(
        await client.post(
          '/eventverse/$code/register',
          body: {if (key != null && key.isNotEmpty) 'k': key},
        ),
      );

  Future<EventView> leaveEvent(String code) async =>
      EventView.fromJson(await client.delete('/eventverse/$code/register'));

  Future<EventView> answerEventCrew(
    String code, {
    required bool accept,
  }) async => EventView.fromJson(
    await client.post(
      '/eventverse/$code/crew/answer',
      body: {'accept': accept},
    ),
  );

  Future<List<EventPerson>> eventPeople(String code) async {
    final j = await client.get('/eventverse/$code/people');
    return ((j['people'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => EventPerson.fromJson(e.cast()))
        .toList();
  }

  Future<List<EventPerson>> setEventPerson(
    String code,
    String username,
    String status,
  ) async {
    final j = await client.patch(
      '/eventverse/$code/people/$username',
      body: {'status': status},
    );
    return ((j['people'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => EventPerson.fromJson(e.cast()))
        .toList();
  }

  /// Opens one of the event's rooms as a LIVE room (its host only).
  Future<LiveRoom> startEventRoom(String code, String roomId) async {
    final j = await client.post('/eventverse/$code/rooms/$roomId/start');
    return LiveRoom.fromJson((j['stream'] as Map).cast());
  }

  /// A LIVE room by id (an event room that is live).
  Future<LiveRoom> liveRoomById(String id) async {
    final j = await client.get('/live/$id');
    return LiveRoom.fromJson((j['stream'] as Map).cast());
  }

  Future<void> eventPresence(String code, String roomId) =>
      client.post('/eventverse/$code/rooms/$roomId/presence');

  Future<EventView> setEventReplay(
    String code,
    String roomId,
    String? videoId,
  ) async => EventView.fromJson(
    await client.post(
      '/eventverse/$code/rooms/$roomId/replay',
      body: {'videoId': videoId},
    ),
  );

  Future<void> eventReplayViewed(String code, String roomId) =>
      client.post('/eventverse/$code/rooms/$roomId/replay-view');

  Future<EventLiveState> eventLive(String code, {String? roomId}) async =>
      EventLiveState.fromJson(
        await client.get(
          '/eventverse/$code/live',
          query: {if (roomId != null) 'room': roomId},
        ),
      );

  Future<EventLiveState> startEventPoll(
    String code,
    String question,
    List<String> options, {
    String? roomId,
  }) async => EventLiveState.fromJson(
    await client.post(
      '/eventverse/$code/polls',
      body: {'question': question, 'options': options, 'roomId': roomId},
    ),
  );

  Future<EventLiveState> setEventPoll(
    String code,
    String pollId,
    String status,
  ) async => EventLiveState.fromJson(
    await client.patch(
      '/eventverse/$code/polls/$pollId',
      body: {'status': status},
    ),
  );

  Future<EventLiveState> voteEventPoll(
    String code,
    String pollId,
    int option,
  ) async => EventLiveState.fromJson(
    await client.post(
      '/eventverse/$code/polls/$pollId/vote',
      body: {'option': option},
    ),
  );

  Future<EventLiveState> askEventQuestion(
    String code,
    String text, {
    bool anonymous = false,
    String? roomId,
  }) async => EventLiveState.fromJson(
    await client.post(
      '/eventverse/$code/questions',
      body: {'text': text, 'anonymous': anonymous, 'roomId': roomId},
    ),
  );

  Future<EventLiveState> upvoteEventQuestion(String code, String id) async =>
      EventLiveState.fromJson(
        await client.post('/eventverse/$code/questions/$id/upvote'),
      );

  Future<EventLiveState> setEventQuestion(
    String code,
    String id,
    String status,
  ) async => EventLiveState.fromJson(
    await client.patch(
      '/eventverse/$code/questions/$id',
      body: {'status': status},
    ),
  );

  Future<EventStats> eventStats(String code) async {
    final j = await client.get('/eventverse/$code/stats');
    return EventStats((j['stats'] as Map?)?.cast() ?? const {});
  }

  /// When a LIVE is one of an event's rooms: its rooms and cameras.
  Future<EventRoomContext?> eventForLive(String liveStreamId) async {
    final j = await client.get('/eventverse/room/$liveStreamId');
    return EventRoomContext.fromJson(j['event']);
  }
}
