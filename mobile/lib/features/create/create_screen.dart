import '../cocreate/co_projects_screen.dart';
import '../future/future_screen.dart';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/models/video.dart';
import '../../core/ui/fliq_theme.dart';
import '../live/live_list_screen.dart';
import 'camera_screen.dart';
import 'create_tools.dart';
import 'drafts_screen.dart';
import 'edit_draft.dart';
import 'post_screen.dart';
import 'templates.dart';

export 'camera_screen.dart' show PickVideo;

/// Picks pictures from the phone's gallery.
typedef PickPhotos = Future<List<XFile>> Function();

Future<List<XFile>> _pickPhotos() => ImagePicker().pickMultiImage(limit: 35);

/// "What do you want to create?", as on the website: Video, Photo or LIVE.
/// Pops with the post's status once something is posted.
class CreateScreen extends StatelessWidget {
  const CreateScreen({
    super.key,
    this.pickVideo,
    this.pickPhotos = _pickPhotos,
  });

  final PickVideo? pickVideo;
  final PickPhotos pickPhotos;

  Future<void> _video(BuildContext context) async {
    final status = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => pickVideo == null
            ? const CameraScreen()
            : CameraScreen(pickVideo: pickVideo!),
      ),
    );
    if (status != null && context.mounted) Navigator.of(context).pop(status);
  }

  Future<void> _photos(BuildContext context) async {
    final List<XFile> photos;
    try {
      photos = await pickPhotos();
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              "Couldn't open your photos. Check FLIQ can use them.",
            ),
          ),
        );
      }
      return;
    }
    if (photos.isEmpty || !context.mounted) return;
    final status = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => PostScreen.photos(photos: photos)),
    );
    if (status != null && context.mounted) Navigator.of(context).pop(status);
  }

  Future<void> _templates(BuildContext context) async {
    final status = await Navigator.of(
      context,
    ).push<String>(MaterialPageRoute(builder: (_) => const TemplatesScreen()));
    if (status != null && context.mounted) Navigator.of(context).pop(status);
  }

  Future<void> _drafts(BuildContext context) async {
    final status = await Navigator.of(context)
        .push<String>(MaterialPageRoute(builder: (_) => const DraftsScreen()));
    if (status != null && context.mounted) Navigator.of(context).pop(status);
  }

  void _live(BuildContext context) {
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => const LiveListScreen(isVisible: true)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        centerTitle: true,
        title: const Text('Create'),
        actions: [
          IconButton(
            key: const Key('create_close'),
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(Icons.close),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 48),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'What do you want to create?',
                  style: TextStyle(color: FliqColors.muted, fontSize: 14),
                ),
                const SizedBox(height: 18),
                _Option(
                  key: const Key('create_video'),
                  icon: Icons.videocam_outlined,
                  title: 'Video',
                  subtitle: 'Record a new video or upload existing clips',
                  cta: 'Record',
                  onTap: () => _video(context),
                ),
                _Option(
                  key: const Key('create_photo'),
                  icon: Icons.photo_camera_outlined,
                  title: 'Photo',
                  subtitle: 'Select images from your gallery',
                  cta: 'Create',
                  onTap: () => _photos(context),
                ),
                _Option(
                  key: const Key('create_templates'),
                  icon: Icons.auto_awesome_mosaic_outlined,
                  title: 'Templates',
                  subtitle: 'Drop in photos or clips for a ready-made video',
                  cta: 'Browse',
                  onTap: () => _templates(context),
                ),
                _Option(
                  key: const Key('create_drafts'),
                  icon: Icons.bookmarks_outlined,
                  title: 'Drafts',
                  subtitle: 'Keep editing videos you saved',
                  cta: 'Open',
                  onTap: () => _drafts(context),
                ),
                _Option(
                  key: const Key('create_future'),
                  icon: Icons.hourglass_top_rounded,
                  title: 'Time capsule',
                  subtitle:
                      'Seal a video, photo or note to open on a future date',
                  cta: 'Open',
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const FutureScreen(),
                    ),
                  ),
                ),
                _Option(
                  key: const Key('create_together'),
                  icon: Icons.groups_2_outlined,
                  title: 'Create together',
                  subtitle: 'Edit one video with friends, with comments, versions and shared credit',
                  cta: 'Open',
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const CoProjectsScreen(),
                    ),
                  ),
                ),
                _Option(
                  key: const Key('create_live'),
                  icon: Icons.sensors,
                  title: 'LIVE',
                  subtitle: 'Start a live broadcast for your followers',
                  cta: 'Go LIVE',
                  danger: true,
                  onTap: () => _live(context),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Option extends StatelessWidget {
  const _Option({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.cta,
    required this.onTap,
    this.danger = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String cta;
  final VoidCallback onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final accent = danger ? FliqColors.danger : FliqColors.cyan;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Material(
        color: FliqColors.surface2,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: FliqColors.border),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Row(
              children: [
                Container(
                  width: 54,
                  height: 54,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    color: danger
                        ? FliqColors.danger.withValues(alpha: 0.15)
                        : null,
                    gradient: danger ? null : FliqColors.brandSoft,
                  ),
                  child: Icon(icon, color: accent, size: 26),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 16,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: const TextStyle(
                          color: FliqColors.muted2,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  cta,
                  style: TextStyle(
                    color: accent,
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Starts a duet or stitch with [video]: downloads it, then opens the camera.
/// Returns the post's status if something was posted.
Future<String?> startRemix(
  BuildContext context,
  FliqVideo video,
  RemixKind kind,
) async {
  final url = video.videoUrl;
  if (url == null) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text("This video can't be used yet.")),
    );
    return null;
  }
  final tools = mediaToolsOf(context);
  final navigator = Navigator.of(context);
  final messenger = ScaffoldMessenger.of(context);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const PopScope(
      canPop: false,
      child: Center(
        child: CircularProgressIndicator(color: FliqColors.magenta),
      ),
    ),
  );
  RemixSource source;
  try {
    final path = await tools.download(url, 'mp4');
    final info = await tools.probe(path);
    source = RemixSource(
      videoId: video.id,
      username: video.user.username,
      path: path,
      seconds: info.seconds > 0 ? info.seconds : video.duration.toDouble(),
      hasAudio: info.hasAudio,
    );
  } catch (_) {
    navigator.pop();
    messenger.showSnackBar(
      const SnackBar(content: Text("Couldn't get that video. Try again.")),
    );
    return null;
  }
  navigator.pop();
  return navigator.push<String>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => CameraScreen(remix: source, remixKind: kind),
    ),
  );
}
