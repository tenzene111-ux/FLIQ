import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/fliq_api.dart';
import '../../core/data/spot_api.dart';
import '../../core/location/spot_location.dart';
import '../../core/models/spot.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import '../feed/video_page.dart';
import 'spot_screen.dart' show compassWord, spotExpiry;

/// One spot: locked until you're standing there, then its message or video.
class SpotDetailScreen extends StatefulWidget {
  const SpotDetailScreen({super.key, required this.code, this.initial});
  final String code;
  final Spot? initial;

  @override
  State<SpotDetailScreen> createState() => _SpotDetailScreenState();
}

class _SpotDetailScreenState extends State<SpotDetailScreen> {
  Spot? _spot;
  String? _error;
  bool _opening = false;

  @override
  void initState() {
    super.initState();
    _spot = widget.initial;
    _reload();
  }

  Future<void> _reload() async {
    final api = context.read<FliqApi>();
    try {
      SpotFix? fix;
      try {
        fix = await SpotLocator.instance.current();
      } on SpotLocationException {
        fix = null;
      }
      final s = await api.spot(widget.code, lat: fix?.lat, lng: fix?.lng);
      if (mounted) setState(() => _spot = s);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _open() async {
    setState(() {
      _opening = true;
      _error = null;
    });
    try {
      final fix = await SpotLocator.instance.current();
      if (!fix.precise) {
        setState(
          () => _error = "Your phone only shares an approximate location with FLIQ. Allow precise location in your phone's settings to open spots.",
        );
        return;
      }
      final s = await context.read<FliqApi>().openSpot(
        widget.code,
        lat: fix.lat,
        lng: fix.lng,
        accuracyM: fix.accuracyM,
      );
      if (mounted) setState(() => _spot = s);
    } on SpotLocationException catch (e) {
      setState(() => _error = e.message);
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Future<void> _report() async {
    const reasons = {
      'stalking': 'Someone is tracking or following me',
      'harassment': 'Harassment or bullying',
      'sexual': 'Sexual content',
      'violence': 'Violence or threats',
      'hate': 'Hate',
      'dangerous': 'Dangerous place or activity',
      'spam': 'Spam',
      'other': 'Something else',
    };
    final reason = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: FliqColors.surface2,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ListTile(title: Text('Why are you reporting this spot?')),
              for (final e in reasons.entries)
                ListTile(
                  key: Key('spot_report_${e.key}'),
                  title: Text(e.value),
                  onTap: () => Navigator.pop(ctx, e.key),
                ),
            ],
          ),
        ),
      ),
    );
    if (reason == null || !mounted) return;
    try {
      await context.read<FliqApi>().reportSpot(widget.code, reason);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            "Thanks. Our team will look at it. If you're in danger, contact local emergency services.",
          ),
        ),
      );
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _delete() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete this spot?'),
        content: const Text('Nobody will be able to find it again.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            key: const Key('spot_delete_yes'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    try {
      await context.read<FliqApi>().deleteSpot(widget.code);
      if (mounted) Navigator.of(context).pop();
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _spot;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Spot'),
        actions: [
          if (s != null && s.mine)
            IconButton(
              key: const Key('spot_delete'),
              tooltip: 'Delete',
              icon: const Icon(Icons.delete_outline),
              onPressed: _delete,
            ),
          if (s != null && !s.mine)
            IconButton(
              key: const Key('spot_report'),
              tooltip: 'Report',
              icon: const Icon(Icons.flag_outlined),
              onPressed: _report,
            ),
        ],
      ),
      body: s == null
          ? Center(
              child: _error != null
                  ? Text(_error!)
                  : const CircularProgressIndicator(),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      backgroundColor: FliqColors.surface3,
                      backgroundImage: s.owner?.avatarUrl != null
                          ? NetworkImage(s.owner!.avatarUrl!)
                          : null,
                      child: s.owner?.avatarUrl == null
                          ? const Icon(Icons.person)
                          : null,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        s.mine
                            ? 'You left this'
                            : '@${s.owner?.username ?? 'someone'} left this',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                if (s.isOpen) ..._content(s) else _locked(s),
                if (_error != null) ...[
                  const SizedBox(height: 16),
                  Text(
                    _error!,
                    key: const Key('spot_detail_error'),
                    style: const TextStyle(color: FliqColors.danger),
                  ),
                ],
                const SizedBox(height: 24),
                if (s.mine) ...[
                  _info(
                    Icons.groups_2_outlined,
                    '${s.finds ?? 0} people found it',
                    key: const Key('spot_finds'),
                  ),
                  _info(
                    Icons.visibility_outlined,
                    spotVisibilities[s.visibility] ?? s.visibility,
                  ),
                  if (s.visibility == 'people')
                    _info(
                      Icons.person_outline,
                      'For ${s.people ?? 0} people you chose',
                    ),
                ],
                _info(Icons.radar_rounded, 'Opens within ${s.radiusM} m'),
                _info(Icons.timer_outlined, spotExpiry(s)),
              ],
            ),
    );
  }

  Widget _info(IconData i, String t, {Key? key}) => Padding(
    key: key,
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      children: [
        Icon(i, size: 18, color: FliqColors.muted),
        const SizedBox(width: 8),
        Expanded(
          child: Text(t, style: const TextStyle(color: FliqColors.muted)),
        ),
      ],
    ),
  );

  Widget _locked(Spot s) => Container(
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: FliqColors.surface2,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: FliqColors.border),
    ),
    child: Column(
      children: [
        const Icon(
          Icons.lock_outline_rounded,
          size: 44,
          color: FliqColors.purple,
        ),
        const SizedBox(height: 10),
        Text(
          s.isVideo ? 'A video is waiting here' : 'A message is waiting here',
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
        Text(
          s.distance == null
              ? 'Go to the place to open it.'
              : '${s.distance} away${s.bearing != null ? ', towards ${compassWord(s.bearing!)}' : ''}. Get within ${s.radiusM} m to open it.',
          textAlign: TextAlign.center,
          style: const TextStyle(color: FliqColors.muted),
        ),
        const SizedBox(height: 16),
        GradientButton(
          key: const Key('spot_open'),
          label: s.canOpen ? 'Open it' : "I'm here, open it",
          icon: Icons.lock_open_rounded,
          loading: _opening,
          onPressed: _opening ? null : _open,
        ),
      ],
    ),
  );

  List<Widget> _content(Spot s) => [
    if (s.text != null)
      Container(
        key: const Key('spot_text_shown'),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [Color(0x338B5CF6), Color(0x22EC4899)],
          ),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Text(s.text!, style: const TextStyle(fontSize: 17)),
      ),
    if (s.video != null)
      ListTile(
        key: const Key('spot_watch'),
        contentPadding: EdgeInsets.zero,
        leading: Container(
          width: 56,
          height: 72,
          decoration: BoxDecoration(
            color: FliqColors.surface3,
            borderRadius: BorderRadius.circular(8),
            image: s.video!.thumbnailUrl != null
                ? DecorationImage(
                    image: NetworkImage(s.video!.thumbnailUrl!),
                    fit: BoxFit.cover,
                  )
                : null,
          ),
          child: const Icon(Icons.play_arrow_rounded),
        ),
        title: Text(s.video!.caption ?? 'Watch the video'),
        subtitle: const Text('Tap to watch'),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => _SpotVideo(videoId: s.video!.id),
          ),
        ),
      ),
  ];
}

class _SpotVideo extends StatefulWidget {
  const _SpotVideo({required this.videoId});
  final String videoId;

  @override
  State<_SpotVideo> createState() => _SpotVideoState();
}

class _SpotVideoState extends State<_SpotVideo> {
  late final _video = context.read<FliqApi>().video(widget.videoId);

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(backgroundColor: Colors.transparent),
    extendBodyBehindAppBar: true,
    body: FutureBuilder(
      future: _video,
      builder: (context, snap) {
        if (snap.hasError) {
          return const Center(
            child: Text(
              "This video couldn't load.",
              style: TextStyle(color: FliqColors.muted),
            ),
          );
        }
        final v = snap.data;
        if (v == null) return const Center(child: CircularProgressIndicator());
        return VideoPage(video: v, isActive: true);
      },
    ),
  );
}
