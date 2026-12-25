import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/fliq_api.dart';
import '../../core/data/mirror_api.dart';
import '../../core/models/mirror.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import 'mirror_3d_view.dart';
import 'mirror_engine.dart';

/// Where creators build their space: the template, its colours, a welcome
/// line, and which videos, collections, projects and communities go in it.
class MirrorEditorScreen extends StatefulWidget {
  const MirrorEditorScreen({super.key});

  @override
  State<MirrorEditorScreen> createState() => _MirrorEditorScreenState();
}

class _MirrorEditorScreenState extends State<MirrorEditorScreen> {
  static const maxItems = 16;
  MirrorMine? _mine;
  bool _enabled = true;
  String _template = 'gallery';
  String _theme = 'violet';
  final _title = TextEditingController();
  final _welcome = TextEditingController();
  List<MirrorItem> _items = [];
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _title.dispose();
    _welcome.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final m = await context.read<FliqApi>().myMirror();
      if (!mounted) return;
      setState(() {
        _mine = m;
        _enabled = m.settings.enabled;
        _template = m.settings.template;
        _theme = m.settings.theme;
        _title.text = m.settings.title ?? '';
        _welcome.text = m.settings.welcome ?? '';
        _items = [...m.settings.items];
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  MirrorOption? _option(MirrorItem i) {
    for (final o in _mine?.options ?? const <MirrorOption>[]) {
      if (o.item == i) return o;
    }
    return null;
  }

  void _toggle(MirrorOption o) {
    setState(() {
      if (_items.contains(o.item)) {
        _items.remove(o.item);
      } else if (_items.length < maxItems) {
        _items.add(o.item);
      } else {
        _error = 'A space holds up to $maxItems things.';
      }
    });
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await context.read<FliqApi>().saveMirror(
        enabled: _enabled,
        template: _template,
        theme: _theme,
        title: _title.text.trim().isEmpty ? null : _title.text.trim(),
        welcome: _welcome.text.trim().isEmpty ? null : _welcome.text.trim(),
        items: _items,
      );
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _label(String t) => Padding(
    padding: const EdgeInsets.only(top: 22, bottom: 8),
    child: Text(
      t,
      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final m = _mine;
    return Scaffold(
      appBar: AppBar(title: const Text('Customise my space')),
      body: m == null
          ? Center(
              child: _error != null
                  ? Text(_error!)
                  : const CircularProgressIndicator(),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
              children: [
                Text(
                  '${m.visits} visits · ${m.taps} things opened',
                  key: const Key('mirror_stats'),
                  style: const TextStyle(color: FliqColors.muted),
                ),
                SwitchListTile(
                  key: const Key('mirror_enabled'),
                  contentPadding: EdgeInsets.zero,
                  value: _enabled,
                  title: const Text('Show my space on my profile'),
                  subtitle: const Text('Turn off to hide it from everyone.'),
                  onChanged: (v) => setState(() => _enabled = v),
                ),
                _label('Template'),
                SizedBox(
                  height: 150,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      for (final t in mirrorTemplates.entries)
                        _TemplateCard(
                          key: Key('mirror_tpl_${t.key}'),
                          id: t.key,
                          name: t.value,
                          hint: mirrorTemplateHints[t.key]!,
                          theme: _theme,
                          selected: _template == t.key,
                          onTap: () => setState(() => _template = t.key),
                        ),
                    ],
                  ),
                ),
                _label('Colours'),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    for (final t in mirrorThemes.entries)
                      Tooltip(
                        message: t.value,
                        child: GestureDetector(
                          key: Key('mirror_theme_${t.key}'),
                          onTap: () => setState(() => _theme = t.key),
                          child: Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: LinearGradient(
                                colors: [
                                  paletteOf(t.key).skyBottom,
                                  paletteOf(t.key).accent,
                                ],
                              ),
                              border: Border.all(
                                color: _theme == t.key
                                    ? Colors.white
                                    : Colors.transparent,
                                width: 3,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                _label('Words'),
                TextField(
                  key: const Key('mirror_title'),
                  controller: _title,
                  maxLength: 60,
                  decoration: const InputDecoration(
                    labelText: 'Name of your space',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  key: const Key('mirror_welcome'),
                  controller: _welcome,
                  maxLength: 200,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Welcome line for visitors',
                    border: OutlineInputBorder(),
                  ),
                ),
                _label('In your space (${_items.length}/$maxItems)'),
                if (_items.isEmpty)
                  const Text(
                    'Nothing picked, so your newest public videos are shown. Pick below to choose yourself. The first one is the centrepiece.',
                    style: TextStyle(color: FliqColors.muted, fontSize: 13),
                  )
                else
                  ReorderableListView(
                    key: const Key('mirror_order'),
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    buildDefaultDragHandles: true,
                    onReorder: (a, b) => setState(() {
                      if (b > a) b--;
                      _items.insert(b, _items.removeAt(a));
                    }),
                    children: [
                      for (var i = 0; i < _items.length; i++)
                        ListTile(
                          key: ValueKey('${_items[i].kind}:${_items[i].id}'),
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(MirrorPanel.iconOf(_items[i].kind)),
                          title: Text(
                            _option(_items[i])?.title ??
                                mirrorKinds[_items[i].kind] ??
                                '',
                          ),
                          subtitle: Text(
                            i == 0
                                ? 'Centrepiece'
                                : mirrorKinds[_items[i].kind] ?? '',
                          ),
                          trailing: IconButton(
                            icon: const Icon(Icons.close),
                            onPressed: () => setState(() => _items.removeAt(i)),
                          ),
                        ),
                    ],
                  ),
                for (final k in mirrorKinds.entries)
                  ..._optionGroup(k.key, k.value, m.options),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _error!,
                    key: const Key('mirror_edit_error'),
                    style: const TextStyle(color: FliqColors.danger),
                  ),
                ],
                const SizedBox(height: 20),
                GradientButton(
                  key: const Key('mirror_save'),
                  label: 'Save my space',
                  loading: _saving,
                  onPressed: _saving ? null : _save,
                ),
              ],
            ),
    );
  }

  List<Widget> _optionGroup(String kind, String name, List<MirrorOption> all) {
    final opts = all.where((o) => o.kind == kind).toList();
    return [
      _label(switch (kind) {
        'video' => 'Your videos',
        'collection' => 'Your collections',
        'project' => 'Videos you made together',
        _ => 'Communities you run',
      }),
      if (opts.isEmpty)
        Text(switch (kind) {
          'video' => 'Post a video to add it here.',
          'collection' => 'Save videos into a collection to show it.',
          'project' => 'Publish a Create together project to show it.',
          _ => 'Start a community to show it.',
        }, style: const TextStyle(color: FliqColors.muted, fontSize: 13)),
      for (final o in opts)
        CheckboxListTile(
          key: Key('mirror_opt_${o.id}'),
          contentPadding: EdgeInsets.zero,
          value: _items.contains(o.item),
          onChanged: (_) => _toggle(o),
          title: Text(o.title, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: o.subtitle == null ? null : Text(o.subtitle!),
          secondary: o.imageUrl == null
              ? Icon(MirrorPanel.iconOf(o.kind))
              : ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: Image.network(
                    o.imageUrl!,
                    width: 40,
                    height: 52,
                    fit: BoxFit.cover,
                    cacheWidth: 120,
                    errorBuilder: (_, _, _) => const SizedBox(width: 40),
                  ),
                ),
        ),
    ];
  }
}

class _TemplateCard extends StatelessWidget {
  const _TemplateCard({
    super.key,
    required this.id,
    required this.name,
    required this.hint,
    required this.theme,
    required this.selected,
    required this.onTap,
  });
  final String id, name, hint, theme;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(theme);
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 130,
        margin: const EdgeInsets.only(right: 10),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [p.skyTop, p.skyBottom],
          ),
          border: Border.all(
            color: selected ? Colors.white : FliqColors.border,
            width: selected ? 3 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(switch (id) {
              'studio' => Icons.panorama_horizontal_rounded,
              'garden' => Icons.park_rounded,
              'orbit' => Icons.public_rounded,
              _ => Icons.photo_library_rounded,
            }, color: p.accent),
            const Spacer(),
            Text(
              name,
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
            Text(
              hint,
              maxLines: 2,
              style: const TextStyle(fontSize: 11, color: Colors.white70),
            ),
          ],
        ),
      ),
    );
  }
}
