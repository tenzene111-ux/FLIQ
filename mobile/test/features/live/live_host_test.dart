import 'dart:convert';

import 'package:agora_rtc_engine/agora_rtc_engine.dart';
import 'package:fliq_mobile/core/auth/auth_repository.dart';
import 'package:fliq_mobile/core/auth/auth_state.dart';
import 'package:fliq_mobile/core/data/fliq_api.dart';
import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/core/ui/fliq_theme.dart';
import 'package:fliq_mobile/features/live/go_live_screen.dart';
import 'package:fliq_mobile/features/live/live_camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/fake_live_camera.dart';
import '../../helpers/fake_server.dart';
import '../../helpers/in_memory_token_storage.dart';

// The host's side of a LIVE: seeing the camera first, a clear picture, the
// tools, looking after the chat, and how it went.

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(Key(key)));
  await _settle(tester);
}

Map<String, dynamic> _sent(FakeFliqServer s, String method, String path) =>
    jsonDecode(s.hits(method, path).last.body) as Map<String, dynamic>;

const _stage = {
  'viewerCount': 12,
  'myStatus': 'host',
  'canModerate': true,
  'commentsOn': true,
  'giftsEnabled': true,
  'guestsEnabled': true,
};

Future<FakeLiveCamera> _setup(
  WidgetTester tester,
  FakeFliqServer server, {
  Size size = const Size(400, 860),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final storage = InMemoryTokenStorage('tok-1');
  final client = ApiClient(
    baseUrl: 'http://test/api',
    tokenStorage: storage,
    client: server.client,
  );
  final camera = FakeLiveCamera();
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        Provider<FliqApi>(create: (_) => FliqApi(client)),
        ChangeNotifierProvider<AuthState>(
          create: (_) => AuthState(
            repository: AuthRepository(
              apiClient: client,
              tokenStorage: storage,
            ),
          ),
        ),
      ],
      child: MaterialApp(
        theme: FliqTheme.dark(),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => GoLiveScreen(openCamera: () async => camera),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await _settle(tester);
  return camera;
}

Future<FakeLiveCamera> _goLive(
  WidgetTester tester,
  FakeFliqServer server, {
  Size size = const Size(400, 860),
}) async {
  final camera = await _setup(tester, server, size: size);
  await _tap(tester, 'start_live_button');
  camera.fake.events!.onJoinChannelSuccess!(const RtcConnection(), 0);
  await _settle(tester);
  return camera;
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 5));
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  setUpAll(() async {
    final font = FontLoader('Outfit');
    font.addFont(rootBundle.load('assets/fonts/Outfit-Regular.ttf'));
    await font.load();
  });

  test('a host sends 720p at 30 pictures a second, always upright', () {
    final host = liveQuality(guest: false);
    expect(host.dimensions!.width, 720);
    expect(host.dimensions!.height, 1280);
    expect(host.frameRate, 30);
    expect(host.orientationMode, OrientationMode.orientationModeFixedPortrait);
    expect(host.mirrorMode, VideoMirrorModeType.videoMirrorModeDisabled);
    // A guest's place is small, so they send less.
    expect(liveQuality(guest: true).dimensions!.height, 640);
  });

  testWidgets('the host sees their camera, sets it up, then goes LIVE', (
    tester,
  ) async {
    final server = FakeFliqServer()..liveExtras = {..._stage};
    final camera = await _setup(tester, server);
    expect(find.byKey(const Key('my_camera')), findsOneWidget);
    expect(server.hits('POST', '/live'), isEmpty); // nothing is LIVE yet
    final quality = camera.fake.arg(
      'setVideoEncoderConfiguration',
    ) as VideoEncoderConfiguration;
    expect(quality.dimensions!.height, 1280);

    await _tap(tester, 'setup_mirror');
    expect(
      (camera.fake.arg(
        'setVideoEncoderConfiguration',
      ) as VideoEncoderConfiguration).mirrorMode,
      VideoMirrorModeType.videoMirrorModeEnabled,
    );
    await _tap(tester, 'setup_flip');
    expect(camera.front, isFalse);
    expect(find.byKey(const Key('setup_flash')), findsOneWidget);
    await _tap(tester, 'setup_flash');
    expect(camera.torch, isTrue);
    await _tap(tester, 'setup_flip');
    expect(camera.torch, isFalse);

    await _tap(tester, 'setup_enhance');
    await tester.drag(
      find.byKey(const Key('enhance_smooth')),
      const Offset(60, 0),
    );
    await _settle(tester);
    expect(camera.look.smooth, greaterThan(0));
    expect(camera.fake.arg('setBeautyEffectOptions', 'enabled'), isTrue);
    expect((await LiveLook.load()).smooth, camera.look.smooth); // next time
    await tester.tapAt(const Offset(200, 100));
    await _settle(tester);

    await tester.enterText(
      find.byKey(const Key('live_title_field')),
      'Archery in Paro',
    );
    await _tap(tester, 'setup_guests');
    await _tap(tester, 'topic_Dance');
    await _tap(tester, 'start_live_button');
    final started = _sent(server, 'POST', '/live');
    expect(started['title'], 'Archery in Paro');
    expect(started['category'], 'Dance');
    expect(started['guestsEnabled'], isFalse);
    expect(started['commentsOn'], isTrue);

    // The same camera goes on in the room, and isn't closed by the setup.
    expect(find.byKey(const Key('leave_live_button')), findsOneWidget);
    expect(find.byKey(const Key('my_camera')), findsOneWidget);
    expect(camera.fake.calls.containsKey('joinChannel'), isTrue);
    expect(camera.fake.calls.containsKey('release'), isFalse);
    await _close(tester);
    expect(camera.fake.calls.containsKey('release'), isTrue);
  });

  testWidgets('leaving the setup turns the camera off', (tester) async {
    final server = FakeFliqServer();
    final camera = await _setup(tester, server);
    await tester.tap(find.bySemanticsLabel('Close'));
    await _settle(tester);
    expect(camera.fake.calls.containsKey('release'), isTrue);
    expect(server.hits('POST', '/live'), isEmpty);
  });

  testWidgets('the picture stays put when the keyboard opens', (tester) async {
    final server = FakeFliqServer()..liveExtras = {..._stage};
    await _goLive(tester, server);
    final picture = find.byKey(const Key('my_camera'));
    final before = tester.getRect(picture);
    expect(before.height, 860);
    tester.view.viewInsets = const FakeViewPadding(bottom: 320);
    await _settle(tester);
    expect(tester.getRect(picture), before);
    expect(
      tester.getRect(find.byType(TextField)).bottom,
      lessThanOrEqualTo(860 - 320),
    );
    await _close(tester);
  });

  testWidgets('camera off and pause, and back again', (tester) async {
    final server = FakeFliqServer()..liveExtras = {..._stage};
    final camera = await _goLive(tester, server);
    await _tap(tester, 'host_tools_button');
    await _tap(tester, 'camera_off');
    expect(camera.fake.arg('muteLocalVideoStream'), isTrue);
    expect(find.text('Your camera is off'), findsOneWidget);
    await _tap(tester, 'camera_back_on');
    expect(find.byKey(const Key('my_camera')), findsOneWidget);

    await _tap(tester, 'host_tools_button');
    await _tap(tester, 'pause_live');
    expect(camera.fake.arg('muteLocalVideoStream'), isTrue);
    expect(camera.fake.arg('muteLocalAudioStream'), isTrue);
    expect(find.text('Your LIVE is paused'), findsOneWidget);
    await _tap(tester, 'camera_back_on');
    expect(camera.fake.arg('muteLocalVideoStream'), isFalse);
    expect(camera.fake.arg('muteLocalAudioStream'), isFalse);
    await _close(tester);
  });

  testWidgets('a weak connection is shown', (tester) async {
    final server = FakeFliqServer()..liveExtras = {..._stage};
    final camera = await _goLive(tester, server);
    camera.fake.events!.onNetworkQuality!(
      const RtcConnection(),
      0,
      QualityType.qualityVbad,
      QualityType.qualityGood,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byIcon(Icons.signal_cellular_alt_1_bar), findsOneWidget);
    expect(find.textContaining('Your internet is weak'), findsOneWidget);
    await _close(tester);
  });

  testWidgets('settings change while LIVE, and moderators are added', (
    tester,
  ) async {
    final server = FakeFliqServer()..liveExtras = {..._stage};
    await _goLive(tester, server);
    await _tap(tester, 'live_settings_button');
    await _tap(tester, 'slow_10');
    expect(_sent(server, 'PATCH', '/live/live9/settings'), {
      'slowModeSeconds': 10,
    });
    await tester.enterText(
      find.byKey(const Key('blocked_word_field')),
      'spoiler',
    );
    await _tap(tester, 'add_blocked_word');
    expect(server.liveSettings['blockedKeywords'], ['spoiler']);
    expect(find.text('spoiler'), findsOneWidget);
    await _tap(tester, 'settings_comments');
    expect(server.liveSettings['commentsOn'], isFalse);
    await tester.tapAt(const Offset(200, 20));
    await _settle(tester);

    await _tap(tester, 'host_tools_button');
    await _tap(tester, 'moderators_button');
    await tester.enterText(find.byKey(const Key('moderator_field')), '@maya');
    await _tap(tester, 'add_moderator');
    expect(server.liveModerators, ['maya']);
    expect(find.text('@maya'), findsOneWidget);
    await _close(tester);
  });

  testWidgets('the host pins and removes comments', (tester) async {
    final server = FakeFliqServer()..liveExtras = {..._stage};
    for (final (i, text) in ['hello all', 'rude words'].indexed) {
      server.liveEvents.add({
        'id': 'c$i',
        'type': 'chat',
        'userId': 'id-maya',
        'username': 'maya',
        'text': text,
      });
    }
    await _goLive(tester, server);
    await tester.pump(const Duration(seconds: 2));
    Finder line(String text) => find.textContaining(text, findRichText: true);
    await tester.longPress(line('hello all'));
    await _settle(tester);
    await _tap(tester, 'comment_pin');
    expect(_sent(server, 'POST', '/live/live9/pin'), {'eventId': 'c0'});
    server.liveExtras = {
      ..._stage,
      'pinned': {'id': 'c0', 'username': 'maya', 'text': 'hello all'},
    };
    await tester.pump(const Duration(seconds: 6));
    await _settle(tester);
    expect(find.byKey(const Key('pinned_comment')), findsOneWidget);

    await tester.longPress(line('rude words'));
    await _settle(tester);
    await _tap(tester, 'comment_remove');
    expect(server.hits('DELETE', '/live/live9/chat/c1'), hasLength(1));
    expect(line('rude words'), findsNothing);
    await _close(tester);
  });

  testWidgets('guests stand beside the host, below the header', (tester) async {
    final server = FakeFliqServer()
      ..liveExtras = {
        ..._stage,
        'seats': [
          for (final (i, n) in ['maya', 'tashi', 'pema'].indexed)
            {'user': userJson(id: 'id-$n', username: n), 'uid': 20 + i},
        ],
      };
    await _goLive(tester, server);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    final host = tester.getRect(find.byKey(const Key('my_camera')));
    final header = tester.getRect(find.byKey(const Key('leave_live_button')));
    expect(host.top, greaterThan(header.bottom));
    expect(host.width, greaterThan(250));
    final last = tester.getRect(find.text('@pema'));
    expect(last.left, greaterThan(host.right));
    expect(last.bottom, lessThanOrEqualTo(host.bottom + 1));
    await _close(tester);
  });

  testWidgets('ending shows how it went and lets the camera go', (
    tester,
  ) async {
    final server = FakeFliqServer()..liveExtras = {..._stage};
    final camera = await _goLive(tester, server);
    await _tap(tester, 'leave_live_button');
    await tester.tap(find.widgetWithText(FilledButton, 'End LIVE'));
    await _settle(tester);
    expect(find.byKey(const Key('live_end_view')), findsOneWidget);
    expect(find.text('2500 coins'), findsOneWidget);
    expect(find.text('1:02:05'), findsOneWidget);
    expect(camera.fake.calls.containsKey('release'), isTrue);
    await _tap(tester, 'live_end_done');
    expect(find.text('open'), findsOneWidget);
    await _close(tester);
  });

  testWidgets('everything fits on a small phone', (tester) async {
    final server = FakeFliqServer()
      ..liveExtras = {
        ..._stage,
        'pinned': {'id': 'c0', 'username': 'maya', 'text': 'hello all'},
      };
    await _goLive(tester, server, size: const Size(320, 568));
    await _tap(tester, 'host_tools_button');
    await tester.tapAt(const Offset(160, 20));
    await _settle(tester);
    tester.view.viewInsets = const FakeViewPadding(bottom: 260);
    await _settle(tester);
    expect(tester.takeException(), isNull);
    await _close(tester);
  });
}
