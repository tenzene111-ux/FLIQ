import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/fliq_api.dart';
import '../../core/data/realm_api.dart';
import '../../core/models/mirror.dart' show mirrorThemes;
import '../../core/models/realm.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import '../mirror/mirror_engine.dart' show MirrorCamera;
import 'realm_play_screen.dart';
import 'realm_world.dart';

/// Building a world: its name, template and colours, a map where you drag
/// things into place, the catalogue to add more, quiz and sign words, who
/// can enter and who helps edit, then publish. Editors can change the world;
/// only the creator decides who can enter, publishes or deletes it.
class RealmEditorScreen extends StatefulWidget {
  const RealmEditorScreen({super.key, required this.code, this.note});
  final String code;

  /// Shown once when the screen opens (how the world was made).
  final String? note;

  @override
  State<RealmEditorScreen> createState() => _RealmEditorScreenState();
}

class _RealmEditorScreenState extends State<RealmEditorScreen> {
  late final FliqApi _api = context.read<FliqApi>();
  Realm? _realm;
  String? _error;
  bool _saving = false;
  final _title = TextEditingController();
  final _description = TextEditingController();
  final _member = TextEditingController();
  String _template = 'meadow';
  String _theme = 'forest';
  String _visibility = 'public';
  int _maxPlayers = 12;
  List<RealmObject> _objects = [];
  String? _selected;
  int _nextId = 1;
  bool _dirty = false;

