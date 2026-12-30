import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/fliq_api.dart';
import '../../core/models/profile.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import '../discover/video_list_screen.dart';

Future<String?> _askFolderName(BuildContext context) {
  final name = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: const Text('New folder'),
      content: TextField(
        key: const Key('folder_name'),
        controller: name,
        autofocus: true,
        maxLength: 40,
        decoration: const InputDecoration(hintText: 'e.g. Recipes'),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialog).pop(),
          child: const Text('Cancel'),
        ),
        TextButton(
          key: const Key('folder_create'),
          onPressed: () => Navigator.of(dialog).pop(name.text.trim()),
          child: const Text('Create'),
        ),
      ],
    ),
  );
}

/// "Add to favorites folder": tick the folders this video belongs in.
Future<void> showAddToFolder(BuildContext context, String videoId) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _AddToFolderSheet(videoId: videoId),
    );

class _AddToFolderSheet extends StatefulWidget {
  const _AddToFolderSheet({required this.videoId});
  final String videoId;

  @override
  State<_AddToFolderSheet> createState() => _AddToFolderSheetState();
}

class _AddToFolderSheetState extends State<_AddToFolderSheet> {
  List<FavoriteFolder>? _folders;
  Set<String> _inside = {};
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final api = context.read<FliqApi>();
    try {
      final results = await Future.wait([
        api.collections(),
        api.videoCollectionIds(widget.videoId),
      ]);
      if (!mounted) return;
      setState(() {
        _folders = results[0] as List<FavoriteFolder>;
        _inside = results[1] as Set<String>;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _toggle(FavoriteFolder f, bool inside) async {
    setState(() => inside ? _inside.add(f.id) : _inside.remove(f.id));
    try {
      await context.read<FliqApi>().setInCollection(
        f.id,
        widget.videoId,
        inside,
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => inside ? _inside.remove(f.id) : _inside.add(f.id));
      setState(() => _error = e.message);
    }
  }

  Future<void> _newFolder() async {
    final name = await _askFolderName(context);
    if (name == null || name.isEmpty || !mounted) return;
    try {
      final f = await context.read<FliqApi>().createCollection(name);
      if (!mounted) return;
      setState(() => _folders = [...?_folders, f]);
      await _toggle(f, true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final folders = _folders;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.7,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.all(14),
              child: Text(
                'Add to favorites folder',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  _error!,
                  style: const TextStyle(color: FliqColors.danger),
                ),
              ),
            if (folders == null && _error == null)
              const Padding(
                padding: EdgeInsets.all(24),
                child: CircularProgressIndicator(),
              )
            else
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final f in folders ?? const <FavoriteFolder>[])
                      CheckboxListTile(
                        key: Key('folder_${f.id}'),
                        value: _inside.contains(f.id),
                        title: Text(f.name),
                        onChanged: (v) => _toggle(f, v ?? false),
                      ),
                    ListTile(
                      key: const Key('folder_new'),
                      leading: const Icon(Icons.create_new_folder_outlined),
                      title: const Text('New folder'),
                      onTap: _newFolder,
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}

/// Your favorites folders; tap one to watch what's in it.
class FavoriteFoldersScreen extends StatefulWidget {
  const FavoriteFoldersScreen({super.key});

  @override
  State<FavoriteFoldersScreen> createState() => _FavoriteFoldersScreenState();
}

class _FavoriteFoldersScreenState extends State<FavoriteFoldersScreen> {
  List<FavoriteFolder>? _folders;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final f = await context.read<FliqApi>().collections();
      if (mounted) setState(() => _folders = f);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _new() async {
    final name = await _askFolderName(context);
    if (name == null || name.isEmpty || !mounted) return;
    try {
      await context.read<FliqApi>().createCollection(name);
      await _load();
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  Future<void> _delete(FavoriteFolder f) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('Delete "${f.name}"?'),
        content: const Text('The videos stay saved; only the folder goes.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(d).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(d).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    await context.read<FliqApi>().deleteCollection(f.id).catchError((_) {});
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final folders = _folders;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Favorites folders'),
        actions: [
          IconButton(
            key: const Key('folders_new'),
            onPressed: _new,
            icon: const Icon(Icons.create_new_folder_outlined),
          ),
        ],
      ),
      body: _error != null
          ? EmptyState(
              icon: Icons.wifi_off_rounded,
              title: "Couldn't load folders",
              message: _error,
            )
          : folders == null
          ? const Center(child: CircularProgressIndicator())
          : folders.isEmpty
          ? EmptyState(
              icon: Icons.folder_outlined,
              title: 'No folders yet',
              message: 'Group your saved videos, like "Recipes" or "Workouts".',
              actionLabel: 'New folder',
              onAction: _new,
            )
          : ListView(
              children: [
                for (final f in folders)
                  ListTile(
                    key: Key('open_folder_${f.id}'),
                    leading: const Icon(Icons.folder, color: FliqColors.pink),
                    title: Text(f.name),
                    subtitle: Text(
                      '${f.count} ${f.count == 1 ? 'video' : 'videos'}',
                    ),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => VideoListScreen(
                          title: f.name,
                          load: (api) => api.collectionVideos(f.id),
                        ),
                      ),
                    ),
                    onLongPress: () => _delete(f),
                  ),
              ],
            ),
    );
  }
}
