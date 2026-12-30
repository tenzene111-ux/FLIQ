import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/fliq_api.dart';
import '../../core/data/posts_api.dart';
import '../../core/models/video.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';

/// Changes your own post after it's up: caption, who can watch, and what
/// others may do with it. Pops true once saved, with [video] updated.
class EditPostScreen extends StatefulWidget {
  const EditPostScreen({super.key, required this.video});

  final FliqVideo video;

  @override
  State<EditPostScreen> createState() => _EditPostScreenState();
}

class _EditPostScreenState extends State<EditPostScreen> {
  FliqVideo get v => widget.video;
  late final _caption = TextEditingController(text: v.caption);
  late String _privacy = v.privacy;
  late bool _comments = v.allowComments;
  late bool _duet = v.allowDuet;
  late bool _stitch = v.allowStitch;
  late bool _download = v.allowDownload;
  bool _busy = false;

  @override
  void dispose() {
    _caption.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    try {
      final saved = await context.read<FliqApi>().editPost(
        v.id,
        caption: _caption.text == v.caption ? null : _caption.text,
        privacy: _privacy,
        allowComments: _comments,
        allowDuet: v.isPhoto ? null : _duet,
        allowStitch: v.isPhoto ? null : _stitch,
        allowDownload: _download,
      );
      v
        ..caption = saved.caption
        ..privacy = saved.privacy
        ..allowComments = saved.allowComments
        ..allowDuet = saved.allowDuet
        ..allowStitch = saved.allowStitch
        ..allowDownload = saved.allowDownload;
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Post updated')));
      Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Widget _toggle(
    String key,
    String label,
    IconData icon,
    bool value,
    ValueChanged<bool> onChanged,
  ) => SwitchListTile(
    key: Key(key),
    contentPadding: EdgeInsets.zero,
    secondary: Icon(icon),
    title: Text(label),
    value: value,
    activeThumbColor: Colors.black,
    activeTrackColor: FliqColors.magenta,
    onChanged: (on) => setState(() => onChanged(on)),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Edit post')),
    body: Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              TextField(
                key: const Key('edit_caption'),
                controller: _caption,
                minLines: 3,
                maxLines: 6,
                maxLength: 2200,
                decoration: const InputDecoration(
                  hintText: 'Write a caption...',
                ),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.lock_outline),
                title: const Text('Who can watch'),
                trailing: DropdownButton<String>(
                  key: const Key('edit_privacy'),
                  value: _privacy,
                  underline: const SizedBox(),
                  items: const [
                    DropdownMenuItem(
                      value: 'everyone',
                      child: Text('Everyone'),
                    ),
                    DropdownMenuItem(
                      value: 'followers',
                      child: Text('Followers'),
                    ),
                    DropdownMenuItem(value: 'onlyMe', child: Text('Only me')),
                  ],
                  onChanged: (p) => setState(() => _privacy = p ?? _privacy),
                ),
              ),
              _toggle(
                'edit_comments',
                'Allow comments',
                Icons.chat_bubble_outline,
                _comments,
                (on) => _comments = on,
              ),
              if (!v.isPhoto) ...[
                _toggle(
                  'edit_duet',
                  'Allow duet',
                  Icons.view_column_outlined,
                  _duet,
                  (on) => _duet = on,
                ),
                _toggle(
                  'edit_stitch',
                  'Allow stitch',
                  Icons.content_cut,
                  _stitch,
                  (on) => _stitch = on,
                ),
              ],
              _toggle(
                'edit_download',
                'Allow downloads',
                Icons.download_outlined,
                _download,
                (on) => _download = on,
              ),
            ],
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: GradientButton(
              key: const Key('edit_save'),
              label: 'Save',
              loading: _busy,
              onPressed: _save,
            ),
          ),
        ),
      ],
    ),
  );
}
