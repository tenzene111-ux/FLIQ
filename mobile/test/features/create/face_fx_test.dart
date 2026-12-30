import 'dart:io';
import 'dart:ui' as ui;

import 'package:fliq_mobile/features/create/camera_screen.dart';
import 'package:fliq_mobile/features/create/effects.dart';
import 'package:fliq_mobile/features/create/face_fx.dart';
import 'package:fliq_mobile/features/create/live_look.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

FacePoint _f(double t, double cx) =>
    FacePoint(t: t, cx: cx, cy: 0.4, w: 0.3, h: 0.36);

void main() {
  test('stickers sit on the face', () {
    final shades = arStickerById('shades');
    final p = shades.placeOn(_f(0, 0.5));
    expect(p.x, 0.5);
    expect(p.y, closeTo(0.4 - 0.18 + 0.4 * 0.36, 1e-9));
    expect(p.w, closeTo(0.3 * 0.95, 1e-9));
    expect(arStickerById('nope').isNone, isTrue);
    for (final s in arStickers.skip(1)) {
      expect(s.isNone, isFalse, reason: s.id);
    }
  });

  test('commands slide between face points and hide when no face', () {
    final track = [_f(0, 0.3), _f(0.5, 0.5), const FacePoint.none(1.0)];
    final cmds = arCommands(track, arStickerById('shades')).split('\n');
    expect(cmds, hasLength(3));
    expect(cmds[0], startsWith('0.0000 overlay@ar x '));
    expect(cmds[0], contains("'W*((0.3000)+(0.2000)*(t-0.0000)/0.5000)-w/2'"));
    expect(cmds[1], contains("'W*((0.5000)+(0.0000)"));
    expect(cmds[2], "1.0000 overlay@ar x '-10000', overlay@ar y '-10000';");
    for (final c in cmds) {
      expect(c.endsWith(';'), isTrue);
    }
  });

  test('sticker width is the middle face size; thinning keeps changes', () {
    final track = [
      for (var i = 0; i < 30; i++)
        FacePoint(t: i * 0.033, cx: 0.5, cy: 0.4, w: 0.2 + i * 0.01, h: 0.3),
    ];
    expect(
      arStickerWidth(track, arStickerById('crown')),
      closeTo((0.2 + 15 * 0.01) * 0.8, 1e-9),
    );
    expect(
      arStickerWidth(const [FacePoint.none(0)], arStickerById('crown')),
      0,
    );
    final thin = thinTrack([...track, const FacePoint.none(0.99)]);
    expect(thin.length, lessThan(track.length));
    expect(thin.last.found, isFalse);
  });

  test('bake args overlay the sticker on the clip', () {
    final a = arBakeArgs(
      input: 'in.mp4',
      stickerPng: 's.png',
      commandsPath: 'c.txt',
      widthFraction: 0.3,
      out: 'o.mp4',
      videoCodec: 'mpeg4',
    );
    final g = a[a.indexOf('-filter_complex') + 1];
    expect(g, contains("scale2ref=w='main_w*0.3000'"));
    expect(g, contains('sendcmd=f=c.txt'));
    expect(g, contains('overlay@ar='));
    expect(
      a,
      containsAllInOrder(['-loop', '1', '-framerate', '30', '-i', 's.png']),
    );
    expect(a.last, 'o.mp4');
  });

  testWidgets('sticker PNGs are drawn and the painter draws on a face', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('ar');
    await tester.runAsync(() async {
      for (final s in arStickers.skip(1)) {
        final path = '${dir.path}/${s.id}.png';
        await writeStickerPng(s, path, width: 64);
        expect(File(path).lengthSync(), greaterThan(60), reason: s.id);
      }
    });
    final rec = ui.PictureRecorder();
    ArPainter(
      face: _f(0, 0.5),
      sticker: arStickerById('crown'),
      mirrored: true,
    ).paint(Canvas(rec), const Size(100, 200));
    rec.endRecording().dispose();
    expect(
      ArPainter(face: null, sticker: arStickerById('crown')).shouldRepaint(
        ArPainter(face: _f(0, 0.5), sticker: arStickerById('crown')),
      ),
      isTrue,
    );
  });

  testWidgets('every live look builds', (tester) async {
    for (final e in videoEffects) {
      for (final b in [0, 2]) {
        await tester.pumpWidget(
          MaterialApp(
            home: liveLook(
              build: () => const ColoredBox(color: Colors.teal),
              effectId: e.id,
              beauty: b,
            ),
          ),
        );
        expect(tester.takeException(), isNull, reason: '${e.id} $b');
      }
    }
  });

  testWidgets('camera has live effects, beauty and face filters', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const MaterialApp(home: CameraScreen()));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('tool_live_effects')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('live_beauty')), findsOneWidget);
    final strip = find
        .ancestor(
          of: find.byKey(const Key('live_effect_none')),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.tap(find.byKey(const Key('live_effect_vhs')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('live_effect_later')), findsNothing);
    await tester.dragUntilVisible(
      find.byKey(const Key('live_effect_trail')),
      strip,
      const Offset(-120, 0),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('live_effect_trail')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('live_effect_later')), findsOneWidget);

    await tester.tap(find.byKey(const Key('tool_faces')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('live_beauty')), findsNothing);
    expect(find.byKey(const Key('ar_shades')), findsOneWidget);
    await tester.tap(find.byKey(const Key('ar_shades')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
