import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/cocreate_api.dart';
import '../../core/data/fliq_api.dart';
import '../../core/models/cocreate.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import 'co_project_screen.dart';

/// FLIQ CO-CREATE: your shared projects and invites (Create → Create together).
class CoProjectsScreen extends StatefulWidget {
  const CoProjectsScreen({super.key});

  @override
  State<CoProjectsScreen> createState() => _CoProjectsScreenState();
}

class _CoProjectsScreenState extends State<CoProjectsScreen> {
  CoProjectList? _list;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final l = await context.read<FliqApi>().coProjects();
      if (mounted) {
        setState(() {
          _list = l;
          _error = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _open(String id) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => CoProjectScreen(projectId: id)),
    );
    await _load();
  }

  Future<void> _create() async {
    final api = context.read<FliqApi>();
    final messenger = ScaffoldMessenger.of(context);
    final title = await askText(
      context,
      title: 'New shared project',
      hint: 'What are you making?',
      action: 'Create',
      key: 'co_new_title',
    );
    if (title == null || title.isEmpty) return;
    try {
      final p = await api.newCoProject(title);
      await _open(p.id);
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = _list;
    return Scaffold(
      appBar: AppBar(title: const Text('Create together')),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('co_new'),
        onPressed: _create,
        backgroundColor: FliqColors.pink,
        icon: const Icon(Icons.group_add_outlined),
        label: const Text('New project'),
      ),
      body: l == null
          ? Center(
              child: _error == null
                  ? const CircularProgressIndicator()
                  : Text(_error!),
            )
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
                children: [
                  if (l.invites.isNotEmpty) ...[
                    const _Heading('Invites'),
                    for (final p in l.invites)
                      _ProjectCard(project: p, onTap: () => _open(p.id)),
                  ],
                  if (l.projects.isEmpty && l.invites.isEmpty)
                    const Padding(
                      padding: EdgeInsets.only(top: 80),
                      child: Text(
                        'Make one video with friends: edit it together, leave '
                        'comments and suggestions, and share the credit and '
                        'the gifts.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: FliqColors.muted),
                      ),
                    ),
                  if (l.projects.isNotEmpty) ...[
                    const _Heading('Your projects'),
                    for (final p in l.projects)
                      _ProjectCard(project: p, onTap: () => _open(p.id)),
                  ],
                ],
              ),
            ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8, bottom: 8),
    child: Text(
      text,
      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
    ),
  );
}

class _ProjectCard extends StatelessWidget {
  const _ProjectCard({required this.project, required this.onTap});
  final CoProject project;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = project;
    final people = p.members.where((m) => !m.invited).length;
    final badge = p.me.invited
        ? 'Invited as ${coPermissionLabel(p.me.permission).toLowerCase()}'
        : p.published
        ? 'Posted'
        : coPermissionLabel(p.me.permission);
    return Card(
      color: FliqColors.surface2,
      margin: const EdgeInsets.only(bottom: 10),
      child: ListTile(
        key: Key('co_project_${p.id}'),
        onTap: onTap,
        leading: const CircleAvatar(
          backgroundColor: FliqColors.purple,
          child: Icon(Icons.movie_edit, color: Colors.white),
        ),
        title: Text(p.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(
          '@${p.owner?.username ?? ''} · $people ${people == 1 ? 'person' : 'people'} · v${p.version}',
        ),
        trailing: Text(
          badge,
          style: TextStyle(
            color: p.me.invited ? FliqColors.pink : FliqColors.muted,
            fontSize: 12,
          ),
        ),
      ),
    );
  }
}

/// A one-line question (null if cancelled).
Future<String?> askText(
  BuildContext context, {
  required String title,
  required String hint,
  required String action,
  required String key,
  String initial = '',
  int maxLength = 80,
}) {
  final text = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(
        key: Key(key),
        controller: text,
        autofocus: true,
        maxLength: maxLength,
        decoration: InputDecoration(hintText: hint),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: Key('${key}_ok'),
          onPressed: () => Navigator.of(ctx).pop(text.text.trim()),
          child: Text(action),
        ),
      ],
    ),
  );
}
