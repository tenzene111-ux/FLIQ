import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/ui/fliq_theme.dart';
import 'drafts.dart';
import 'editor_screen.dart';

/// Videos saved as drafts on this phone. Tap one to keep editing.
/// Pops with the post status if one gets posted.
class DraftsScreen extends StatefulWidget {
  const DraftsScreen({super.key});

  @override
  State<DraftsScreen> createState() => _DraftsScreenState();
}

class _DraftsScreenState extends State<DraftsScreen> {
  List<SavedDraft>? _drafts;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final list = await draftStoreOf(context).list();
    if (mounted) setState(() => _drafts = list);
  }

  Future<void> _open(SavedDraft s) async {
    final store = draftStoreOf(context);
    final draft = await store.load(s.id);
    if (!mounted) return;
    if (draft == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("That draft's video is missing.")),
      );
      return;
    }
    final status = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => EditorScreen(draft: draft, draftId: s.id),
      ),
    );
    if (!mounted) return;
    if (status != null) {
      Navigator.of(context).pop(status);
    } else {
      await _load();
    }
  }

  Future<void> _delete(SavedDraft s) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Delete this draft?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(c).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            key: const Key('draft_delete_yes'),
            onPressed: () => Navigator.of(c).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    await draftStoreOf(context).delete(s.id);
    await _load();
  }

  static String _when(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return 'Just now';
    if (d.inHours < 1) return '${d.inMinutes} min ago';
    if (d.inDays < 1) return '${d.inHours} h ago';
    return '${d.inDays} d ago';
  }

  @override
  Widget build(BuildContext context) {
    final drafts = _drafts;
    return Scaffold(
      appBar: AppBar(title: const Text('Drafts')),
      body: drafts == null
          ? const Center(child: CircularProgressIndicator())
          : drafts.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: Text(
                  'No drafts yet. In the editor, tap the bookmark to save one.',
                  key: Key('drafts_empty'),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: FliqColors.muted),
                ),
              ),
            )
          : GridView.builder(
              padding: const EdgeInsets.all(12),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
                childAspectRatio: 9 / 16,
              ),
              itemCount: drafts.length,
              itemBuilder: (context, i) {
                final s = drafts[i];
                return GestureDetector(
                  key: Key('draft_${s.id}'),
                  onTap: () => _open(s),
                  onLongPress: () => _delete(s),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (s.coverPath != null)
                          Image.file(
                            File(s.coverPath!),
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) =>
                                const ColoredBox(color: FliqColors.surface),
                          )
                        else
                          const ColoredBox(color: FliqColors.surface),
                        Positioned(
                          left: 6,
                          right: 6,
                          bottom: 6,
                          child: Text(
                            '${s.seconds.toStringAsFixed(0)}s · ${_when(s.savedAt)}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              shadows: [
                                Shadow(blurRadius: 4, color: Colors.black),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }
}
