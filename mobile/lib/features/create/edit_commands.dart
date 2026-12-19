import 'edit_draft.dart';
import 'effects.dart';
import 'filters.dart';
import 'voice.dart';

/// FFmpeg commands for the camera and editor. Pure functions, so they can be
/// checked in tests without a phone.

const outW = 720;
const outH = 1280;

/// HD (1080p) size, used when the creator turns HD on.
const hdW = 1080;
const hdH = 1920;
const _audioFmt =
    'aresample=44100,aformat=sample_fmts=fltp:channel_layouts=stereo';

String _n(double v) => v.toStringAsFixed(3);

/// atempo only takes 0.5..2, so bigger changes are chained.
String atempoChain(double speed) {
  if ((speed - 1).abs() < 0.001) return 'anull';
  final parts = <String>[];
  var s = speed;
  while (s > 2) {
    parts.add('atempo=2');
    s /= 2;
  }
  while (s < 0.5) {
    parts.add('atempo=0.5');
    s /= 0.5;
  }
  parts.add('atempo=${_n(s)}');
  return parts.join(',');
}

String _fit(int w, int h) =>
    'scale=$w:$h:force_original_aspect_ratio=increase,crop=$w:$h,setsar=1';

/// Encoder settings for the phone: [videoCodec] is the hardware encoder
/// (h264_mediacodec on Android, h264_videotoolbox on iPhone) or mpeg4.
List<String> encodeArgs(String videoCodec, String out, {bool hd = false}) => [
  '-c:v',
  videoCodec,
  if (videoCodec == 'mpeg4') ...[
    '-q:v',
    '2',
  ] else ...[
    '-b:v',
    hd ? '12M' : '8M',
  ],
  '-pix_fmt',
  'yuv420p',
  '-r',
  '30',
  '-c:a',
  'aac',
  '-b:a',
  '192k',
  '-movflags',
  '+faststart',
  '-y',
  out,
];

/// Joins the recorded [clips] into one 720x1280 video with a sound track,
/// applying each clip's speed. A duet puts [duet] on the left; a stitch
/// plays the first [stitchSeconds] of [stitch] before the clips.
List<String> joinArgs(
  List<RecordedClip> clips,
  String out, {
  String videoCodec = 'mpeg4',
  RemixSource? duet,
  RemixSource? stitch,
  double stitchSeconds = 5,
  String transition = 'none',
  bool hd = false,
}) {
  final fw = hd ? hdW : outW;
  final fh = hd ? hdH : outH;
  final inputs = <String>[];
  final graph = <String>[];
  var index = 0;
  final w = duet == null ? fw : fw ~/ 2;

  // Each part (a stitch's start, then the clips): video + audio, with
  // silent audio when a part has none.
  final vl = <String>[];
  final al = <String>[];
  final lens = <double>[];
  if (stitch != null) {
    final s = stitchSeconds.clamp(0.5, stitch.seconds);
    inputs.addAll(['-i', stitch.path]);
    final v = index++;
    graph.add(
      '[$v:v]trim=0:${_n(s)},setpts=PTS-STARTPTS,${_fit(fw, fh)},fps=30,format=yuv420p[sv]',
    );
    if (stitch.hasAudio) {
      graph.add('[$v:a]atrim=0:${_n(s)},asetpts=PTS-STARTPTS,$_audioFmt[sa]');
    } else {
      inputs.addAll(_silence(s));
      graph.add('[${index++}:a]$_audioFmt[sa]');
    }
    vl.add('[sv]');
    al.add('[sa]');
    lens.add(s.toDouble());
  }
  for (var i = 0; i < clips.length; i++) {
    final c = clips[i];
    inputs.addAll(['-i', c.path]);
    final v = index++;
    final flip = c.mirrored ? 'hflip,' : '';
    final cut = c.isCut ? 'trim=${_n(c.cutStart)}:${_n(c.cutEnd)},' : '';
    final acut = c.isCut ? 'atrim=${_n(c.cutStart)}:${_n(c.cutEnd)},' : '';
    graph.add(
      '[$v:v]${cut}setpts=(PTS-STARTPTS)/${_n(c.speed)},$flip${_fit(w, fh)},fps=30,format=yuv420p[v$i]',
    );
    if (c.hasAudio) {
      graph.add(
        '[$v:a]${acut}asetpts=PTS-STARTPTS,${atempoChain(c.speed)},$_audioFmt[a$i]',
      );
    } else {
      inputs.addAll(_silence(c.finalSeconds));
      graph.add('[${index++}:a]$_audioFmt[a$i]');
    }
    vl.add('[v$i]');
    al.add('[a$i]');
    lens.add(c.finalSeconds);
  }

  final xfade = clipTransitionById(transition).xfade;
  double total;
  if (xfade == null || vl.length < 2) {
    graph.add(
      '${[for (var i = 0; i < vl.length; i++) '${vl[i]}${al[i]}'].join()}'
      'concat=n=${vl.length}:v=1:a=1[cv][ca]',
    );
    total = lens.fold<double>(0, (t, l) => t + l);
  } else {
    // Each change overlaps the two parts by [d] seconds.
    final shortest = lens.reduce((a, b) => a < b ? a : b);
    final d = (shortest / 2).clamp(0.1, 0.4);
    var v = vl[0];
    var a = al[0];
    var length = lens[0];
    for (var k = 1; k < vl.length; k++) {
      final last = k == vl.length - 1;
      final nv = last ? '[cv]' : '[xv$k]';
      final na = last ? '[ca]' : '[xa$k]';
      graph.add(
        '$v${vl[k]}xfade=transition=$xfade:duration=${_n(d)}:offset=${_n(length - d)}$nv',
      );
      graph.add('$a${al[k]}acrossfade=d=${_n(d)}$na');
      length += lens[k] - d;
      v = nv;
      a = na;
    }
    total = length;
  }

  if (duet == null) {
    return [
      ...inputs,
      '-filter_complex',
      graph.join(';'),
      '-map',
      '[cv]',
      '-map',
      '[ca]',
      ...encodeArgs(videoCodec, out, hd: hd),
    ];
  }

  // Duet: the original on the left, the new video on the right.
  inputs.addAll(['-i', duet.path]);
  final o = index++;
  graph.add(
    '[$o:v]trim=0:${_n(total)},setpts=PTS-STARTPTS,${_fit(w, fh)},fps=30,format=yuv420p[ov]',
  );
  graph.add('[ov][cv]hstack=inputs=2[v]');
  if (duet.hasAudio) {
    graph.add('[$o:a]atrim=0:${_n(total)},asetpts=PTS-STARTPTS,$_audioFmt[oa]');
    graph.add('[ca][oa]amix=inputs=2:duration=first:normalize=0[a]');
  } else {
    graph.add('[ca]anull[a]');
  }
  return [
    ...inputs,
    '-filter_complex',
    graph.join(';'),
    '-map',
    '[v]',
    '-map',
    '[a]',
    '-t',
    _n(total),
    ...encodeArgs(videoCodec, out, hd: hd),
  ];
}

