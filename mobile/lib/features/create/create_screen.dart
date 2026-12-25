import '../realm/realm_list_screen.dart';
import '../cocreate/co_projects_screen.dart';
import '../future/future_screen.dart';

import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/models/video.dart';
import '../../core/ui/fliq_icons.dart';
import '../../core/ui/fliq_theme.dart';
import '../live/live_list_screen.dart';
import 'camera_screen.dart';
import 'create_tools.dart';
import 'drafts.dart';
import 'drafts_screen.dart';
import 'edit_draft.dart';
import 'post_screen.dart';
import 'templates.dart';
import '../portals/my_portals_screen.dart';
import '../events/events_screen.dart';
import '../dream/dreams_screen.dart';
import '../spot/spot_screen.dart';
import '../mirror/mirror_editor_screen.dart';
import '../opportunity/marketplace_screen.dart';

export 'camera_screen.dart' show PickVideo;

/// Picks pictures from the phone's gallery.
typedef PickPhotos = Future<List<XFile>> Function();

Future<List<XFile>> _pickPhotos() => ImagePicker().pickMultiImage(limit: 35);

/// "What do you want to create?": the Glass look. A big Record card with a
/// Go LIVE pill, shortcuts for Photo, Templates and Drafts, then "More ways to
/// create" (Create together, Time capsule, Portals, and new features as they land).
/// Pops with the post's status once something is posted.
class CreateScreen extends StatefulWidget {
  const CreateScreen({
    super.key,
    this.pickVideo,
    this.pickPhotos = _pickPhotos,
  });

  final PickVideo? pickVideo;
  final PickPhotos pickPhotos;

  @override
  State<CreateScreen> createState() => _CreateScreenState();
}

class _CreateScreenState extends State<CreateScreen> {
  int _draftCount = 0;

  @override
  void initState() {
    super.initState();
    _countDrafts();
  }

  Future<void> _countDrafts() async {
    try {
      final list = await draftStoreOf(context).list();
      if (mounted) setState(() => _draftCount = list.length);
    } catch (_) {
      // No drafts folder yet: no number on the Drafts button.
    }
  }

