import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../core/auth/auth_state.dart';
import '../../core/data/fliq_api.dart';
import '../../core/data/uploads_api.dart';
import '../../core/models/choice.dart';
import '../../core/models/video.dart';
import '../../core/networking/api_client.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../inbox/chat_widgets.dart' show uploadFileFromPath;
import 'choice_analytics.dart';
import 'choice_player.dart';

/// Where a new story clip comes from: the phone's gallery by default; tests
/// provide their own through Provider.
class ChoiceClipSource {
  const ChoiceClipSource({required this.pickVideo});

  final Future<UploadFile?> Function() pickVideo;

  static final phone = ChoiceClipSource(
    pickVideo: () async {
      final file = await ImagePicker().pickVideo(source: ImageSource.gallery);
      return file == null ? null : uploadFileFromPath(file.path);
    },
  );

  static ChoiceClipSource of(BuildContext context) {
    try {
      return Provider.of<ChoiceClipSource>(context, listen: false);
    } on ProviderNotFoundException {
      return phone;
    }
  }
}

const _maxChoicesPerClip = 4;
const _maxDepth = 8;
const _showAtOptions = <int?>[null, 3, 5, 10, 15, 30, 60];
const _countdownOptions = <int?>[null, 5, 10, 15, 30];

String _showAtText(int? s) => s == null ? 'When the clip ends' : 'After ${s}s';
String _countdownText(int? s) => s == null ? 'Off' : '${s}s to choose';

/// FLIQ CHOICE editor: turns one of the creator's videos into a branching
/// story. Each clip can end with up to 4 choices that play other clips (new
/// ones from the gallery, or the creator's own videos); clips without
/// choices are endings. Per clip: when the choices show, an optional
/// countdown and the choice used when time runs out, and ending names.
class ChoiceEditorScreen extends StatefulWidget {
  const ChoiceEditorScreen({super.key, required this.root});

  final FliqVideo root;

  @override
  State<ChoiceEditorScreen> createState() => _ChoiceEditorScreenState();
}

class _ChoiceEditorScreenState extends State<ChoiceEditorScreen> {
  ChoiceStory? _story;
  bool _saving = false;
  bool _dirty = false;
  bool _saved = false;
  String? _uploading;
  double _progress = 0;

