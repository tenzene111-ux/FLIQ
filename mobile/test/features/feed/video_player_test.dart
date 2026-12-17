import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/features/feed/video_page.dart';
import 'package:fliq_mobile/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_server.dart';
import '../../helpers/fake_video_player.dart';
import '../../helpers/in_memory_token_storage.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<FakeFliqServer> _open(WidgetTester tester) async {
  final server = FakeFliqServer();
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
  return server;
}

/// The id of the player that is playing on screen.
int _active(FakeVideoPlayer p) =>
    int.parse(p.calls.lastWhere((c) => c.startsWith('play ')).split(' ')[1]);

Finder _onScreen(String key) => find.byKey(Key(key)).hitTestable().first;

void main() {
  late FakeVideoPlayer player;
  setUp(() {
    player = FakeVideoPlayer.install();
    feedMuted.value = false;
    feedSpeed.value = 1;
  });

  testWidgets('the first video plays by itself and loops', (tester) async {
    await _open(tester);
    final id = _active(player);
    expect(player.looping[id], isTrue);
    expect(find.byKey(const Key('video_progress')), findsWidgets);
  });

  testWidgets('tap pauses and plays again', (tester) async {
    await _open(tester);
    final id = _active(player);
    final center = tester.getCenter(find.byType(VideoPage).hitTestable().first);
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 400)); // past double-tap
    expect(player.calls.last, 'pause $id');
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 400));
    expect(player.calls.last, 'play $id');
  });

  testWidgets('sound button mutes every video', (tester) async {
    await _open(tester);
    final id = _active(player);
    expect(player.volumes[id], 1);
    await tester.tap(_onScreen('video_mute'));
    await _settle(tester);
    expect(feedMuted.value, isTrue);
    expect(player.volumes[id], 0);
    expect(find.byIcon(Icons.volume_off_rounded), findsWidgets);
  });

  testWidgets('long press opens options with playback speed', (tester) async {
    await _open(tester);
    final id = _active(player);
    await tester.longPressAt(
      tester.getCenter(find.byType(VideoPage).hitTestable().first),
    );
    await _settle(tester);
    expect(find.text('Speed'), findsOneWidget);
    await tester.tap(find.byKey(const Key('speed_2.0')));
    await _settle(tester);
    expect(player.speeds[id], 2);
  });

  testWidgets('dragging the progress bar jumps in the video', (tester) async {
    await _open(tester);
    final id = _active(player);
    final bar = _onScreen('video_progress');
    final box = tester.getRect(bar);
    await tester.dragFrom(
      Offset(box.left + 10, box.center.dy),
      Offset(box.width / 2 - 10, 0),
    );
    await _settle(tester);
    final seek = player.calls.lastWhere((c) => c.startsWith('seek $id '));
    final ms = int.parse(seek.split(' ').last);
    expect(ms, inInclusiveRange(4000, 6000));
  });

  testWidgets('wide videos show whole with a Full screen button', (
    tester,
  ) async {
    player.size = const Size(1920, 1080);
    // A phone held upright.
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await _open(tester);
    await tester.tap(_onScreen('video_fullscreen'));
    await _settle(tester);
    expect(find.byType(FullScreenVideo), findsOneWidget);
    await tester.tap(find.byKey(const Key('fullscreen_close')));
    await _settle(tester);
    expect(find.byType(FullScreenVideo), findsNothing);
  });
}
