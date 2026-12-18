import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../core/data/uploads_api.dart';
import '../../core/networking/api_client.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import 'edit_draft.dart';
import 'editor_screen.dart' show dataUrlOf;

/// The last step, like the website's post page: caption, cover, who can
/// watch, comments / duet / stitch / downloads, then Post or save to Drafts.
/// Pops with the post's status ("published", "draft" or "processing").
class PostScreen extends StatefulWidget {
  const PostScreen.video({
    super.key,
    required String this.videoPath,
    required this.seconds,
    this.coverPath,
    this.draft,
    this.onPosted,
  }) : photos = const [];

  const PostScreen.photos({super.key, required this.photos})
    : videoPath = null,
      seconds = 0,
      coverPath = null,
      draft = null,
      onPosted = null;

  final String? videoPath;
  final double seconds;
  final String? coverPath;
  final EditDraft? draft;
  final List<XFile> photos;

  /// Called with the new video's id once it's created (shared projects
  /// link it to the project).
  final Future<void> Function(String videoId)? onPosted;

  bool get isPhoto => videoPath == null;

  @override
  State<PostScreen> createState() => _PostScreenState();
}

class _PostScreenState extends State<PostScreen> {
  final _caption = TextEditingController();
  final _location = TextEditingController();
  String _privacy = 'everyone';
  bool _comments = true;
  bool _duet = true;
  bool _stitch = true;
  bool _download = true;
  bool _busy = false;
  bool _processing = false;
  double _progress = 0;
  String? _error;
  late final List<XFile> _photos = List.of(widget.photos);

  @override
  void dispose() {
    _caption.dispose();
    _location.dispose();
    super.dispose();
  }

  void _insert(String text) {
    final t = _caption.text;
    final spacer = t.isEmpty || t.endsWith(' ') ? '' : ' ';
    _caption.text = '$t$spacer$text';
    _caption.selection = TextSelection.collapsed(offset: _caption.text.length);
  }

  static String _imageType(String name) {
    final n = name.toLowerCase();
    if (n.endsWith('.png')) return 'image/png';
    if (n.endsWith('.webp')) return 'image/webp';
    if (n.endsWith('.gif')) return 'image/gif';
    return 'image/jpeg';
  }