  FliqApi get _api => context.read<FliqApi>();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final story = await _api.choiceStory(widget.root.id);
      if (!mounted) return;
      setState(() {
        _story = story ?? ChoiceStory.startingAt(widget.root);
        _saved = story != null && story.choices.isNotEmpty;
      });
    } on ApiException catch (e) {
      _toast(e.message);
      if (mounted) setState(() => _story = ChoiceStory.startingAt(widget.root));
    }
  }

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  void _changed(VoidCallback fn) => setState(() {
    fn();
    _dirty = true;
  });

  /// Clips in story order: the start, then each choice's clip under it.
  List<String> _order(ChoiceStory s) {
    final out = <String>[];
    void visit(String id) {
      out.add(id);
      for (final c in s.choicesFrom(id)) {
        visit(c.to);
      }
    }

    visit(s.rootId);
    return out;
  }

  StoryScene _scene(String id) =>
      _story!.scenes.putIfAbsent(id, () => StoryScene(videoId: id));

  Future<void> _save() async {
    final story = _story!;
    setState(() => _saving = true);
    try {
      final saved = await _api.saveChoiceStory(
        story.rootId,
        choices: story.choices,
        scenes: story.scenes.values,
      );
      if (!mounted) return;
      setState(() {
        _story = saved;
        _dirty = false;
        _saved = saved.choices.isNotEmpty;
      });
      _toast(
        saved.choices.isEmpty
            ? 'This video is an ordinary video again.'
            : 'Story saved. Viewers see the choices now.',
      );
    } on ApiException catch (e) {
      _toast(e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<String?> _askText({
    required String title,
    String initial = '',
    String hint = '',
    String fieldKey = 'choice_label_field',
    int max = 40,
  }) => showDialog<String>(
    context: context,
    builder: (_) => _TextDialog(
      title: title,
      initial: initial,
      hint: hint,
      fieldKey: fieldKey,
      max: max,
    ),
  );

  Future<void> _addChoice(String fromId) async {
    final label = await _askText(
      title: 'What does the button say?',
      hint: 'e.g. Open the door',
    );
    if (label == null || label.trim().isEmpty || !mounted) return;
    final how = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: FliqColors.surface2,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              key: const Key('choice_new_clip'),
              leading: const Icon(Icons.video_library_outlined),
              title: const Text('A new clip from your gallery'),
              subtitle: const Text('Only shown inside this story'),
              onTap: () => Navigator.pop(sheet, 'new'),
            ),
            ListTile(
              key: const Key('choice_my_video'),
              leading: const Icon(Icons.grid_view_rounded),
              title: const Text('One of your posted videos'),
              onTap: () => Navigator.pop(sheet, 'mine'),
            ),
          ],
        ),
      ),
    );
    if (how == null || !mounted) return;
    final clip = how == 'new' ? await _uploadClip(label) : await _pickMine();
    if (clip == null || !mounted) return;
    _changed(() {
      _story!.clips[clip.id] = clip;
      _story!.choices.add(
        StoryChoice(
          id: 'new-${clip.id}',
          from: fromId,
          to: clip.id,
          label: label.trim(),
        ),
      );
    });
  }

  Future<FliqVideo?> _uploadClip(String label) async {
    final file = await ChoiceClipSource.of(context).pickVideo();
    if (file == null || !mounted) return null;
    setState(() {
      _uploading = label;
      _progress = 0;
    });
    try {
      return await context.read<UploadsApi>().postChoiceClip(
        file: file,
        caption: label,
        onProgress: (f) {
          if (mounted) setState(() => _progress = f);
        },
      );
    } on ApiException catch (e) {
      _toast(e.message);
      return null;
    } finally {
      if (mounted) setState(() => _uploading = null);
    }
  }

  Future<FliqVideo?> _pickMine() async {
    final me = context.read<AuthState>().user;
    if (me == null) return null;
    final used = {_story!.rootId, ..._story!.choices.map((c) => c.to)};
    List<FliqVideo> mine;
    try {
      mine = (await _api.profileVideos(me.username))
          .where(
            (v) => !v.isPhoto && !used.contains(v.id) && v.choiceCount == 0,
          )
          .toList();
    } on ApiException catch (e) {
      _toast(e.message);
      return null;
    }
    if (!mounted) return null;
    if (mine.isEmpty) {
      _toast("You don't have other videos to use. Add a new clip instead.");
      return null;
    }
    return showModalBottomSheet<FliqVideo>(
      context: context,
      backgroundColor: FliqColors.surface2,
      builder: (sheet) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final v in mine)
              ListTile(
                key: Key('mine_${v.id}'),
                leading: _thumb(v, 40),
                title: Text(
                  v.caption.isEmpty ? 'Video' : v.caption,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () => Navigator.pop(sheet, v),
              ),
          ],
        ),
      ),
    );
  }

  void _removeChoice(StoryChoice c) {
    final story = _story!;
    final gone = {c.to, ...story.clipsAfter(c.to)};
    _changed(() {
      story.choices.removeWhere((x) => x == c || gone.contains(x.from));
      for (final id in gone) {
        story.scenes.remove(id);
      }
      final scene = story.scenes[c.from];
      if (scene?.defaultTo == c.to) scene!.defaultTo = null;
    });
  }

  Future<void> _renameChoice(StoryChoice c) async {
    final label = await _askText(title: 'Button text', initial: c.label);
    if (label == null || label.trim().isEmpty) return;
    _changed(() => c.label = label.trim());
  }

  Future<void> _pickOption<T>({
    required String title,
    required List<T> options,
    required String Function(T) text,
    required T current,
    required void Function(T) onPick,
    String keyPrefix = 'opt',
  }) async {
    final picked = await showModalBottomSheet<({T value})>(
      context: context,
      backgroundColor: FliqColors.surface2,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: Text(
                title,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            for (var i = 0; i < options.length; i++)
              ListTile(
                key: Key('${keyPrefix}_$i'),
                title: Text(text(options[i])),
                trailing: options[i] == current
                    ? const Icon(Icons.check_rounded, color: FliqColors.pink)
                    : null,
                onTap: () => Navigator.pop(sheet, (value: options[i])),
              ),
          ],
        ),
      ),
    );
    if (picked != null) _changed(() => onPick(picked.value));
  }

  Future<void> _removeStory() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Remove the story?'),
        content: const Text(
          'The choices go, and clips made only for this story are deleted. '
          'The first video stays posted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d, false),
            child: const Text('Keep'),
          ),
          TextButton(
            key: const Key('choice_remove_confirm'),
            onPressed: () => Navigator.pop(d, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await _api.deleteChoiceStory(_story!.rootId);
      if (!mounted) return;
      setState(() {
        _story = ChoiceStory.startingAt(widget.root);
        _saved = false;
        _dirty = false;
      });
      _toast('Story removed.');
    } on ApiException catch (e) {
      _toast(e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final story = _story;
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final leave = await showDialog<bool>(
          context: context,
          builder: (d) => AlertDialog(
            title: const Text('Leave without saving?'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(d, false),
                child: const Text('Stay'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(d, true),
                child: const Text('Leave'),
              ),
            ],
          ),
        );
        if (leave == true && context.mounted) {
          setState(() => _dirty = false);
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Interactive story'),
          actions: [
            if (_saved && !_dirty && story != null) ...[
              IconButton(
                key: const Key('choice_preview'),
                tooltip: 'Watch it',
                icon: const Icon(Icons.play_circle_outline_rounded),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => ChoicePlayerScreen(
                      videoId: story.rootId,
                      story: story,
                      startAt: story.rootId,
                    ),
                  ),
                ),
              ),
              IconButton(
                key: const Key('choice_stats'),
                tooltip: 'Numbers',
                icon: const Icon(Icons.insights_rounded),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => ChoiceAnalyticsScreen(story: story),
                  ),
                ),
              ),
            ],
            TextButton(
              key: const Key('choice_save'),
              onPressed: story == null || _saving || !_dirty ? null : _save,
              child: Text(_saving ? 'Saving…' : 'Save'),
            ),
          ],
        ),
        body: story == null
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 40),
                children: [
                  const Padding(
                    padding: EdgeInsets.fromLTRB(4, 4, 4, 12),
                    child: Text(
                      'Add choices to the end of your video. Each choice plays '
                      'another clip, which can have choices of its own. A clip '
                      'with no choices is an ending.',
                      style: TextStyle(color: FliqColors.muted),
                    ),
                  ),
                  if (_uploading != null) _uploadBar(),
                  for (final id in _order(story)) _sceneCard(story, id),
                  if (_saved)
                    TextButton.icon(
                      key: const Key('choice_remove_story'),
                      onPressed: _removeStory,
                      icon: const Icon(
                        Icons.delete_outline,
                        color: FliqColors.danger,
                      ),
                      label: const Text(
                        'Remove the story',
                        style: TextStyle(color: FliqColors.danger),
                      ),
                    ),
                ],
              ),
      ),
    );
  }

  Widget _uploadBar() => Card(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Uploading “$_uploading”…'),
          const SizedBox(height: 8),
          LinearProgressIndicator(value: _progress == 0 ? null : _progress),
        ],
      ),
    ),
  );

  Widget _thumb(FliqVideo v, double size) => ClipRRect(
    borderRadius: BorderRadius.circular(8),
    child: SizedBox(
      width: size,
      height: size * 1.3,
      child: v.thumbnailUrl == null || v.thumbnailUrl!.isEmpty
          ? Container(
              color: FliqColors.surface3,
              child: const Icon(Icons.movie_outlined, size: 18),
            )
          : Image.network(
              v.thumbnailUrl!,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => Container(color: FliqColors.surface3),
            ),
    ),
  );

  Widget _sceneCard(ChoiceStory story, String id) {
    final clip = story.clips[id];
    final depth = story.depthOf(id);
    final choices = story.choicesFrom(id);
    final via = story.choices.where((c) => c.to == id).firstOrNull;
    final scene = story.sceneOf(id);
    final canAdd = choices.length < _maxChoicesPerClip && depth < _maxDepth;
    return Padding(
      padding: EdgeInsets.only(
        left: (depth * 14).clamp(0, 70).toDouble(),
        bottom: 10,
      ),
      child: Material(
        key: Key('scene_$id'),
        color: FliqColors.surface2,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(
            color: depth == 0 ? FliqColors.pink : FliqColors.border,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (clip != null) _thumb(clip, 40),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          depth == 0 ? 'Start' : 'After “${via?.label ?? ''}”',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        Text(
                          clip == null || clip.caption.isEmpty
                              ? 'Clip'
                              : clip.caption,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: FliqColors.muted),
                        ),
                        if (clip?.status == 'processing')
                          const Text(
                            'Still processing. Viewers see it once it’s ready.',
                            style: TextStyle(
                              color: FliqColors.warning,
                              fontSize: 12,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (choices.isEmpty)
                ListTile(
                  key: Key('scene_ending_$id'),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(
                    Icons.flag_rounded,
                    color: FliqColors.cyan,
                  ),
                  title: Text(
                    depth == 0
                        ? 'No choices yet'
                        : (scene.endingTitle?.isNotEmpty ?? false)
                        ? 'Ending: ${scene.endingTitle}'
                        : 'Ending (tap to name it)',
                  ),
                  onTap: depth == 0
                      ? null
                      : () async {
                          final name = await _askText(
                            title: 'Name this ending',
                            initial: scene.endingTitle ?? '',
                            hint: 'e.g. The happy ending',
                            fieldKey: 'ending_title_field',
                          );
                          if (name != null) {
                            _changed(
                              () => _scene(id).endingTitle = name.trim(),
                            );
                          }
                        },
                )
              else ...[
                for (final c in choices)
                  Row(
                    children: [
                      const Icon(
                        Icons.subdirectory_arrow_right_rounded,
                        size: 18,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: InkWell(
                          key: Key('edge_label_${c.to}'),
                          onTap: () => _renameChoice(c),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Text('“${c.label}”'),
                          ),
                        ),
                      ),
                      if (_saved && !_dirty)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: Text(
                            '${c.picks} picked',
                            style: const TextStyle(
                              color: FliqColors.muted,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      IconButton(
                        key: Key('edge_remove_${c.to}'),
                        tooltip: 'Remove this choice',
                        icon: const Icon(Icons.close_rounded, size: 18),
                        onPressed: () => _removeChoice(c),
                      ),
                    ],
                  ),
                const Divider(height: 16),
                _settingRow(
                  key: Key('scene_showat_$id'),
                  icon: Icons.schedule_rounded,
                  label: 'Choices show',
                  value: _showAtText(scene.showAt),
                  onTap: () => _pickOption<int?>(
                    title: 'When do the choices show?',
                    options: _showAtOptions,
                    text: _showAtText,
                    current: scene.showAt,
                    keyPrefix: 'showat',
                    onPick: (v) => _scene(id).showAt = v,
                  ),
                ),
                _settingRow(
                  key: Key('scene_countdown_$id'),
                  icon: Icons.timer_outlined,
                  label: 'Countdown',
                  value: _countdownText(scene.countdown),
                  onTap: () => _pickOption<int?>(
                    title: 'Time limit to choose',
                    options: _countdownOptions,
                    text: _countdownText,
                    current: scene.countdown,
                    keyPrefix: 'countdown',
                    onPick: (v) => _scene(id).countdown = v,
                  ),
                ),
                if (scene.countdown != null)
                  _settingRow(
                    key: Key('scene_default_$id'),
                    icon: Icons.alt_route_rounded,
                    label: 'When time runs out',
                    value:
                        choices
                            .where((c) => c.to == scene.defaultTo)
                            .firstOrNull
                            ?.label ??
                        choices.first.label,
                    onTap: () => _pickOption<String>(
                      title: 'Plays when time runs out',
                      options: [for (final c in choices) c.to],
                      text: (to) => choices.firstWhere((c) => c.to == to).label,
                      current: scene.defaultTo ?? choices.first.to,
                      keyPrefix: 'default',
                      onPick: (v) => _scene(id).defaultTo = v,
                    ),
                  ),
              ],
              if (canAdd)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: Key('scene_add_$id'),
                    onPressed: _uploading == null ? () => _addChoice(id) : null,
                    icon: const Icon(Icons.add_rounded),
                    label: Text(
                      choices.isEmpty ? 'Add a choice' : 'Add another choice',
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _settingRow({
    required Key key,
    required IconData icon,
    required String label,
    required String value,
    required VoidCallback onTap,
  }) => InkWell(
    key: key,
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Icon(icon, size: 18, color: FliqColors.muted),
          const SizedBox(width: 8),
          Expanded(child: Text(label, overflow: TextOverflow.ellipsis)),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              value,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.end,
              style: const TextStyle(color: FliqColors.cyan),
            ),
          ),
          const Icon(Icons.chevron_right_rounded, size: 18),
        ],
      ),
    ),
  );
}

class _TextDialog extends StatefulWidget {
  const _TextDialog({
    required this.title,
    required this.initial,
    required this.hint,
    required this.fieldKey,
    required this.max,
  });

  final String title;
  final String initial;
  final String hint;
  final String fieldKey;
  final int max;

  @override
  State<_TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<_TextDialog> {
  late final _text = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      key: Key(widget.fieldKey),
      controller: _text,
      autofocus: true,
      maxLength: widget.max,
      decoration: InputDecoration(hintText: widget.hint),
      onSubmitted: (v) => Navigator.pop(context, v),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      TextButton(
        key: const Key('choice_label_ok'),
        onPressed: () => Navigator.pop(context, _text.text),
        child: const Text('OK'),
      ),
    ],
  );
}
