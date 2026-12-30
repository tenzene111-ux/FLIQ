import 'dart:ui';

import '../../core/models/caption.dart';
import 'edit_draft.dart';

/// The editor's draft as JSON, for undo/redo and saved drafts.

double _d(Object? v, [double or = 0]) => (v as num?)?.toDouble() ?? or;

Map<String, Object?> draftToJson(EditDraft d) => {
  'basePath': d.basePath,
  'baseSeconds': d.baseSeconds,
  'baseHasAudio': d.baseHasAudio,
  'clips': [
    for (final c in d.clips)
      {
        'path': c.path,
        'seconds': c.seconds,
        'speed': c.speed,
        'hasAudio': c.hasAudio,
        'mirrored': c.mirrored,
        'cutStart': c.cutStart,
        'cutEnd': c.cutEnd,
      },
  ],
  'transition': d.transition,
  'stitchSeconds': d.stitchSeconds,
  'filterId': d.filterId,
  'hd': d.hd,
  'effectId': d.effectId,
  'beauty': d.beauty,
  'trimStart': d.trimStart,
  'trimEnd': d.trimEnd,
  'texts': [
    for (final t in d.texts)
      {
        'id': t.id,
        'text': t.text,
        'x': t.x,
        'y': t.y,
        'color': t.color.toARGB32(),
        'background': t.background,
        'scale': t.scale,
        'start': t.start,
        'end': t.end,
        'ttsPath': t.ttsPath,
        'ttsVoice': t.ttsVoice,
      },
  ],
  'stickers': [
    for (final s in d.stickers)
      {
        'id': s.id,
        'emoji': s.emoji,
        'x': s.x,
        'y': s.y,
        'scale': s.scale,
        'start': s.start,
        'end': s.end,
      },
  ],
  'sound': d.sound == null
      ? null
      : {
          'id': d.sound!.id,
          'title': d.sound!.title,
          'artist': d.sound!.artist,
          'audioUrl': d.sound!.audioUrl,
          'coverUrl': d.sound!.coverUrl,
          'duration': d.sound!.seconds,
        },
  'soundPath': d.soundPath,
  'originalVolume': d.originalVolume,
  'soundVolume': d.soundVolume,
  'soundStart': d.soundStart,
  'soundFadeIn': d.soundFadeIn,
  'soundFadeOut': d.soundFadeOut,
  'voicePath': d.voicePath,
  'voiceVolume': d.voiceVolume,
  'voiceEffect': d.voiceEffect,
  'captions': [for (final c in d.captions) c.toJson()],
  'captionsFrom': d.captionsFrom,
  'duetOf': _remix(d.duetOf),
  'stitchOf': _remix(d.stitchOf),
};

Map<String, Object?>? _remix(RemixSource? r) => r == null
    ? null
    : {
        'videoId': r.videoId,
        'username': r.username,
        'path': r.path,
        'seconds': r.seconds,
        'hasAudio': r.hasAudio,
      };

RemixSource? _remixFrom(Object? j) => j is Map
    ? RemixSource(
        videoId: j['videoId'] as String? ?? '',
        username: j['username'] as String? ?? '',
        path: j['path'] as String? ?? '',
        seconds: _d(j['seconds']),
        hasAudio: j['hasAudio'] as bool? ?? true,
      )
    : null;

EditDraft draftFromJson(Map<String, Object?> j) {
  final d = EditDraft(
    basePath: j['basePath'] as String? ?? '',
    baseSeconds: _d(j['baseSeconds'], 1),
  );
  applyDraftJson(d, j);
  return d;
}

