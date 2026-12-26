import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:fliq_mobile/core/auth/auth_repository.dart';
import 'package:fliq_mobile/core/auth/auth_state.dart';
import 'package:fliq_mobile/core/auth/fliq_user.dart';
import 'package:fliq_mobile/core/data/fliq_api.dart';
import 'package:fliq_mobile/core/models/inbox.dart';
import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/features/calls/call_screen.dart';
import 'package:fliq_mobile/features/inbox/chat_screen.dart';
import 'package:fliq_mobile/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../helpers/fake_server.dart';
import '../../helpers/in_memory_token_storage.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

class _FakeEngine implements CallEngine {
  final joined = <CallPass>[];
  bool left = false;
  bool muted = false;
  final _remote = StreamController<bool>.broadcast();

  void otherJoins() => _remote.add(true);

  @override
  Stream<bool> get remote => _remote.stream;

  @override
  Future<bool> join(CallPass pass, {required bool video}) async {
    joined.add(pass);
    return true;
  }

  @override
  Future<void> leave() async => left = true;

  @override
  Future<void> setMuted(bool muted) async => this.muted = muted;

  @override
  Future<void> renew(String token) async {}

  @override
  Future<void> setSpeaker(bool on) async {}

  @override
  Future<void> setCamera(bool on) async {}

  @override
  Future<void> switchCamera() async {}

  @override
  Widget? localView() => null;

  @override
  Widget? remoteView() => null;

  @override
  Future<void> listenToMic(void Function(Uint8List pcm)? onPcm) async {}

  @override
  Future<void> duckOther(bool duck) async {}
}

Widget _wrap(FakeFliqServer server, Widget home, {CallEngine? engine}) {
  final storage = InMemoryTokenStorage('tok-1');
  final client = ApiClient(
    baseUrl: 'http://test/api',
    tokenStorage: storage,
    client: server.client,
  );
  final auth = AuthState(
    repository: AuthRepository(apiClient: client, tokenStorage: storage),
  )..user = FliqUser(id: 'u1', username: 'alice', displayName: 'Alice');
  return MultiProvider(
    providers: [
      Provider<FliqApi>.value(value: FliqApi(client)),
      ChangeNotifierProvider<AuthState>.value(value: auth),
      if (engine != null)
        Provider<CallEngine Function()>.value(value: () => engine),
    ],
    child: MaterialApp(home: home),
  );
}

const _bobChat = ChatScreen(
  conversationId: 'conv1',
  title: 'Bob',
  username: 'bob',
);