List<String> _silence(double seconds) => [
  '-f',
  'lavfi',
  '-t',
  _n(seconds),
  '-i',
  'anullsrc=r=44100:cl=stereo',
];

/// The finished video: trim, filter, text and stickers ([overlayPng], a
/// transparent 720x1280 picture), the picked sound and the volumes.
/// A picture laid over the video from [start] to [end] seconds of the
/// finished video ([end] null = to the end).
class TimedOverlay {
  const TimedOverlay(this.path, {this.start = 0, this.end});
  final String path;
  final double start;
  final double? end;
}

/// Text and stickers grouped by when they show, so each group is one picture.
List<
  ({
    double start,
    double? end,
    List<TextLayer> texts,
    List<StickerLayer> stickers,
  })
>
overlayGroups(EditDraft d) {
  final keys = <String>[];
  final groups =
      <
        String,
        ({
          double start,
          double? end,
          List<TextLayer> texts,
          List<StickerLayer> stickers,
        })
      >{};
  String key(double start, double? end) =>
      '${_n(start)}-${end == null ? '' : _n(end)}';
  ({
    double start,
    double? end,
    List<TextLayer> texts,
    List<StickerLayer> stickers,
  })
  group(double start, double? end) {
    final k = key(start, end);
    return groups.putIfAbsent(k, () {
      keys.add(k);
      return (
        start: start,
        end: end,
        texts: <TextLayer>[],
        stickers: <StickerLayer>[],
      );
    });
  }

  for (final s in d.stickers) {
    group(s.start, s.end).stickers.add(s);
  }
  for (final t in d.texts) {
    group(t.start, t.end).texts.add(t);
  }
  return [for (final k in keys) groups[k]!];
}

String? _enable(double start, double? end) {
  if (start <= 0.001 && end == null) return null;
  if (end == null) return "gte(t\\,${_n(start)})";
  return "between(t\\,${_n(start)}\\,${_n(end)})";
}