  @override
  void initState() {
    super.initState();
    _load();
    if (widget.note != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(widget.note!)));
        }
      });
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _member.dispose();
    super.dispose();
  }

  void _take(Realm r) {
    _realm = r;
    _title.text = r.title;
    _description.text = r.description;
    _template = r.template;
    _theme = r.theme;
    _visibility = r.visibility;
    _maxPlayers = r.maxPlayers;
    _objects = [...r.objects];
    for (final o in _objects) {
      final n = int.tryParse(o.id.replaceAll(RegExp(r'\D'), '')) ?? 0;
      if (n >= _nextId) _nextId = n + 1;
    }
    _dirty = false;
  }

  Future<void> _load() async {
    try {
      final r = await _api.realmGet(widget.code);
      if (mounted) setState(() => _take(r));
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<bool> _save() async {
    final r = _realm;
    if (r == null) return false;
    setState(() => (_saving = true, _error = null));
    try {
      final saved = await _api.realmSave(
        widget.code,
        title: _title.text.trim(),
        description: _description.text.trim(),
        template: _template,
        theme: _theme,
        visibility: r.isOwner ? _visibility : null,
        maxPlayers: r.isOwner ? _maxPlayers : null,
        objects: _objects,
      );
      if (mounted) setState(() => _take(saved));
      return true;
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
      return false;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _publish(bool on) async {
    if (_dirty && !await _save()) return;
    try {
      final r = await _api.realmPublish(widget.code, on);
      if (mounted) setState(() => _take(r));
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _play() async {
    if (_dirty && !await _save()) return;
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => RealmPlayScreen(code: widget.code),
      ),
    );
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete this world?'),
        content: const Text(
          'Everyone\'s points in it go too. This can\'t be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            key: const Key('realm_delete_yes'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _api.realmDelete(widget.code);
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _addMember(String role) async {
    final name = _member.text.trim().replaceFirst('@', '');
    if (name.isEmpty) return;
    try {
      final r = await _api.realmAddMember(widget.code, name, role);
      _member.clear();
      if (mounted) setState(() => _take(r));
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _removeMember(String username) async {
    try {
      final r = await _api.realmRemoveMember(widget.code, username);
      if (mounted) setState(() => _take(r));
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _addObject() async {
    final type = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(ctx).size.height * 0.6,
          child: ListView(
            children: [
              const Padding(
                padding: EdgeInsets.all(FliqSizes.pad),
                child: Text(
                  'Add to your world',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                ),
              ),
              for (final e in realmObjectNames.entries)
                ListTile(
                  key: Key('realm_add_${e.key}'),
                  leading: Icon(
                    realmIconOf(e.key),
                    color: realmColourOf(e.key, FliqColors.purple),
                  ),
                  title: Text(e.value),
                  onTap: () => Navigator.pop(ctx, e.key),
                ),
            ],
          ),
        ),
      ),
    );
    if (type == null) return;
    final id = 'o${_nextId++}';
    // New things go a little in front of the start, spread out.
    final n = _objects.length;
    final o = RealmObject(
      id: id,
      type: type,
      x: ((n % 5) - 2) * 120.0,
      z: -200.0 + (n ~/ 5) * 100,
      label: type == 'sign' ? 'Hello!' : null,
      question: type == 'quiz' ? '' : null,
      options: type == 'quiz' ? const ['', ''] : const [],
      answer: type == 'quiz' ? 0 : null,
    );
    setState(() {
      _objects.add(o);
      _selected = id;
      _dirty = true;
    });
  }

  /// Changes the current copy of thing [id] (fields typed quickly in a row
  /// all land, even before the screen redraws).
  void _patch(String id, RealmObject Function(RealmObject) change) {
    final now = _objects.firstWhere((x) => x.id == id);
    _update(change(now));
  }

  void _update(RealmObject o) {
    setState(() {
      _objects = [for (final x in _objects) x.id == o.id ? o : x];
      _dirty = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final r = _realm;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Build your world'),
        actions: [
          if (r != null)
            TextButton(
              key: const Key('realm_play'),
              onPressed: _play,
              child: const Text('Play'),
            ),
        ],
      ),
      body: r == null
          ? Center(
              child: _error != null
                  ? Text(_error!, key: const Key('realm_editor_error'))
                  : const CircularProgressIndicator(),
            )
          : ListView(
              padding: const EdgeInsets.all(FliqSizes.pad),
              children: [
                if (r.aiMade)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 8),
                    child: Row(
                      children: [
                        Icon(
                          Icons.auto_awesome_rounded,
                          size: 16,
                          color: FliqColors.magenta,
                        ),
                        SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Set up with AI. Everything can be changed.',
                            style: TextStyle(color: FliqColors.muted),
                          ),
                        ),
                      ],
                    ),
                  ),
                TextField(
                  key: const Key('realm_title'),
                  controller: _title,
                  maxLength: 60,
                  decoration: const InputDecoration(labelText: 'Name'),
                  onChanged: (_) => _dirty = true,
                ),
                TextField(
                  key: const Key('realm_description'),
                  controller: _description,
                  maxLength: 200,
                  decoration: const InputDecoration(
                    labelText: 'What to do here (optional)',
                  ),
                  onChanged: (_) => _dirty = true,
                ),
                const SizedBox(height: 8),
                const _Heading('Template'),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final t in realmTemplates.entries)
                      ChoiceChip(
                        key: Key('realm_tpl_${t.key}'),
                        label: Text(t.value),
                        selected: _template == t.key,
                        onSelected: (_) =>
                            setState(() => (_template = t.key, _dirty = true)),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                const _Heading('Colours'),
                Wrap(
                  spacing: 10,
                  children: [
                    for (final t in mirrorThemes.keys)
                      GestureDetector(
                        key: Key('realm_theme_$t'),
                        onTap: () =>
                            setState(() => (_theme = t, _dirty = true)),
                        child: Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: LinearGradient(
                              colors: [
                                realmPalette(t).skyTop,
                                realmPalette(t).accent,
                              ],
                            ),
                            border: Border.all(
                              color: _theme == t
                                  ? Colors.white
                                  : Colors.transparent,
                              width: 3,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: _Heading('Map · ${_objects.length} / 40 things'),
                    ),
                    TextButton.icon(
                      key: const Key('realm_add'),
                      onPressed: _objects.length >= 40 ? null : _addObject,
                      icon: const Icon(Icons.add_rounded),
                      label: const Text('Add'),
                    ),
                  ],
                ),
                const Text(
                  'Drag things to move them. Tap one to change or remove it. The arrow is where players start.',
                  style: TextStyle(color: FliqColors.muted, fontSize: 12),
                ),
                const SizedBox(height: 8),
                AspectRatio(aspectRatio: 1, child: _mapEditor()),
                if (_selected != null) _selectedEditor(),
                const SizedBox(height: 16),
                if (r.isOwner) ...[
                  const _Heading('Who can enter'),
                  RadioGroup<String>(
                    groupValue: _visibility,
                    onChanged: (v) => setState(
                      () => (_visibility = v ?? _visibility, _dirty = true),
                    ),
                    child: Column(
                      children: [
                        for (final v in realmVisibility.entries)
                          RadioListTile<String>(
                            key: Key('realm_vis_${v.key}'),
                            dense: true,
                            value: v.key,
                            title: Text(v.value),
                          ),
                      ],
                    ),
                  ),
                  Row(
                    children: [
                      const Expanded(child: Text('Players at once')),
                      IconButton(
                        onPressed: _maxPlayers > 1
                            ? () =>
                                  setState(() => (_maxPlayers--, _dirty = true))
                            : null,
                        icon: const Icon(Icons.remove_rounded),
                      ),
                      Text('$_maxPlayers', key: const Key('realm_max_players')),
                      IconButton(
                        onPressed: _maxPlayers < 24
                            ? () =>
                                  setState(() => (_maxPlayers++, _dirty = true))
                            : null,
                        icon: const Icon(Icons.add_rounded),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  const _Heading('People'),
                  for (final m in r.members)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        m.role == 'editor'
                            ? Icons.edit_rounded
                            : Icons.block_rounded,
                      ),
                      title: Text('@${m.user.username}'),
                      subtitle: Text(
                        m.role == 'editor'
                            ? 'Helps edit'
                            : 'Removed from this world',
                      ),
                      trailing: IconButton(
                        key: Key('realm_member_remove_${m.user.username}'),
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () => _removeMember(m.user.username),
                      ),
                    ),
                  TextField(
                    key: const Key('realm_member_field'),
                    controller: _member,
                    decoration: const InputDecoration(hintText: '@username'),
                  ),
                  Row(
                    children: [
                      TextButton(
                        key: const Key('realm_member_editor'),
                        onPressed: () => _addMember('editor'),
                        child: const Text('Add as editor'),
                      ),
                      TextButton(
                        key: const Key('realm_member_ban'),
                        onPressed: () => _addMember('banned'),
                        child: const Text('Remove from world'),
                      ),
                    ],
                  ),
                ],
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      _error!,
                      key: const Key('realm_edit_error'),
                      style: const TextStyle(color: FliqColors.pink),
                    ),
                  ),
                const SizedBox(height: 8),
                GradientButton(
                  key: const Key('realm_save'),
                  label: 'Save',
                  loading: _saving,
                  onPressed: _saving ? null : _save,
                ),
                if (r.isOwner) ...[
                  const SizedBox(height: 8),
                  if (r.status == 'hidden')
                    const Text(
                      'This world was hidden after several reports.',
                      style: TextStyle(color: FliqColors.pink),
                    )
                  else
                    SwitchListTile(
                      key: const Key('realm_publish'),
                      contentPadding: EdgeInsets.zero,
                      value: r.status == 'published',
                      title: const Text('Published'),
                      subtitle: Text(
                        r.status == 'published'
                            ? (r.visibility == 'public'
                                  ? 'Anyone can find it in Discover'
                                  : 'Open to the people you chose')
                            : 'Only you and your editors can see it',
                      ),
                      onChanged: _publish,
                    ),
                  TextButton(
                    key: const Key('realm_delete'),
                    onPressed: _delete,
                    child: const Text(
                      'Delete world',
                      style: TextStyle(color: FliqColors.pink),
                    ),
                  ),
                ],
              ],
            ),
    );
  }

  Widget _mapEditor() {
    final palette = realmPalette(_theme);
    return LayoutBuilder(
      builder: (context, box) {
        final size = Size(box.maxWidth, box.maxHeight);
        return ClipRRect(
          borderRadius: BorderRadius.circular(FliqSizes.radius),
          child: Stack(
            children: [
              Positioned.fill(
                child: CustomPaint(
                  key: const Key('realm_map_editor'),
                  painter: RealmMapPainter(
                    radius: 900,
                    palette: palette,
                    template: _template,
                    me: const MirrorCamera(z: -500),
                  ),
                ),
              ),
              for (final o in _objects)
                Builder(
                  builder: (_) {
                    final at = realmToMap(o.x, o.z, size, 900);
                    final sel = o.id == _selected;
                    return Positioned(
                      left: at.dx - 20,
                      top: at.dy - 20,
                      child: GestureDetector(
                        key: Key('realm_edit_obj_${o.id}'),
                        onTap: () =>
                            setState(() => _selected = sel ? null : o.id),
                        onPanUpdate: (d) => _patch(o.id, (c) {
                          final now = realmToMap(c.x, c.z, size, 900) + d.delta;
                          final (x, z) = realmFromMap(now, size, 900);
                          return c.copyWith(x: x, z: z);
                        }),
                        child: Container(
                          width: 40,
                          height: 40,
                          decoration: sel
                              ? BoxDecoration(
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: Colors.white,
                                    width: 2,
                                  ),
                                )
                              : null,
                          child: Icon(
                            realmIconOf(o.type),
                            color: realmColourOf(o.type, palette.accent),
                            size: 28,
                          ),
                        ),
                      ),
                    );
                  },
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _selectedEditor() {
    final o = _objects.firstWhere(
      (x) => x.id == _selected,
      orElse: () => _objects.first,
    );
    return Container(
      key: const Key('realm_selected'),
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: FliqColors.surface2,
        borderRadius: BorderRadius.circular(FliqSizes.radius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(realmIconOf(o.type)),
              const SizedBox(width: 8),
              Expanded(child: Text(realmObjectNames[o.type] ?? o.type)),
              IconButton(
                key: const Key('realm_obj_delete'),
                tooltip: 'Remove',
                icon: const Icon(Icons.delete_outline_rounded),
                onPressed: () => setState(() {
                  _objects.removeWhere((x) => x.id == o.id);
                  _selected = null;
                  _dirty = true;
                }),
              ),
            ],
          ),
          if (o.type == 'sign')
            TextFormField(
              key: Key('realm_sign_${o.id}'),
              initialValue: o.label,
              maxLength: 60,
              decoration: const InputDecoration(labelText: 'Words on the sign'),
              onChanged: (v) => _patch(o.id, (c) => c.copyWith(label: v)),
            ),
          if (o.type == 'quiz') ...[
            TextFormField(
              key: Key('realm_q_${o.id}'),
              initialValue: o.question,
              maxLength: 120,
              decoration: const InputDecoration(labelText: 'Question'),
              onChanged: (v) => _patch(o.id, (c) => c.copyWith(question: v)),
            ),
            RadioGroup<int>(
              groupValue: o.answer,
              onChanged: (v) => _patch(o.id, (c) => c.copyWith(answer: v)),
              child: Column(
                children: [
                  for (var i = 0; i < o.options.length; i++)
                    Row(
                      children: [
                        Radio<int>(
                          key: Key('realm_right_${o.id}_$i'),
                          value: i,
                        ),
                        Expanded(
                          child: TextFormField(
                            key: Key('realm_opt_${o.id}_$i'),
                            initialValue: o.options[i],
                            maxLength: 40,
                            decoration: InputDecoration(
                              labelText: 'Answer ${i + 1}',
                            ),
                            onChanged: (v) => _patch(
                              o.id,
                              (c) =>
                                  c.copyWith(options: [...c.options]..[i] = v),
                            ),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
            Row(
              children: [
                if (o.options.length < 4)
                  TextButton(
                    onPressed: () =>
                        _update(o.copyWith(options: [...o.options, ''])),
                    child: const Text('Add an answer'),
                  ),
                if (o.options.length > 2)
                  TextButton(
                    onPressed: () => _update(
                      o.copyWith(
                        options: o.options.sublist(0, o.options.length - 1),
                        answer: (o.answer ?? 0) >= o.options.length - 1
                            ? 0
                            : o.answer,
                      ),
                    ),
                    child: const Text('Remove the last answer'),
                  ),
              ],
            ),
            const Text(
              'Tick the right answer. Players never see which one it is.',
              style: TextStyle(color: FliqColors.muted, fontSize: 12),
            ),
          ],
          if (o.type == 'checkpoint')
            Text(
              'Checkpoint ${_objects.where((x) => x.type == 'checkpoint').toList().indexOf(o) + 1}: players pass them in the order you added them.',
              style: const TextStyle(color: FliqColors.muted),
            ),
        ],
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Text(
      text,
      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
    ),
  );
}