  Future<void> _video() async {
    final status = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => widget.pickVideo == null
            ? const CameraScreen()
            : CameraScreen(pickVideo: widget.pickVideo!),
      ),
    );
    if (status != null && mounted) Navigator.of(context).pop(status);
  }

  Future<void> _photos() async {
    final List<XFile> photos;
    try {
      photos = await widget.pickPhotos();
    } catch (_) {
      if (mounted) {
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
    if (photos.isEmpty || !mounted) return;
    final status = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => PostScreen.photos(photos: photos)),
    );
    if (status != null && mounted) Navigator.of(context).pop(status);
  }

  Future<void> _templates() async {
    final status = await Navigator.of(
      context,
    ).push<String>(MaterialPageRoute(builder: (_) => const TemplatesScreen()));
    if (status != null && mounted) Navigator.of(context).pop(status);
  }

  Future<void> _drafts() async {
    final status = await Navigator.of(context)
        .push<String>(MaterialPageRoute(builder: (_) => const DraftsScreen()));
    if (status != null && mounted) Navigator.of(context).pop(status);
    _countDrafts();
  }

  void _live() {
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => const LiveListScreen(isVisible: true)),
    );
  }

  void _open(Widget screen) =>
      Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: (_) => screen));

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: FliqColors.background,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        automaticallyImplyLeading: false,
        centerTitle: true,
        title: const Text('Create'),
        actions: [
          IconButton(
            key: const Key('create_close'),
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const FliqIcon(FliqGlyph.close, size: 24),
          ),
        ],
      ),
      body: Stack(
        children: [
          const _Glow(FliqColors.purple, left: -120, top: 40, size: 380),
          const _Glow(FliqColors.pink, left: 180, top: 260, size: 340),
          const _Glow(FliqColors.cyan, left: -60, top: 560, size: 320),
          SafeArea(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              children: [
                _RecordCard(onRecord: _video, onLive: _live),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: _Shortcut(
                        key: const Key('create_photo'),
                        icon: Icons.photo_camera_outlined,
                        label: 'Photo',
                        onTap: _photos,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _Shortcut(
                        key: const Key('create_templates'),
                        icon: Icons.auto_awesome_mosaic_outlined,
                        label: 'Templates',
                        onTap: _templates,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _Shortcut(
                        key: const Key('create_drafts'),
                        icon: Icons.bookmarks_outlined,
                        label: _draftCount > 0
                            ? 'Drafts · $_draftCount'
                            : 'Drafts',
                        onTap: _drafts,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 26),
                const Text(
                  'More ways to create',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 10),
                _MoreRow(
                  key: const Key('create_together'),
                  icon: Icons.groups_2_outlined,
                  title: 'Create together',
                  subtitle: 'Edit one video with friends, with shared credit',
                  onTap: () => _open(const CoProjectsScreen()),
                ),
                const SizedBox(height: 10),
                _MoreRow(
                  key: const Key('create_future'),
                  icon: Icons.hourglass_top_rounded,
                  title: 'Time capsule',
                  subtitle: 'Seal a video, photo or note until a future date',
                  onTap: () => _open(const FutureScreen()),
                ),
                const SizedBox(height: 10),
                _MoreRow(
                  key: const Key('create_portals'),
                  icon: Icons.blur_circular_rounded,
                  title: 'Portals & journeys',
                  subtitle: 'Link your videos, groups, LIVEs and events into one path',
                  onTap: () => _open(const MyPortalsScreen()),
                ),
                const SizedBox(height: 10),
                _MoreRow(
                  key: const Key('create_events'),
                  icon: Icons.event_available_rounded,
                  title: 'Events',
                  subtitle: 'Host an event with rooms, tickets, polls and Q&A',
                  onTap: () => _open(const EventsScreen()),
                ),
                const SizedBox(height: 10),
                _MoreRow(
                  key: const Key('create_dream'),
                  icon: Icons.auto_awesome,
                  title: 'Dream',
                  subtitle: 'Describe an idea and AI makes a story you play by choosing',
                  onTap: () => _open(const DreamsScreen()),
                ),
                const SizedBox(height: 10),
                _MoreRow(
                  key: const Key('create_spot'),
                  icon: Icons.place_outlined,
                  title: 'Spot',
                  subtitle: 'Leave a message or video at a real place for people to find',
                  onTap: () => _open(const SpotScreen()),
                ),
                const SizedBox(height: 10),
                _MoreRow(
                  key: const Key('create_mirror'),
                  icon: Icons.view_in_ar_rounded,
                  title: 'My 3D space',
                  subtitle: 'Build a space from your videos, collections and communities',
                  onTap: () => _open(const MirrorEditorScreen()),
                ),
                const SizedBox(height: 10),
                _MoreRow(
                  key: const Key('create_realm'),
                  icon: Icons.public_rounded,
                  title: 'Worlds',
                  subtitle: 'Describe a world and play in it with friends',
                  onTap: () => _open(const RealmListScreen()),
                ),
                const SizedBox(height: 10),
                _MoreRow(
                  key: const Key('create_opportunity'),
                  icon: Icons.handshake_outlined,
                  title: 'Opportunities',
                  subtitle: 'Brand deals, projects and services, paid safely by milestone',
                  onTap: () => _open(const MarketplaceScreen()),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A soft coloured light behind the glass.
class _Glow extends StatelessWidget {
  const _Glow(
    this.color, {
    required this.left,
    required this.top,
    required this.size,
  });

  final Color color;
  final double left;
  final double top;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: left,
      top: top,
      child: IgnorePointer(
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: RadialGradient(
              colors: [
                color.withValues(alpha: 0.5),
                color.withValues(alpha: 0),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Frosted see-through panel.
class _Glass extends StatelessWidget {
  const _Glass({
    super.key,
    required this.child,
    required this.onTap,
    this.radius = 16,
    this.padding = const EdgeInsets.all(16),
    this.height,
  });

  final Widget child;
  final VoidCallback onTap;
  final double radius;
  final EdgeInsets padding;
  final double? height;

  @override
  Widget build(BuildContext context) {
    final shape = BorderRadius.circular(radius);
    return ClipRRect(
      borderRadius: shape,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Material(
          type: MaterialType.transparency,
          child: Ink(
            height: height,
            decoration: BoxDecoration(
              borderRadius: shape,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Colors.white.withValues(alpha: 0.14),
                  Colors.white.withValues(alpha: 0.04),
                ],
              ),
              border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
            ),
            child: InkWell(
              borderRadius: shape,
              onTap: onTap,
              child: Padding(padding: padding, child: child),
            ),
          ),
        ),
      ),
    );
  }
}

class _RecordCard extends StatelessWidget {
  const _RecordCard({required this.onRecord, required this.onLive});

  final VoidCallback onRecord;
  final VoidCallback onLive;

  @override
  Widget build(BuildContext context) {
    return _Glass(
      key: const Key('create_video'),
      height: 190,
      onTap: onRecord,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: FliqColors.brandDiagonal,
                ),
                child: const Icon(
                  Icons.videocam_rounded,
                  color: Colors.white,
                  size: 30,
                ),
              ),
              const Spacer(),
              Material(
                color: FliqColors.danger,
                shape: const StadiumBorder(),
                child: InkWell(
                  key: const Key('create_live'),
                  customBorder: const StadiumBorder(),
                  onTap: onLive,
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.sensors, size: 16, color: Colors.white),
                        SizedBox(width: 5),
                        Text(
                          'Go LIVE',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
          const Spacer(),
          const Text(
            'Record video',
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 2),
          const Text(
            'Tap to open the camera, or upload clips',
            style: TextStyle(color: FliqColors.muted, fontSize: 12),
          ),
        ],
      ),
    );
  }
}

class _Shortcut extends StatelessWidget {
  const _Shortcut({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return _Glass(
      radius: 16,
      padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 6),
      onTap: onTap,
      child: Column(
        children: [
          Icon(icon, color: Colors.white, size: 26),
          const SizedBox(height: 8),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}

class _MoreRow extends StatelessWidget {
  const _MoreRow({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return _Glass(
      radius: 16,
      padding: const EdgeInsets.all(14),
      onTap: onTap,
      child: Row(
        children: [
          Icon(icon, color: FliqColors.cyan, size: 24),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  subtitle,
                  style: const TextStyle(color: FliqColors.muted, fontSize: 12),
                ),
              ],
            ),
          ),
          const Icon(Icons.chevron_right, color: FliqColors.muted2),
        ],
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