List<String> exportArgs(
  EditDraft d,
  String out, {
  String videoCodec = 'mpeg4',
  String? overlayPng,
  List<TimedOverlay> overlays = const [],
}) {
  final inputs = <String>[
    '-ss',
    _n(d.trimStart),
    '-t',
    _n(d.seconds),
    '-i',
    d.basePath,
  ];
  final graph = <String>[];
  final video = _looks(d, graph);
  var next = 1;
  var shown = video;
  final all = [if (overlayPng != null) TimedOverlay(overlayPng), ...overlays];
  for (var i = 0; i < all.length; i++) {
    final o = all[i];
    inputs.addAll(['-i', o.path]);
    final when = _enable(o.start, o.end);
    final enable = when == null ? '' : ':enable=$when';
    graph.add('$shown[${next++}:v]overlay=0:0:format=auto$enable[ov$i]');
    shown = '[ov$i]';
  }
  if (all.isNotEmpty) {
    graph.add('${shown}format=yuv420p[ovf]');
    shown = '[ovf]';
  }
  if (d.hd) {
    graph.add('${shown}scale=$hdW:$hdH,setsar=1[hdv]');
    shown = '[hdv]';
  }
  graph.add('${shown}null[v]');

  final effect = voiceEffectById(d.voiceEffect).ffmpeg;
  final fx = effect == null ? '' : ',$effect';
  final mix = <String>['[a0]'];
  graph.add('[0:a]$_audioFmt$fx,volume=${_n(d.originalVolume)}[a0]');
  final voice = d.voicePath;
  if (voice != null) {
    inputs.addAll(['-i', voice]);
    graph.add(
      '[${next++}:a]atrim=0:${_n(d.seconds)},asetpts=PTS-STARTPTS,'
      '$_audioFmt$fx,volume=${_n(d.voiceVolume)}[av]',
    );
    mix.add('[av]');
  }
  // Text read aloud, each from when its text appears.
  var spoken = 0;
  for (final t in d.texts) {
    final tts = t.ttsPath;
    if (tts == null || t.start >= d.seconds) continue;
    inputs.addAll(['-i', tts]);
    final ms = (t.start * 1000).round();
    graph.add('[${next++}:a]$_audioFmt,adelay=$ms|$ms,volume=1.2[at$spoken]');
    mix.add('[at${spoken++}]');
  }
  final sound = d.soundPath;
  if (sound != null) {
    // Repeats if it's shorter than the video; plays the chosen part, in
    // time with what was recorded over it.
    inputs.addAll(['-stream_loop', '-1', '-i', sound]);
    graph.add('[${next++}:a]${soundPartFilter(d)}[a1]');
    mix.add('[a1]');
  }
  graph.add(
    mix.length == 1
        ? '[a0]anull[a]'
        // A limiter stops loud parts crackling when the voice and the sound
        // add up past full volume.
        : '${mix.join()}amix=inputs=${mix.length}:duration=first:normalize=0,'
              'alimiter=limit=0.95:level=0[a]',
  );
  return [
    ...inputs,
    '-filter_complex',
    graph.join(';'),
    '-map',
    '[v]',
    '-map',
    '[a]',
    '-t',
    _n(d.seconds),
    ...encodeArgs(videoCodec, out, hd: d.hd),
  ];
}

/// The added sound's filters in the finished video: the part from
/// [EditDraft.soundOffset] (coming in late when that is below zero), its
/// volume, and any fade in or out.
String soundPartFilter(EditDraft d) {
  final len = d.seconds;
  final offset = d.soundOffset;
  final parts = <String>[];
  if (offset >= 0) {
    parts.add('atrim=${_n(offset)}:${_n(offset + len)}');
    parts.add('asetpts=PTS-STARTPTS');
  } else {
    final late = -offset;
    parts.add('atrim=0:${_n((len - late).clamp(0.1, len))}');
    parts.add('asetpts=PTS-STARTPTS');
    final ms = (late * 1000).round();
    parts.add('adelay=$ms|$ms');
  }
  parts.add(_audioFmt);
  parts.add('volume=${_n(d.soundVolume)}');
  final fade = (len / 4).clamp(0.1, 1.5);
  if (d.soundFadeIn) {
    final from = offset < 0 ? -offset : 0.0;
    parts.add('afade=t=in:st=${_n(from)}:d=${_n(fade)}');
  }
  if (d.soundFadeOut) {
    parts.add('afade=t=out:st=${_n(len - fade)}:d=${_n(fade)}');
  }
  return parts.join(',');
}

