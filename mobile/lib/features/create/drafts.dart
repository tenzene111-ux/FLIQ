import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import 'draft_json.dart';
import 'edit_draft.dart';

/// A draft saved on the phone, as listed in Drafts.
class SavedDraft {
  const SavedDraft({
    required this.id,
    required this.savedAt,
    required this.seconds,
    this.coverPath,
  });
  final String id;
  final DateTime savedAt;
  final double seconds;
  final String? coverPath;
}

/// Saves unfinished videos on the phone (not uploaded anywhere).
abstract class DraftStore {
  /// Saves [d] (as [id], or a new draft) and returns its id. [makeCover]
  /// writes a cover picture to the path it's given.
  Future<String> save(
    EditDraft d, {
    String? id,
    Future<void> Function(String coverPath)? makeCover,
  });

  /// Newest first.
  Future<List<SavedDraft>> list();
  Future<EditDraft?> load(String id);
  Future<void> delete(String id);
}

/// From a Provider in tests, the app's documents folder on phones.
DraftStore draftStoreOf(BuildContext context) {
  try {
    return Provider.of<DraftStore>(context, listen: false);
  } catch (_) {
    return FileDraftStore(getApplicationDocumentsDirectory);
  }
}

class FileDraftStore implements DraftStore {
  FileDraftStore(this._root);
  final Future<Directory> Function() _root;

  Future<Directory> _drafts() async {
    final dir = Directory('${(await _root()).path}/fliq-drafts');
    await dir.create(recursive: true);
    return dir;
  }

  @override
  Future<String> save(
    EditDraft d, {
    String? id,
    Future<void> Function(String coverPath)? makeCover,
  }) async {
    final draftId = id ?? DateTime.now().microsecondsSinceEpoch.toString();
    final folder = Directory('${(await _drafts()).path}/$draftId');
    await folder.create(recursive: true);
    var n = 0;
    final kept = <String>{};

    // Copies a file the draft uses into its folder (once).
    Future<String?> keep(String? path) async {
      if (path == null || path.isEmpty) return path;
      if (path.startsWith('${folder.path}/')) {
        kept.add(path);
        return path;
      }
      final file = File(path);
      if (!await file.exists()) return path;
      final dot = path.lastIndexOf('.');
      final ext = dot > path.lastIndexOf('/') ? path.substring(dot) : '';
      final copy =
          '${folder.path}/f${DateTime.now().microsecondsSinceEpoch}-${n++}$ext';
      await file.copy(copy);
      kept.add(copy);
      return copy;
    }

    final j = draftToJson(d);
    j['basePath'] = await keep(d.basePath);
    j['soundPath'] = await keep(d.soundPath);
    j['voicePath'] = await keep(d.voicePath);
    for (final t in (j['texts'] as List).cast<Map<String, Object?>>()) {
      t['ttsPath'] = await keep(t['ttsPath'] as String?);
    }
    for (final c in (j['clips'] as List).cast<Map<String, Object?>>()) {
      c['path'] = await keep(c['path'] as String?);
    }
    for (final k in ['duetOf', 'stitchOf']) {
      final r = j[k];
      if (r is Map<String, Object?>)
        r['path'] = await keep(r['path'] as String?);
    }
    final cover = '${folder.path}/cover.jpg';
    if (makeCover != null) {
      try {
        await makeCover(cover);
      } catch (_) {}
    }
    await File('${folder.path}/draft.json').writeAsString(
      jsonEncode({
        'savedAt': DateTime.now().toIso8601String(),
        'seconds': d.seconds,
        'draft': j,
      }),
    );
    // Remove files an earlier save used that this one doesn't.
    await for (final f in folder.list()) {
      final name = f.path.split('/').last;
      if (f is File &&
          name != 'draft.json' &&
          name != 'cover.jpg' &&
          !kept.contains(f.path)) {
        await f.delete();
      }
    }
    return draftId;
  }

  Future<Map<String, Object?>?> _read(String id) async {
    final file = File('${(await _drafts()).path}/$id/draft.json');
    if (!await file.exists()) return null;
    try {
      return Map<String, Object?>.from(
        jsonDecode(await file.readAsString()) as Map,
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Future<List<SavedDraft>> list() async {
    final out = <SavedDraft>[];
    await for (final dir in (await _drafts()).list()) {
      if (dir is! Directory) continue;
      final id = dir.path.split('/').last;
      final j = await _read(id);
      if (j == null) continue;
      final cover = File('${dir.path}/cover.jpg');
      out.add(
        SavedDraft(
          id: id,
          savedAt:
              DateTime.tryParse(j['savedAt'] as String? ?? '') ??
              DateTime.fromMillisecondsSinceEpoch(0),
          seconds: (j['seconds'] as num?)?.toDouble() ?? 0,
          coverPath: await cover.exists() ? cover.path : null,
        ),
      );
    }
    out.sort((a, b) => b.savedAt.compareTo(a.savedAt));
    return out;
  }

  @override
  Future<EditDraft?> load(String id) async {
    final j = await _read(id);
    final draft = j?['draft'];
    if (draft is! Map) return null;
    final d = draftFromJson(Map<String, Object?>.from(draft));
    if (!await File(d.basePath).exists()) return null;
    return d;
  }

  @override
  Future<void> delete(String id) async {
    final dir = Directory('${(await _drafts()).path}/$id');
    if (await dir.exists()) await dir.delete(recursive: true);
  }
}
