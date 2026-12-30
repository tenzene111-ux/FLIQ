import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fliq_mobile/core/models/live.dart';
import 'package:fliq_mobile/features/live/gift_fx.dart';
import 'package:fliq_mobile/features/live/gift_video.dart';

import '../../helpers/fake_video_player.dart';

LiveChatEvent gift(
  String id, {
  String user = 'maya',
  String giftId = 'rose',
  String name = 'Rose',
  int tier = 1,
  int quantity = 1,
  String? animationUrl,
  int? coins,
}) => LiveChatEvent.fromJson({
  'id': id,
  'type': 'gift',
  'userId': 'u-$user',
  'username': user,
  'avatarUrl': null,
  'giftId': giftId,
  'giftName': name,
  'giftEmoji': '🌹',
  'giftTier': tier,
  'quantity': quantity,
  'giftCoins': coins,
  'giftAnimationUrl': animationUrl,
  'createdAt': DateTime.now().millisecondsSinceEpoch,
});

Future<GiftFxController> pumpLayer(WidgetTester tester) async {
  final controller = GiftFxController();
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SizedBox.expand(child: GiftFxLayer(controller: controller)),
      ),
    ),
  );
  return controller;
}

void main() {
  testWidgets('repeated small gifts stack into a combo', (tester) async {
    final fx = await pumpLayer(tester);
    fx.push(gift('1'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('sent Rose'), findsOneWidget);
    expect(find.text('x1'), findsOneWidget);

    fx.push(gift('2'));
    fx.push(gift('3', quantity: 2));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('gift_lane')), findsOneWidget);
    expect(find.text('x4'), findsOneWidget);
    expect(find.byKey(const Key('gift_fullscreen')), findsNothing);

    // Banners leave after a few seconds.
    await tester.pump(const Duration(seconds: 4));
    expect(find.byKey(const Key('gift_lane')), findsNothing);
  });

  testWidgets('banners and full-screen gifts show the coins', (tester) async {
    final fx = await pumpLayer(tester);
    fx.push(gift('1', coins: 10));
    fx.push(gift('2', coins: 10));
    fx.push(gift('3', user: 'pema', name: 'Rocket', tier: 3, coins: 12500));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('20'), findsOneWidget); // the combo's total
    expect(
      find.descendant(
        of: find.byKey(const Key('gift_card_coins')),
        matching: find.text('12,500'),
      ),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('different senders get their own banners, two at most', (
    tester,
  ) async {
    final fx = await pumpLayer(tester);
    fx.push(gift('1', user: 'a'));
    fx.push(gift('2', user: 'b'));
    fx.push(gift('3', user: 'c'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('gift_lane')), findsNWidgets(2));
    expect(find.text('a'), findsNothing);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('a medium gift pops up over the video', (tester) async {
    final fx = await pumpLayer(tester);
    fx.push(gift('1', giftId: 'star', name: 'Star', tier: 2));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('gift_medium')), findsOneWidget);
    expect(find.byKey(const Key('gift_fullscreen')), findsNothing);
    await tester.pump(const Duration(seconds: 4));
    expect(find.byKey(const Key('gift_medium')), findsNothing);
  });

  testWidgets('legendary gifts fill the screen one at a time with the sender', (
    tester,
  ) async {
    final fx = await pumpLayer(tester);
    fx.push(
      gift(
        '1',
        user: 'tashi',
        giftId: 'dragon',
        name: 'Thunder Dragon',
        tier: 4,
      ),
    );
    fx.push(gift('2', user: 'pema', giftId: 'rocket', name: 'Rocket', tier: 3));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byKey(const Key('gift_fullscreen')), findsOneWidget);
    expect(find.text('tashi sent Thunder Dragon'), findsOneWidget);

    // After the dragon's 5.5 s, the rocket plays next, with its own sender.
    await tester.pump(const Duration(seconds: 6));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const Key('gift_fullscreen')), findsOneWidget);
    expect(find.text('tashi sent Thunder Dragon'), findsNothing);
    expect(find.text('pema sent Rocket'), findsOneWidget);

    await tester.pump(const Duration(seconds: 4));
    expect(find.byKey(const Key('gift_fullscreen')), findsNothing);
  });

  testWidgets('a gift video holds the screen until it ends', (tester) async {
    final player = FakeVideoPlayer.install();
    GiftVideo.skipShader = true;
    addTearDown(() => GiftVideo.skipShader = false);
    final fx = await pumpLayer(tester);
    fx.push(
      gift('1', name: 'Dragon', tier: 4, animationUrl: 'https://x.test/d.mp4'),
    );
    fx.push(gift('2', user: 'pema', name: 'Rocket', tier: 3));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(player.calls, contains('play 0'));
    expect(find.text('maya sent Dragon'), findsOneWidget);

    // Longer than a legendary gift's usual 5.5 s.
    await tester.pump(const Duration(seconds: 8));
    expect(find.byType(GiftVideo), findsOneWidget);

    player.complete(0);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(GiftVideo), findsNothing);
    expect(find.byKey(const Key('gift_fullscreen')), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    expect(find.byKey(const Key('gift_fullscreen')), findsNothing);
  });

  testWidgets('a gift video that cannot play shows the built-in effect', (
    tester,
  ) async {
    // No shader filters in ordinary widget tests, like on an older phone.
    FakeVideoPlayer.install();
    final fx = await pumpLayer(tester);
    fx.push(
      gift('1', name: 'Dragon', tier: 4, animationUrl: 'https://x.test/d.mp4'),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(GiftVideo), findsNothing);
    expect(find.text('maya sent Dragon'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    expect(find.byKey(const Key('gift_fullscreen')), findsNothing);
  });

  testWidgets('reduce motion keeps only the side banner', (tester) async {
    final fx = await pumpLayer(tester);
    fx.reduceMotion = true;
    fx.push(gift('1', tier: 4));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('gift_lane')), findsOneWidget);
    expect(find.byKey(const Key('gift_fullscreen')), findsNothing);
    await tester.pump(const Duration(seconds: 4));
  });
}