/// Puts [j] into [d] in place (undo/redo keep the same draft object).
void applyDraftJson(EditDraft d, Map<String, Object?> j) {
  d
    ..basePath = j['basePath'] as String? ?? d.basePath
    ..baseSeconds = _d(j['baseSeconds'], d.baseSeconds)
    ..baseHasAudio = j['baseHasAudio'] as bool? ?? true
    ..clips = [
      for (final c in (j['clips'] as List? ?? const []).whereType<Map>())
        RecordedClip(
          path: c['path'] as String? ?? '',
          seconds: _d(c['seconds'], 1),
          speed: _d(c['speed'], 1),
          hasAudio: c['hasAudio'] as bool? ?? true,
          mirrored: c['mirrored'] as bool? ?? false,
          cutStart: _d(c['cutStart']),
          cutEnd: (c['cutEnd'] as num?)?.toDouble(),
        ),
    ]
    ..transition = j['transition'] as String? ?? 'none'
    ..stitchSeconds = _d(j['stitchSeconds'], 5)
    ..filterId = j['filterId'] as String? ?? 'none'
    ..hd = j['hd'] as bool? ?? false
    ..effectId = j['effectId'] as String? ?? 'none'
    ..beauty = (j['beauty'] as num?)?.toInt() ?? 0
    ..trimStart = _d(j['trimStart'])
    ..trimEnd = _d(j['trimEnd'], d.baseSeconds)
    ..soundPath = j['soundPath'] as String?
    ..originalVolume = _d(j['originalVolume'], 1)
    ..soundVolume = _d(j['soundVolume'], 1)
    ..soundStart = _d(j['soundStart'])
    ..soundFadeIn = j['soundFadeIn'] as bool? ?? false
    ..soundFadeOut = j['soundFadeOut'] as bool? ?? false
    ..voicePath = j['voicePath'] as String?
    ..voiceVolume = _d(j['voiceVolume'], 1)
    ..voiceEffect = j['voiceEffect'] as String? ?? 'none'
    ..captions = CaptionSegment.listFrom(j['captions'])
    ..captionsFrom = _d(j['captionsFrom'])
    ..duetOf = _remixFrom(j['duetOf'])
    ..stitchOf = _remixFrom(j['stitchOf']);
  final sound = j['sound'];
  d.sound = sound is Map
      ? PickedSound.fromJson(Map<String, dynamic>.from(sound))
      : null;
  d.texts
    ..clear()
    ..addAll([
      for (final t in (j['texts'] as List? ?? const []).whereType<Map>())
        TextLayer(
          id: t['id'] as String? ?? 't',
          text: t['text'] as String? ?? '',
          x: _d(t['x'], 0.5),
          y: _d(t['y'], 0.4),
          color: Color((t['color'] as num?)?.toInt() ?? 0xFFFFFFFF),
          background: t['background'] as bool? ?? false,
          scale: _d(t['scale'], 1),
          start: _d(t['start']),
          end: (t['end'] as num?)?.toDouble(),
          ttsPath: t['ttsPath'] as String?,
          ttsVoice: t['ttsVoice'] as String?,
        ),
    ]);
  d.stickers
    ..clear()
    ..addAll([
      for (final s in (j['stickers'] as List? ?? const []).whereType<Map>())
        StickerLayer(
          id: s['id'] as String? ?? 's',
          emoji: s['emoji'] as String? ?? '✨',
          x: _d(s['x'], 0.5),
          y: _d(s['y'], 0.5),
          scale: _d(s['scale'], 1),
          start: _d(s['start']),
          end: (s['end'] as num?)?.toDouble(),
        ),
    ]);
}

/// Undo/redo: snapshots of the draft as JSON text.
class DraftHistory {
  DraftHistory(this._current);

  String _current;
  final List<String> _past = [];
  final List<String> _future = [];
  static const limit = 60;

  bool get canUndo => _past.isNotEmpty;
  bool get canRedo => _future.isNotEmpty;

  /// Remembers [now] if it's different from the last snapshot.
  bool record(String now) {
    if (now == _current) return false;
    _past.add(_current);
    if (_past.length > limit) _past.removeAt(0);
    _future.clear();
    _current = now;
    return true;
  }

  String? undo() {
    if (_past.isEmpty) return null;
    _future.add(_current);
    _current = _past.removeLast();
    return _current;
  }

  String? redo() {
    if (_future.isEmpty) return null;
    _past.add(_current);
    _current = _future.removeLast();
    return _current;
  }
}