void main() {
  testWidgets('call someone from a chat and hang up', (tester) async {
    final server = FakeFliqServer();
    final engine = _FakeEngine();
    await tester.pumpWidget(_wrap(server, _bobChat, engine: engine));
    await _settle(tester);

    await tester.tap(find.byKey(const Key('chat_call_voice')));
    await _settle(tester);
    final body = jsonDecode(
      server.hits('POST', '/conversations/conv1/calls').single.body,
    );
    expect(body['type'], 'voice');
    expect(engine.joined.single.channel, 'c1');
    expect(find.text('Ringing…'), findsOneWidget);

    engine.otherJoins();
    await _settle(tester);
    expect(find.text('0:00'), findsOneWidget);

    await tester.tap(find.byKey(const Key('call_mute')));
    await tester.pump();
    expect(engine.muted, isTrue);

    await tester.tap(find.byKey(const Key('call_end')));
    await _settle(tester);
    expect(server.hits('POST', '/calls/c1/end'), hasLength(1));
    expect(engine.left, isTrue);
    await tester.pump(const Duration(seconds: 1));
    await _settle(tester);
    expect(find.byType(CallScreen), findsNothing);
  });

  testWidgets('an incoming call can be answered', (tester) async {
    final server = FakeFliqServer();
    server.call['type'] = 'video';
    final engine = _FakeEngine();
    const call = CallInfo(
      id: 'c1',
      conversationId: 'conv1',
      callerId: 'id-bob',
      type: 'video',
      status: 'ringing',
    );
    await tester.pumpWidget(
      _wrap(
        server,
        const CallScreen(call: call, peerName: 'Bob'),
        engine: engine,
      ),
    );
    await _settle(tester);
    expect(find.text('Incoming video call'), findsOneWidget);

    await tester.tap(find.byKey(const Key('call_accept')));
    await _settle(tester);
    expect(server.hits('POST', '/calls/c1/answer'), hasLength(1));
    expect(engine.joined, hasLength(1));
    expect(find.byKey(const Key('call_end')), findsOneWidget);
    expect(find.byKey(const Key('call_camera')), findsOneWidget);

    await tester.tap(find.byKey(const Key('call_end')));
    await tester.pump(const Duration(seconds: 1));
    await _settle(tester);
  });

  testWidgets('declining stops the ringing', (tester) async {
    final server = FakeFliqServer();
    const call = CallInfo(
      id: 'c1',
      conversationId: 'conv1',
      callerId: 'id-bob',
      type: 'voice',
      status: 'ringing',
    );
    await tester.pumpWidget(
      _wrap(
        server,
        const CallScreen(call: call, peerName: 'Bob'),
        engine: _FakeEngine(),
      ),
    );
    await _settle(tester);
    await tester.tap(find.byKey(const Key('call_decline')));
    await _settle(tester);
    expect(server.hits('POST', '/calls/c1/decline'), hasLength(1));
    expect(find.text('Declined'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    await _settle(tester);
  });

  testWidgets('auto-delete timer is set from the chat menu', (tester) async {
    final server = FakeFliqServer();
    await tester.pumpWidget(_wrap(server, _bobChat));
    await _settle(tester);

    await tester.tap(find.byKey(const Key('chat_more')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('chat_timer')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('timer_3600')));
    await _settle(tester);

    final body = jsonDecode(
      server.hits('POST', '/conversations/conv1/auto-delete').single.body,
    );
    expect(body['seconds'], 3600);
    expect(find.byKey(const Key('chat_timer_icon')), findsOneWidget);
  });

  testWidgets('hold send to schedule a message, then cancel it', (
    tester,
  ) async {
    final server = FakeFliqServer();
    await tester.pumpWidget(_wrap(server, _bobChat));
    await _settle(tester);

    await tester.enterText(find.byKey(const Key('chat_input')), 'Good morning');
    await tester.pump();
    await tester.longPress(find.byKey(const Key('chat_send')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('schedule_1h')));
    await _settle(tester);

    expect(server.scheduled.single['text'], 'Good morning');
    expect(server.hits('POST', '/conversations/conv1/messages'), isEmpty);
    expect(find.text('1 scheduled message'), findsOneWidget);

    await tester.tap(find.byKey(const Key('scheduled_bar')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('cancel_s1')));
    await _settle(tester);
    expect(server.hits('DELETE', '/scheduled/s1'), hasLength(1));
    expect(find.byKey(const Key('scheduled_bar')), findsNothing);
  });

  testWidgets('channel subscribers read but cannot post', (tester) async {
    final server = FakeFliqServer();
    server.chatDetails
      ..['isGroup'] = true
      ..['isChannel'] = true
      ..['name'] = 'News'
      ..['myRole'] = 'member'
      ..['members'] = [
        {...userJson(), 'role': 'member', 'isMe': true},
        {...userJson(id: 'id-bob', username: 'bob'), 'role': 'owner'},
      ];
    await tester.pumpWidget(
      _wrap(
        server,
        const ChatScreen(conversationId: 'conv1', title: 'News', isGroup: true),
      ),
    );
    await _settle(tester);
    expect(find.byKey(const Key('channel_readonly')), findsOneWidget);
    expect(find.byKey(const Key('chat_input')), findsNothing);
    expect(find.text('2 subscribers'), findsOneWidget);
    expect(find.byKey(const Key('chat_call_voice')), findsNothing);
  });

  testWidgets('start a channel and find channels to join', (tester) async {
    final server = FakeFliqServer()
      ..channels.add({
        'id': 'ch9',
        'name': 'Thimphu Eats',
        'subscriberCount': 120,
        'joined': false,
      });
    final storage = InMemoryTokenStorage('tok-1');
    await tester.pumpWidget(
      FliqApp(
        tokenStorage: storage,
        apiClient: ApiClient(
          baseUrl: 'http://test/api',
          tokenStorage: storage,
          client: server.client,
        ),
      ),
    );
    await _settle(tester);
    await tester.tap(find.byKey(const Key('inbox_tab')));
    await _settle(tester);

    await tester.tap(find.byKey(const Key('new_message_button')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('find_channels')));
    await _settle(tester);
    expect(find.text('Thimphu Eats'), findsOneWidget);
    await tester.tap(find.byKey(const Key('join_ch9')));
    await _settle(tester);
    expect(server.hits('POST', '/channels/ch9/join'), hasLength(1));
    await tester.pageBack();
    await _settle(tester);
    await tester.pageBack();
    await _settle(tester);

    await tester.tap(find.byKey(const Key('new_message_button')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('new_channel')));
    await _settle(tester);
    await tester.enterText(find.byKey(const Key('channel_name')), 'My news');
    await tester.pump();
    await tester.tap(find.byKey(const Key('channel_create')));
    await _settle(tester);
    final body = jsonDecode(
      server.hits('POST', '/conversations/channel').single.body,
    );
    expect(body['name'], 'My news');
  });
}
