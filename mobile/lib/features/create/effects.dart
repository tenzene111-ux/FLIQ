/// Video effects and beauty, made with FFmpeg filters that the phone's
/// FFmpeg (an LGPL build) includes. They're applied when the video is made;
/// the editor can render a short preview first.
class VideoEffect {
  const VideoEffect(this.id, this.label, this.emoji, this._graph);
  final String id;
  final String label;
  final String emoji;

  /// Filter graph from [input] to [output] (labels like "[fv]"), or null.
  final String Function(String input, String output)? _graph;

  String? graph(String input, String output) => _graph?.call(input, output);
}

String _chain(String i, String o, String filters) => '$i$filters$o';

final videoEffects = <VideoEffect>[
  const VideoEffect('none', 'None', '⭕', null),
  VideoEffect(
    'vhs',
    'VHS',
    '📼',
    (i, o) => _chain(
      i,
      o,
      'rgbashift=rh=-4:bh=4,noise=alls=14:allf=t,vignette=angle=PI/5',
    ),
  ),
  VideoEffect(
    'glitch',
    'Glitch',
    '👾',
    (i, o) => _chain(i, o, 'rgbashift=rh=-10:gv=6:bh=8:edge=wrap'),
  ),
  VideoEffect(
    'dream',
    'Dream',
    '☁️',
    (i, o) =>
        '${i}split[dr_a][dr_b];[dr_b]gblur=sigma=14[dr_c];'
        '[dr_a][dr_c]blend=all_mode=screen:all_opacity=0.55$o',
  ),
  VideoEffect(
    'trail',
    'Trail',
    '🌠',
    (i, o) => _chain(i, o, 'lagfun=decay=0.94'),
  ),
  VideoEffect(
    'ghost',
    'Ghost',
    '👻',
    (i, o) => _chain(i, o, "tmix=frames=6:weights='1 1 1 1 1 1'"),
  ),
  VideoEffect(
    'mirror',
    'Mirror',
    '🪞',
    (i, o) =>
        '${i}crop=iw/2:ih:0:0,split[mi_a][mi_b];[mi_b]hflip[mi_c];'
        '[mi_a][mi_c]hstack$o',
  ),
  VideoEffect(
    'shake',
    'Shake',
    '🫨',
    (i, o) => _chain(
      i,
      o,
      "crop=w=iw-40:h=ih-40:x='20+20*sin(t*37)':y='20+20*cos(t*29)',"
      // Back to the size it was before the crop (720p or 1080p).
      'scale=iw+40:ih+40',
    ),
  ),
  VideoEffect(
    'comic',
    'Comic',
    '🖍️',
    (i, o) => _chain(i, o, 'edgedetect=mode=colormix:high=0.12:low=0.04'),
  ),
  VideoEffect('negative', 'Negative', '🌗', (i, o) => _chain(i, o, 'negate')),
  VideoEffect(
    'spotlight',
    'Spotlight',
    '🔦',
    (i, o) => _chain(i, o, 'vignette=angle=PI/3.2'),
  ),
];

VideoEffect videoEffectById(String id) =>
    videoEffects.firstWhere((e) => e.id == id, orElse: () => videoEffects[0]);

/// Beauty: smoother skin (an edge-keeping blur), a little brighter and
/// warmer, with detail sharpened back. [level] is 0 (off) to 3.
String? beautyFilter(int level) {
  if (level <= 0) return null;
  final l = level.clamp(1, 3);
  const sigmaS = [0, 4, 7, 10];
  const sigmaR = [0, 0.06, 0.09, 0.12];
  const bright = [0, 0.15, 0.3, 0.45];
  return 'bilateral=sigmaS=${sigmaS[l]}:sigmaR=${sigmaR[l]},'
      'hue=b=${bright[l]}:s=1.05,'
      'unsharp=5:5:0.4';
}
