import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../core/data/uploads_api.dart';
import '../../core/networking/api_client.dart';
import '../../core/networking/api_exception.dart';

/// Picks or records a video on the phone.
typedef PickVideo = Future<XFile?> Function(ImageSource source);

Future<XFile?> _pickWithCamera(ImageSource source) => ImagePicker().pickVideo(
  source: source,
  maxDuration: const Duration(minutes: 10),
);

/// Post a video from the phone: record or pick one, add a caption, post.
/// Pops with the post's status ("published", "draft" or "processing").
class CreateScreen extends StatefulWidget {
  const CreateScreen({super.key, this.pickVideo = _pickWithCamera});

  final PickVideo pickVideo;

  @override
  State<CreateScreen> createState() => _CreateScreenState();
}

enum _Stage { pick, edit, uploading, processing }

class _CreateScreenState extends State<CreateScreen> {
  final _caption = TextEditingController();
  XFile? _file;
  int _bytes = 0;
  String _privacy = 'everyone';
  bool _allowComments = true;
  _Stage _stage = _Stage.pick;
  double _progress = 0;
  String? _error;

  @override
  void dispose() {
    _caption.dispose();
    super.dispose();
  }

  Future<void> _pick(ImageSource source) async {
    try {
      final file = await widget.pickVideo(source);
      if (file == null) return;
      final bytes = await file.length();
      if (!mounted) return;
      setState(() {
        _file = file;
        _bytes = bytes;
        _stage = _Stage.edit;
        _error = null;
      });
    } catch (_) {
      setState(
        () => _error = "Couldn't open that video. Check FLIQ can use your camera and photos.",
      );
    }
  }

  static String _contentType(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.mov')) return 'video/quicktime';
    if (lower.endsWith('.webm')) return 'video/webm';
    if (lower.endsWith('.m4v')) return 'video/x-m4v';
    return 'video/mp4';
  }

  Future<void> _post() async {
    final file = _file;
    if (file == null) return;
    setState(() {
      _stage = _Stage.uploading;
      _progress = 0;
      _error = null;
    });
    try {
      final status = await context.read<UploadsApi>().postVideo(
        file: UploadFile(
          name: file.name,
          contentType: file.mimeType ?? _contentType(file.name),
          length: _bytes,
          open: file.openRead,
        ),
        caption: _caption.text.trim(),
        privacy: _privacy,
        allowComments: _allowComments,
        onProgress: (f) {
          if (mounted) setState(() => _progress = f);
        },
        onProcessing: () {
          if (mounted) setState(() => _stage = _Stage.processing);
        },
      );
      if (mounted) Navigator.of(context).pop(status);
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _stage = _Stage.edit;
          _error = e.message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final busy = _stage == _Stage.uploading || _stage == _Stage.processing;
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('New post'),
          leading: busy ? const SizedBox() : const CloseButton(),
        ),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: switch (_stage) {
              _Stage.pick => _pickView(),
              _Stage.edit => _editView(),
              _Stage.uploading || _Stage.processing => _progressView(),
            },
          ),
        ),
      ),
    );
  }

  Widget _pickView() => Column(
    mainAxisAlignment: MainAxisAlignment.center,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Icon(
        Icons.movie_creation_outlined,
        size: 72,
        color: Colors.white54,
      ),
      const SizedBox(height: 24),
      FilledButton.icon(
        key: const Key('record_video'),
        onPressed: () => _pick(ImageSource.camera),
        icon: const Icon(Icons.videocam),
        label: const Text('Record a video'),
      ),
      const SizedBox(height: 12),
      OutlinedButton.icon(
        key: const Key('choose_video'),
        onPressed: () => _pick(ImageSource.gallery),
        icon: const Icon(Icons.photo_library_outlined),
        label: const Text('Choose from gallery'),
      ),
      if (_error != null) ...[
        const SizedBox(height: 16),
        Text(
          _error!,
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.redAccent),
        ),
      ],
    ],
  );

  Widget _editView() => ListView(
    children: [
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.movie, size: 36),
        title: Text(
          _file?.name ?? '',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text('${(_bytes / (1024 * 1024)).toStringAsFixed(1)} MB'),
        trailing: TextButton(
          onPressed: () => setState(() => _stage = _Stage.pick),
          child: const Text('Change'),
        ),
      ),
      const SizedBox(height: 8),
      TextField(
        key: const Key('caption_field'),
        controller: _caption,
        maxLength: 2200,
        maxLines: 4,
        minLines: 2,
        decoration: const InputDecoration(
          hintText: 'Describe your video. Add #hashtags and @mentions',
          border: OutlineInputBorder(),
        ),
      ),
      const SizedBox(height: 8),
      const Text('Who can watch'),
      const SizedBox(height: 8),
      SegmentedButton<String>(
        segments: const [
          ButtonSegment(value: 'everyone', label: Text('Everyone')),
          ButtonSegment(value: 'followers', label: Text('Followers')),
          ButtonSegment(value: 'onlyMe', label: Text('Only me')),
        ],
        selected: {_privacy},
        onSelectionChanged: (s) => setState(() => _privacy = s.first),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Allow comments'),
        value: _allowComments,
        onChanged: (v) => setState(() => _allowComments = v),
      ),
      if (_error != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(_error!, style: const TextStyle(color: Colors.redAccent)),
        ),
      FilledButton(
        key: const Key('post_button'),
        onPressed: _post,
        child: const Text('Post'),
      ),
    ],
  );

  Widget _progressView() {
    final processing = _stage == _Stage.processing;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          processing
              ? 'Finishing your video…'
              : 'Uploading ${(_progress * 100).round()}%',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 18),
        ),
        const SizedBox(height: 16),
        LinearProgressIndicator(value: processing ? null : _progress),
        const SizedBox(height: 12),
        Text(
          processing
              ? 'Cloudflare is preparing it for smooth playback. This usually takes under a minute.'
              : 'Keep FLIQ open until the upload finishes.',
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.white60),
        ),
      ],
    );
  }
}