/// Beauty, then the colour filter, then the effect, on input 0's video.
/// Adds to [graph] and returns the label of the result.
String _looks(EditDraft d, List<String> graph) {
  var video = '[0:v]';
  final beauty = beautyFilter(d.beauty);
  if (beauty != null) {
    graph.add('$video$beauty[bv]');
    video = '[bv]';
  }
  final filter = filterById(d.filterId).ffmpeg;
  if (filter != null) {
    graph.add('$video$filter,format=yuv420p[fv]');
    video = '[fv]';
  }
  final effect = videoEffectById(d.effectId).graph(video, '[ev]');
  if (effect != null) {
    graph.add(effect);
    graph.add('[ev]format=yuv420p[ev2]');
    video = '[ev2]';
  }
  return video;
}

/// A quick, small preview of the look (beauty, filter, effect): the first
/// [seconds] of the trimmed video at 360x640, without sound.
List<String> looksPreviewArgs(
  EditDraft d,
  String out, {
  double seconds = 3,
  String videoCodec = 'mpeg4',
}) {
  final graph = <String>[];
  final video = _looks(d, graph);
  graph.add('${video}scale=360:640,format=yuv420p[v]');
  final length = seconds.clamp(0.5, d.seconds);
  return [
    '-ss',
    _n(d.trimStart),
    '-t',
    _n(length),
    '-i',
    d.basePath,
    '-filter_complex',
    graph.join(';'),
    '-map',
    '[v]',
    '-an',
    '-t',
    _n(length),
    ...encodeArgs(videoCodec, out),
  ];
}

/// A photo turned into a [seconds]-long 1080x1920 (720x1280 without [hd]) clip with a slow zoom
/// ("Ken Burns"), for templates. No sound track (the join adds silence).
List<String> photoClipArgs(
  String photo,
  String out,
  double seconds, {
  String videoCodec = 'mpeg4',
  bool hd = true,
}) {
  final frames = (seconds * 30).round().clamp(1, 900);
  final w = hd ? hdW : outW;
  final h = hd ? hdH : outH;
  return [
    '-i',
    photo,
    '-filter_complex',
    '[0:v]scale=$w:$h:force_original_aspect_ratio=increase,'
        'crop=$w:$h,setsar=1,'
        "zoompan=z='min(zoom+0.0015,1.2)':x='iw/2-(iw/zoom/2)':"
        "y='ih/2-(ih/zoom/2)':d=$frames:s=${w}x$h:fps=30,"
        'format=yuv420p[v]',
    '-map',
    '[v]',
    '-an',
    '-t',
    _n(seconds),
    ...encodeArgs(videoCodec, out, hd: hd),
  ];
}

/// The editor's current sound (the trimmed video's own sound plus any
/// voice-over), small and mono, to send for auto captions.
List<String> captionAudioArgs(EditDraft d, String out) {
  final voice = d.voicePath;
  return [
    '-ss',
    _n(d.trimStart),
    '-t',
    _n(d.seconds),
    '-i',
    d.basePath,
    if (voice != null) ...['-i', voice],
    if (voice != null) ...[
      '-filter_complex',
      '[0:a]$_audioFmt[a0];[1:a]atrim=0:${_n(d.seconds)},asetpts=PTS-STARTPTS,'
          '$_audioFmt[a1];[a0][a1]amix=inputs=2:duration=first:normalize=0[a]',
      '-map',
      '[a]',
    ] else
      '-vn',
    '-ac',
    '1',
    '-ar',
    '16000',
    '-c:a',
    'aac',
    '-b:a',
    '48k',
    '-y',
    out,
  ];
}

/// The longest sound someone can upload, in seconds.
const maxSoundSeconds = 60;

/// Turns a song file or a video's audio into an AAC sound (.m4a) to upload:
/// no picture, stereo 44.1 kHz, the [seconds] from [start] (at most
/// [maxSoundSeconds]).
List<String> soundExtractArgs(
  String input,
  String out, {
  double start = 0,
  double seconds = maxSoundSeconds * 1.0,
}) => [
  '-y',
  if (start > 0) ...['-ss', _n(start)],
  '-i',
  input,
  '-vn',
  '-t',
  _n(seconds.clamp(1, maxSoundSeconds).toDouble()),
  '-c:a',
  'aac',
  '-b:a',
  '192k',
  '-ac',
  '2',
  '-ar',
  '44100',
  '-movflags',
  '+faststart',
  out,
];

/// A cover picture from [seconds] into the video.
List<String> coverArgs(String video, String out, {double seconds = 0.5}) => [
  '-ss',
  _n(seconds),
  '-i',
  video,
  '-frames:v',
  '1',
  '-vf',
  'scale=720:-2',
  '-q:v',
  '2',
  '-y',
  out,
];
