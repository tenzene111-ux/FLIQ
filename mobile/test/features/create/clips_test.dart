import 'dart:io';

import 'package:fliq_mobile/features/create/camera_screen.dart' show PickVideo;
import 'package:fliq_mobile/features/create/clips_screen.dart';
import 'package:fliq_mobile/features/create/edit_commands.dart';
import 'package:fliq_mobile/features/create/edit_draft.dart';
import 'package:fliq_mobile/features/create/media_tools.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../helpers/fake_media_tools.dart';

String _graph(List<String> args) => args[args.indexOf('-filter_complex') + 1];

void main() {
  group('joinArgs', () {
    final clips = [
      RecordedClip(path: 'a.mp4', seconds: 3),
      RecordedClip(
        path: 'b.mp4',
        seconds: 3,
        speed: 2,
        cutStart: 0.5,
        cutEnd: 2.5,
      ),
      RecordedClip(path: 'c.mp4', seconds: 3),
    ];

    test('a trimmed clip keeps only its part', () {
      final g = _graph(joinArgs(clips, 'out.mp4'));
      expect(g, contains('[1:v]trim=0.500:2.500,setpts=(PTS-STARTPTS)/2.000'));
      expect(g, contains('[1:a]atrim=0.500:2.500,asetpts'));
      expect(clips[1].finalSeconds, 1);
      expect(g, contains('concat=n=3'));
    });

    test('a transition overlaps each pair of clips', () {
      final g = _graph(joinArgs(clips, 'out.mp4', transition: 'fade'));
      expect(g, isNot(contains('concat')));
      // Clip 2 is 1 s long, so each change lasts 0.4 s.
      expect(
        g,
        contains('[v0][v1]xfade=transition=fade:duration=0.400:offset=2.600'),
      );
      expect(g, contains('[xv1][v2]xfade=transition=fade'));
      expect(g, contains('offset=3.200[cv]'));
      expect(g, contains('[xa1][a2]acrossfade=d=0.400[ca]'));
    });

    test('one clip with a transition is a plain join', () {
      final g = _graph(
        joinArgs(clips.sublist(0, 1), 'out.mp4', transition: 'zoom'),
      );
      expect(g, contains('concat=n=1'));
    });
  });

  testWidgets('edit clips: speed, delete, add, transition, done', (
    tester,
  ) async {
    final tools = FakeMediaTools(seconds: 4);
    final a = await tools.tempPath('mp4');
    final b = await tools.tempPath('mp4');
    final added = await tools.tempPath('mp4');
    for (final p in [a, b, added]) {
      File(p).writeAsBytesSync(List.filled(16, 0));
    }
    final draft = EditDraft(basePath: a, baseSeconds: 6)
      ..clips = [
        RecordedClip(path: a, seconds: 3),
        RecordedClip(path: b, seconds: 3),
      ];
    JoinedVideo? result;
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<MediaTools>.value(value: tools),
          Provider<PickVideo>.value(value: (_) async => XFile(added)),
        ],
        child: MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async => result = await Navigator.of(context)
                  .push<JoinedVideo>(
                    MaterialPageRoute(
                      builder: (_) => ClipsScreen(draft: draft),
                    ),
                  ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Clip 2'), findsOneWidget);

    // Clip 1 at 2x.
    await tester.tap(find.text('Clip 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('clip_speed_2.0')));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(10, 10)); // close the sheet
    await tester.pumpAndSettle();
    expect(find.textContaining('2.0x'), findsOneWidget);

    // Delete clip 2, add one from the gallery.
    await tester.tap(find.text('Clip 2'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('clip_delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('clips_add')));
    await tester.pumpAndSettle();
    expect(find.text('Clip 2'), findsOneWidget);

    await tester.tap(find.byKey(const Key('transition_fade')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('clips_done')));
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();

    final cmd = tools.runs.last;
    expect(cmd, containsAllInOrder(['-i', a, '-i', added]));
    expect(cmd.join(' '), contains('xfade=transition=fade'));
    expect(cmd.join(' '), contains('setpts=(PTS-STARTPTS)/2.000'));
    expect(result?.seconds, 4);
    expect(draft.clips.map((c) => c.path), [a, added]);
    expect(draft.transition, 'fade');
  });
}
