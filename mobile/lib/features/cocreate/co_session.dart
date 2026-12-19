import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../core/auth/fliq_user.dart';
import '../../core/data/cocreate_api.dart';
import '../../core/data/fliq_api.dart';
import '../../core/models/cocreate.dart';
import '../../core/networking/api_client.dart';
import '../../core/networking/api_exception.dart';
import '../../core/realtime/live_updates.dart';
import '../create/draft_json.dart';
import '../create/media_tools.dart';

/// Turns the editor's draft (phone file paths) into the shared edit (links
/// to uploads) and back. Files are uploaded or fetched once and remembered.
class CoMedia {
  CoMedia({required this.upload, required this.tools});

  /// Uploads a file and returns its link.
  final Future<String> Function(UploadFile file) upload;
  final MediaTools tools;

  // Remembered for the whole app session, so a clip is fetched only once.
  static final _toUrl = <String, String>{};
  static final _toPath = <String, String>{};

  static bool _isFileKey(String key) => key.toLowerCase().endsWith('path');

  Future<Object?> _walk(
    Object? v,
    String key,
    Future<String> Function(String) convert,
  ) async {
    if (v is String) return _isFileKey(key) && v.isNotEmpty ? convert(v) : v;
    if (v is List) {
      return [for (final x in v) await _walk(x, key, convert)];
    }
    if (v is Map) {
      return <String, Object?>{
        for (final e in v.entries)
          '${e.key}': await _walk(e.value, '${e.key}', convert),
      };
    }
    return v;
  }

  /// Every phone file in [draft] uploaded; returns the shareable edit.
  Future<Map<String, Object?>> toShared(Map<String, Object?> draft) async =>
      (await _walk(draft, '', _remote)) as Map<String, Object?>;

  /// Every link in [doc] fetched to the phone; returns a draft to edit.
  Future<Map<String, Object?>> toLocal(Map<String, Object?> doc) async =>
      (await _walk(doc, '', _local)) as Map<String, Object?>;

  Future<String> _remote(String value) async {
    if (value.startsWith('http')) return value;
    final known = _toUrl[value];
    if (known != null) return known;
    final file = File(value);
    if (!await file.exists()) return value;
    final url = await upload(
      UploadFile(
        name: value.split('/').last,
        contentType: contentTypeOf(value),
        length: await file.length(),
        open: file.openRead,
      ),
    );
    _toUrl[value] = url;
    _toPath[url] = value;
    return url;
  }

  Future<String> _local(String value) async {
    if (!value.startsWith('http')) return value;
    final known = _toPath[value];
    if (known != null && await File(known).exists()) return known;
    final ext = value.split('?').first.split('.').last;
    final path = await tools.download(value, ext.length <= 4 ? ext : 'mp4');
    _toPath[value] = path;
    _toUrl[path] = value;
    return path;
  }

  static String contentTypeOf(String path) =>
      switch (path.split('.').last.toLowerCase()) {
        'mp4' => 'video/mp4',
        'mov' => 'video/quicktime',
        'webm' => 'video/webm',
        'm4a' => 'audio/mp4',
        'aac' => 'audio/aac',
        'mp3' => 'audio/mpeg',
        'wav' => 'audio/wav',
        'ogg' => 'audio/ogg',
        'png' => 'image/png',
        'gif' => 'image/gif',
        'webp' => 'image/webp',
        _ => 'image/jpeg',
      };

  @visibleForTesting
  static void forget() {
    _toUrl.clear();
    _toPath.clear();
  }
}

enum CoSync { saved, saving, offline, conflict }

/// Keeps one phone's editor in step with a shared project: saves each
/// change (a moment after the last edit), brings in others' changes (live
/// signal or a check every few seconds), and asks when two people changed
/// the same part.
class CoSession extends ChangeNotifier {
  CoSession({
    required this.api,
    required CoProject project,
    required this.media,
    this.live,
    this.checkEvery = const Duration(seconds: 6),
    this.saveAfter = const Duration(milliseconds: 1200),
  }) : _project = project,
       version = project.version,
       _shared = project.doc ?? const {};

  final FliqApi api;
  final CoMedia media;
  final LiveUpdates? live;
  final Duration checkEvery;
  final Duration saveAfter;

  CoProject _project;
  CoProject get project => _project;
  String get id => _project.id;
  bool get isOwner => _project.me.isOwner;
  bool get canEdit => _project.me.canEdit && !_project.published;

  /// Commenters change things on their own phone and send it as a suggestion.
  bool get suggestOnly => !canEdit && _project.me.canComment;

  int version;
  Map<String, Object?> _shared;
  CoSync state = CoSync.saved;
  String? error;
  List<FliqUser> editingNow = const [];

  /// Set by the editor: puts others' changes into the open draft.
  Future<void> Function(Map<String, Object?> localDraft)? onRemote;

