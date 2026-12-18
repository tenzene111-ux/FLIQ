import 'package:fliq_mobile/features/create/edit_commands.dart';
import 'package:fliq_mobile/features/create/edit_draft.dart';
import 'package:fliq_mobile/features/create/filters.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('filters', () {
    test('Original changes nothing', () {
      final f = filterById('none');
      expect(f.ffmpeg, isNull);
      expect(f.matrix, [
        1,
        0,
        0,
        0,
        0,
        0,
        1,
        0,
        0,
        0,
        0,
        0,
        1,
        0,
        0,
        0,
        0,
        0,
        1,
        0,
      ]);
    });

    test('B&W gives every colour the same mix', () {
      final m = filterById('bw').matrix;
      for (var c = 0; c < 3; c++) {
        expect(m[c], closeTo(m[5 + c], 1e-9));
        expect(m[c], closeTo(m[10 + c], 1e-9));
      }
    });

    test('the same filter becomes an FFmpeg colour mix', () {
      final f = filterById('vintage').ffmpeg!;
      expect(f, startsWith('format=rgb24,colorchannelmixer=rr='));
      expect(f, contains('lutrgb=')); // contrast adds an offset
      expect(filterById('cool').ffmpeg, isNot(contains('lutrgb')));
    });
  });

  test('speeds beyond 0.5x..2x chain atempo', () {
    expect(atempoChain(1), 'anull');
    expect(atempoChain(2), 'atempo=2.000');
    expect(atempoChain(3), 'atempo=2,atempo=1.500');
    expect(atempoChain(0.3), 'atempo=0.5,atempo=0.600');
  });

  test('joining clips adds silence for clips without sound', () {
    final args = joinArgs(
      [
        RecordedClip(path: 'a.mp4', seconds: 3, speed: 2, mirrored: true),
        RecordedClip(path: 'b.mp4', seconds: 2, hasAudio: false),
      ],
      'out.mp4',
      videoCodec: 'h264_mediacodec',
    );
    final graph = args[args.indexOf('-filter_complex') + 1];
    expect(args.where((a) => a == '-i').length, 3);
    expect(args, contains('anullsrc=r=44100:cl=stereo'));
    expect(graph, contains('setpts=(PTS-STARTPTS)/2.000,hflip,'));
    expect(graph, contains('concat=n=2:v=1:a=1'));
    expect(args, containsAllInOrder(['-c:v', 'h264_mediacodec', '-b:v', '6M']));
    expect(args.last, 'out.mp4');
  });

  test('a duet puts the original on the left', () {
    const original = RemixSource(
      videoId: 'v1',
      username: 'karma',
      path: 'orig.mp4',
      seconds: 12,
      hasAudio: true,
    );
    final args = joinArgs(
      [RecordedClip(path: 'a.mp4', seconds: 4)],
      'out.mp4',
      duet: original,
    );
    final graph = args[args.indexOf('-filter_complex') + 1];
    expect(graph, contains('[ov][cv]hstack=inputs=2[v]'));
    expect(graph, contains('crop=360:1280'));
    expect(graph, contains('amix=inputs=2'));
  });

  test('a stitch plays the start of the original first', () {
    const original = RemixSource(
      videoId: 'v1',
      username: 'karma',
      path: 'orig.mp4',
      seconds: 12,
      hasAudio: false,
    );
    final args = joinArgs(
      [RecordedClip(path: 'a.mp4', seconds: 4)],
      'out.mp4',
      stitch: original,
      stitchSeconds: 3,
    );
    final graph = args[args.indexOf('-filter_complex') + 1];
    expect(graph, startsWith('[0:v]trim=0:3.000'));
    expect(graph, contains('[sv][sa][v0][a0]concat=n=2'));
  });

  test('export trims, filters, overlays and mixes the sound', () {
    final d = EditDraft(basePath: 'base.mp4', baseSeconds: 10)
      ..trimStart = 1
      ..trimEnd = 7
      ..filterId = 'warm'
      ..soundPath = 'sound.mp3'
      ..soundVolume = 0.8
      ..originalVolume = 0.4;
    final args = exportArgs(d, 'out.mp4', overlayPng: 'ov.png');
    expect(args.sublist(0, 6), [
      '-ss',
      '1.000',
      '-t',
      '6.000',
      '-i',
      'base.mp4',
    ]);
    final graph = args[args.indexOf('-filter_complex') + 1];
    expect(graph, contains('colorchannelmixer'));
    expect(graph, contains('overlay=0:0'));
    expect(graph, contains('volume=0.400'));
    expect(graph, contains('volume=0.800'));
    expect(graph, contains('amix=inputs=2:duration=first'));
  });

  test('the added sound stays in time with what was recorded', () {
    // Recorded over the sound from 12 s in; then the first 2 s are trimmed.
    final d = EditDraft(basePath: 'base.mp4', baseSeconds: 10)
      ..trimStart = 2
      ..trimEnd = 8
      ..soundPath = 'sound.m4a'
      ..soundStart = 12;
    final args = exportArgs(d, 'out.mp4');
    expect(
      args,
      containsAllInOrder(['-stream_loop', '-1', '-i', 'sound.m4a']),
    );
    final graph = args[args.indexOf('-filter_complex') + 1];
    expect(graph, contains('atrim=14.000:20.000'));
    expect(graph, isNot(contains('afade')));
  });

  test('a sound that starts after the video comes in late', () {
    final d = EditDraft(basePath: 'base.mp4', baseSeconds: 10)
      ..soundPath = 'sound.m4a'
      ..soundStart = -3;
    final graph = soundPartFilter(d);
    expect(graph, startsWith('atrim=0:7.000'));
    expect(graph, contains('adelay=3000|3000'));
  });

  test('fades the sound in and out', () {
    final d = EditDraft(basePath: 'base.mp4', baseSeconds: 10)
      ..soundPath = 'sound.m4a'
      ..soundFadeIn = true
      ..soundFadeOut = true
      ..soundVolume = 1.5;
    final graph = soundPartFilter(d);
    expect(graph, contains('volume=1.500'));
    expect(graph, contains('afade=t=in:st=0.000:d=1.500'));
    expect(graph, contains('afade=t=out:st=8.500:d=1.500'));
  });
}