  Future<void> _submit({required bool draft}) async {
    setState(() {
      _busy = true;
      _processing = false;
      _progress = 0;
      _error = null;
    });
    final uploads = context.read<UploadsApi>();
    final d = widget.draft;
    try {
      final options = PostOptions(
        caption: _caption.text.trim(),
        location: _location.text.trim(),
        privacy: _privacy,
        allowComments: _comments,
        allowDuet: _duet,
        allowStitch: _stitch,
        allowDownload: _download,
        draft: draft,
        soundId: d?.sound?.id,
        duetOfId: d?.duetOf?.videoId,
        stitchOfId: d?.stitchOf?.videoId,
        replyToCommentId: d?.replyTo?.commentId,
        poll: d?.poll?.toJson(),
        captions: d?.finalCaptions ?? const [],
        coverDataUrl: widget.coverPath == null
            ? null
            : await dataUrlOf(widget.coverPath!, 'image/jpeg'),
      );
      final String status;
      if (widget.isPhoto) {
        final files = <UploadFile>[];
        for (final p in _photos) {
          files.add(
            UploadFile(
              name: p.name,
              contentType: p.mimeType ?? _imageType(p.name),
              length: await p.length(),
              open: p.openRead,
            ),
          );
        }
        status = await uploads.postPhotos(
          photos: files,
          options: options,
          onProgress: (f) {
            if (mounted) setState(() => _progress = f);
          },
        );
      } else {
        final file = File(widget.videoPath!);
        status = await uploads.postVideo(
          file: UploadFile(
            name: 'video.mp4',
            contentType: 'video/mp4',
            length: await file.length(),
            open: file.openRead,
          ),
          caption: options.caption,
          options: options,
          durationSeconds: widget.seconds.round().clamp(1, 600),
          onProgress: (f) {
            if (mounted) setState(() => _progress = f);
          },
          onProcessing: () {
            if (mounted) setState(() => _processing = true);
          },
          onPosted: widget.onPosted,
        );
      }
      if (mounted) Navigator.of(context).pop(status);
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = "Couldn't post. Check your connection and try again.";
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.draft;
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Post'),
          leading: _busy ? const SizedBox() : const BackButton(),
        ),
        body: SafeArea(child: _busy ? _progressView() : _form(d)),
      ),
    );
  }

  Widget _form(EditDraft? d) {
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('caption_field'),
                      controller: _caption,
                      maxLength: 2200,
                      maxLines: 6,
                      minLines: 4,
                      decoration: const InputDecoration(
                        hintText:
                            'Describe your post. Add #hashtags and @mentions',
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  if (!widget.isPhoto) _cover() else _photoCount(),
                ],
              ),
              Wrap(
                spacing: 8,
                children: [
                  ActionChip(
                    avatar: const Icon(Icons.tag, size: 16),
                    label: const Text('Hashtags'),
                    onPressed: () => _insert('#'),
                  ),
                  ActionChip(
                    avatar: const Icon(Icons.alternate_email, size: 16),
                    label: const Text('Mention'),
                    onPressed: () => _insert('@'),
                  ),
                ],
              ),
              TextField(
                key: const Key('location_field'),
                controller: _location,
                maxLength: 100,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.place_outlined),
                  hintText: 'Add location (for example, Thimphu)',
                  counterText: '',
                ),
              ),
              if (widget.isPhoto) _photoStrip(),
              if (d?.duetOf != null)
                _tag(
                  Icons.view_column_outlined,
                  'Duet with @${d!.duetOf!.username}',
                ),
              if (d?.stitchOf != null)
                _tag(
                  Icons.content_cut,
                  'Stitch with @${d!.stitchOf!.username}',
                ),
              if (d?.sound != null) _tag(Icons.music_note, d!.sound!.label),
              const SizedBox(height: 8),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.lock_outline),
                title: const Text('Who can watch'),
                trailing: DropdownButton<String>(
                  key: const Key('privacy_picker'),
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
                  onChanged: (v) => setState(() => _privacy = v ?? _privacy),
                ),
              ),
              _toggle(
                'Allow comments',
                Icons.chat_bubble_outline,
                _comments,
                (v) => setState(() => _comments = v),
              ),
              if (!widget.isPhoto) ...[
                _toggle(
                  'Allow duet',
                  Icons.view_column_outlined,
                  _duet,
                  (v) => setState(() => _duet = v),
                ),
                _toggle(
                  'Allow stitch',
                  Icons.content_cut,
                  _stitch,
                  (v) => setState(() => _stitch = v),
                ),
              ],
              _toggle(
                'Allow downloads',
                Icons.download_outlined,
                _download,
                (v) => setState(() => _download = v),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    _error!,
                    style: const TextStyle(color: FliqColors.danger),
                  ),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  key: const Key('save_draft_button'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(50),
                    shape: const StadiumBorder(),
                  ),
                  onPressed: () => _submit(draft: true),
                  icon: const Icon(Icons.inventory_2_outlined),
                  label: const Text('Drafts'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: GradientButton(
                  key: const Key('post_button'),
                  label: 'Post',
                  icon: Icons.arrow_upward,
                  height: 50,
                  onPressed: () => _submit(draft: false),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _cover() {
    final path = widget.coverPath;
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Container(
        width: 84,
        height: 112,
        color: FliqColors.surface3,
        child: path == null
            ? const Icon(Icons.movie_outlined, color: FliqColors.muted)
            : Image.file(
                File(path),
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) =>
                    const Icon(Icons.movie_outlined, color: FliqColors.muted),
              ),
      ),
    );
  }

  Widget _photoCount() => Container(
    width: 84,
    height: 112,
    decoration: BoxDecoration(
      color: FliqColors.surface3,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Center(
      child: Text(
        '${_photos.length}\nphoto${_photos.length == 1 ? '' : 's'}',
        textAlign: TextAlign.center,
        style: const TextStyle(color: FliqColors.muted),
      ),
    ),
  );

  Widget _photoStrip() {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: SizedBox(
        height: 96,
        child: ReorderableListView.builder(
          scrollDirection: Axis.horizontal,
          itemCount: _photos.length,
          onReorder: (a, b) => setState(() {
            if (b > a) b--;
            _photos.insert(b, _photos.removeAt(a));
          }),
          itemBuilder: (context, i) => Padding(
            key: ValueKey(_photos[i].path),
            padding: const EdgeInsets.only(right: 8),
            child: Stack(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    width: 72,
                    height: 96,
                    color: FliqColors.surface3,
                    child: Image.file(
                      File(_photos[i].path),
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) =>
                          const Icon(Icons.image_outlined),
                    ),
                  ),
                ),
                if (_photos.length > 1)
                  Positioned(
                    right: 2,
                    top: 2,
                    child: GestureDetector(
                      onTap: () => setState(() => _photos.removeAt(i)),
                      child: const CircleAvatar(
                        radius: 10,
                        backgroundColor: Colors.black54,
                        child: Icon(Icons.close, size: 13, color: Colors.white),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _tag(IconData icon, String text) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Row(
      children: [
        Icon(icon, size: 16, color: FliqColors.cyan),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: FliqColors.cyan, fontSize: 13),
          ),
        ),
      ],
    ),
  );

  Widget _toggle(
    String label,
    IconData icon,
    bool value,
    ValueChanged<bool> onChanged,
  ) => SwitchListTile(
    contentPadding: EdgeInsets.zero,
    secondary: Icon(icon),
    title: Text(label),
    value: value,
    activeThumbColor: Colors.white,
    activeTrackColor: FliqColors.magenta,
    onChanged: onChanged,
  );

  Widget _progressView() {
    return Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            _processing
                ? 'Finishing your video…'
                : 'Uploading ${(_progress * 100).round()}%',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 16),
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: LinearProgressIndicator(
              value: _processing ? null : _progress,
              minHeight: 6,
              color: FliqColors.magenta,
              backgroundColor: Colors.white12,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            _processing
                ? 'Cloudflare is preparing it for smooth playback. This usually takes under a minute.'
                : 'Keep FLIQ open until the upload finishes.',
            textAlign: TextAlign.center,
            style: const TextStyle(color: FliqColors.muted),
          ),
        ],
      ),
    );
  }
}