  /// Set by the editor: asks which side to keep (path → true keeps mine).
  Future<Map<String, bool>?> Function(List<CoConflict> conflicts)? onConflicts;

  Timer? _check;
  Timer? _save;
  StreamSubscription<LiveSignal>? _signals;
  Map<String, Object?>? _pending;
  String? _lastLocal;
  bool _busy = false;
  bool _closed = false;

  /// The shared edit as a draft on this phone (clips fetched).
  Future<Map<String, Object?>> localDraft() async {
    final local = _asEditorDraft(await media.toLocal(_shared));
    _lastLocal = jsonEncode(local);
    return local;
  }

  void start() {
    _check = Timer.periodic(checkEvery, (_) => checkNow());
    _signals = live?.signals.listen((s) {
      if (s.event == 'project' && s.payload['projectId'] == id) checkNow();
    });
    unawaited(checkNow());
  }

  /// Called by the editor after every change to the draft.
  void localChanged(Map<String, Object?> draft) {
    final text = jsonEncode(draft);
    if (text == _lastLocal) return;
    _lastLocal = text;
    if (!canEdit) return;
    _pending = draft;
    _save?.cancel();
    _save = Timer(saveAfter, () => unawaited(saveNow()));
    if (state != CoSync.saving) {
      state = CoSync.saving;
      notifyListeners();
    }
  }

  /// Saves the latest change now (also used before leaving the editor).
  Future<void> saveNow() async {
    _save?.cancel();
    final draft = _pending;
    if (draft == null || _busy || _closed) return;
    _busy = true;
    _pending = null;
    try {
      final doc = await media.toShared(draft);
      await _send(version, doc);
    } on ApiException catch (e) {
      _pending ??= draft;
      error = e.message;
      state = CoSync.offline;
    } finally {
      _busy = false;
      if (!_closed) notifyListeners();
    }
    if (_pending != null && !_closed && state != CoSync.offline) {
      unawaited(saveNow());
    }
  }

  Future<void> _send(int base, Map<String, Object?> doc) async {
    try {
      final r = await api.saveCoDoc(id, base, doc);
      version = r.version;
      error = null;
      state = CoSync.saved;
      final saved = r.doc ?? doc;
      _shared = saved;
      // Others' changes were merged in: show them too.
      if (r.merged && jsonEncode(saved) != jsonEncode(doc)) {
        await _applyRemote(saved);
      }
    } on CoConflictException catch (c) {
      state = CoSync.conflict;
      notifyListeners();
      final picks = await onConflicts?.call(c.reply.conflicts);
      // Not answered: keep theirs, so nobody's saved work is lost.
      final settled = settleConflicts(
        c.reply.merged,
        c.reply.conflicts,
        picks ?? const {},
      );
      await _send(c.reply.version, settled);
      await _applyRemote(_shared);
    }
  }

  /// Checks for changes others saved (cheap when nothing changed).
  Future<void> checkNow() async {
    if (_busy || _closed) return;
    try {
      final r = await api.coDoc(id, since: version, editing: true);
      editingNow = r.editingNow;
      if (r.changed && r.doc != null && r.version != version) {
        if (_pending != null) {
          // Our change is still to be saved: saving merges theirs in.
          notifyListeners();
          return;
        }
        version = r.version;
        _shared = r.doc!;
        await _applyRemote(_shared);
      }
      if (state == CoSync.offline) {
        state = _pending == null ? CoSync.saved : CoSync.saving;
        if (_pending != null) unawaited(saveNow());
      }
    } on ApiException {
      state = CoSync.offline;
    }
    if (!_closed) notifyListeners();
  }

  /// The draft exactly as the editor writes it, so opening an edit doesn't
  /// count as a change.
  static Map<String, Object?> _asEditorDraft(Map<String, Object?> local) =>
      local['basePath'] is String ? draftToJson(draftFromJson(local)) : local;

  Future<void> _applyRemote(Map<String, Object?> doc) async {
    final local = _asEditorDraft(await media.toLocal(doc));
    _lastLocal = jsonEncode(local);
    await onRemote?.call(local);
  }

  /// Sends the commenter's changes as a suggestion for the editors.
  Future<void> suggest(String note, Map<String, Object?> draft) async {
    final doc = await media.toShared(draft);
    await api.suggestCoChange(id, note: note, baseVersion: version, doc: doc);
  }

  Future<void> comment(String text, {double? atSecond}) =>
      api.addCoComment(id, text, atSecond: atSecond);

  /// Links the posted video to the project (crediting everyone).
  Future<void> publish(String videoId) async {
    _project = await api.publishCoProject(id, videoId);
    notifyListeners();
  }

  Future<void> close() async {
    if (_pending != null) await saveNow();
    _closed = true;
    _check?.cancel();
    _save?.cancel();
    await _signals?.cancel();
  }

  @override
  void dispose() {
    _closed = true;
    _check?.cancel();
    _save?.cancel();
    _signals?.cancel();
    super.dispose();
  }
}
