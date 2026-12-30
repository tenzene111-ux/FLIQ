import 'dart:typed_data';

import 'package:fliq_mobile/features/create/edit_draft.dart';
import 'package:fliq_mobile/features/create/media_tools.dart';
import 'package:fliq_mobile/features/create/sound_trim.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../helpers/fake_media_tools.dart';

void main() {
  test('waveform bars follow the loudness, loudest = 1', () {
    final pcm = Int16List.fromList([
      ...List.filled(10, 100),
      ...List.filled(10, -1000),
      ...List.filled(10, 500),
      ...List.filled(10, 0),
    ]);
    final bars = waveformBars(pcm, 4);
    expect(bars, [0.1, 1.0, 0.5, 0.0]);
    expect(waveformBars(Int16List(0), 3), [0, 0, 0]);
    expect(waveformBars(pcm, 0), isEmpty);
  });

  test('dragging the window keeps it inside the sound', () {
    // 300 px showing a 60 s sound: 5 px a second; a 15 s window.
    expect(dragStart(10, 50, 300, 60, 15), 20);
    expect(dragStart(10, -500, 300, 60, 15), 0);
    expect(dragStart(40, 500, 300, 60, 15), 45);
    // The whole sound fits: nothing to drag.
    expect(dragStart(0, 100, 300, 10, 15), 0);
  });

  test('sound details from the server', () {
    final s = PickedSound.fromJson({
      'id': 's1',
      'title': 'Beat',
      'artist': 'Pema',
      'audioUrl': 'u',
      'duration': 20,
      'videoCount': 7,
      'isSaved': true,
      'trending': true,
    });
    expect(s.videoCount, 7);
    expect(s.isSaved, isTrue);
    expect(s.trending, isTrue);
    expect(s.copyWith(isSaved: false).isSaved, isFalse);
    expect(s.copyWith(isSaved: false).videoCount, 7);
  });

  testWidgets('Adjust sound: drag the window, see the times, Done', (
    tester,
  ) async {
    SoundCut? cut;
    await tester.pumpWidget(
      Provider<MediaTools>.value(
        value: FakeMediaTools(),
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async => cut = await adjustSound(
                  context,
                  path: '/nowhere/sound.m4a',
                  soundSeconds: 60,
                  length: 15,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Adjust sound'), findsOneWidget);
    expect(find.text('0:00 – 0:15'), findsOneWidget);
    final width = tester.getSize(find.byKey(const Key('sound_waveform'))).width;
    // Drag a quarter of the way: 15 s later.
    await tester.drag(
      find.byKey(const Key('sound_waveform')),
      Offset(width / 4, 0),
    );
    await tester.pump();
    expect(find.byKey(const Key('sound_trim_range')), findsOneWidget);
    await tester.tap(find.byKey(const Key('sound_trim_done')));
    await tester.pumpAndSettle();
    expect(cut, isNotNull);
    expect(cut!.length, 15);
    // The drag starts after a small slop, so allow a little less.
    expect(cut!.start, inInclusiveRange(12, 15.01));
  });
}
