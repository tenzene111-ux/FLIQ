import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/auth/auth_state.dart';
import '../../core/data/fliq_api.dart';
import '../../core/data/spot_api.dart';
import '../../core/location/spot_location.dart';
import '../../core/models/spot.dart';
import '../../core/models/video.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';

/// Leaves a message or one of your videos exactly where you're standing.
class LeaveSpotScreen extends StatefulWidget {
  const LeaveSpotScreen({super.key, required this.fix});
  final SpotFix fix;

  @override
  State<LeaveSpotScreen> createState() => _LeaveSpotScreenState();
}

class _LeaveSpotScreenState extends State<LeaveSpotScreen> {
  final _text = TextEditingController();
  final _people = TextEditingController();
  String _kind = 'message';
  int _radius = 50;
  String _duration = '24h';
  String _visibility = 'public';
  FliqVideo? _video;
  List<FliqVideo>? _myVideos;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    _people.dispose();
    super.dispose();
  }

  Future<void> _loadVideos() async {
    final me = context.read<AuthState>().user?.username;
    if (me == null || _myVideos != null) return;
    try {
      final v = await context.read<FliqApi>().profileVideos(me);
      if (mounted) setState(() => _myVideos = v);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _submit() async {
    final text = _text.text.trim();
    if (_kind == 'message' && text.isEmpty) {
      setState(() => _error = 'Write a message to leave here.');
      return;
    }
    if (_kind == 'video' && _video == null) {
      setState(() => _error = 'Choose one of your videos.');
      return;
    }
    final people = _people.text
        .split(RegExp(r'[\s,]+'))
        .map((e) => e.replaceFirst('@', '').trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (_visibility == 'people' && people.isEmpty) {
      setState(() => _error = 'Add the username of who this spot is for.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final api = context.read<FliqApi>();
    try {
      // A fresh fix, so the spot goes where you are now.
      final fix = await SpotLocator.instance.current();
      final r = await api.leaveSpot(
        kind: _kind,
        text: _kind == 'message' ? text : null,
        videoId: _kind == 'video' ? _video!.id : null,
        lat: fix.lat,
        lng: fix.lng,
        accuracyM: fix.accuracyM,
        radiusM: _radius,
        visibility: _visibility,
        people: _visibility == 'people' ? people : const [],
        duration: _duration,
      );
      if (!mounted) return;
      final shows = r.showsAt;
      final later =
          shows != null &&
          shows.isAfter(DateTime.now().add(const Duration(minutes: 1)));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _visibility == 'private'
                ? 'Spot left. Only you can see it.'
                : later
                ? 'Spot left. Others will see it in about ${shows.difference(DateTime.now()).inMinutes + 1} minutes.'
                : 'Spot left.',
          ),
        ),
      );
      Navigator.of(context).pop(true);
    } on SpotLocationException catch (e) {
      setState(() => _error = e.message);
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _chips<T>(
    Map<T, String> options,
    T value,
    ValueChanged<T> on,
    String keyPrefix,
  ) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final e in options.entries)
        ChoiceChip(
          key: Key('$keyPrefix${e.key}'),
          label: Text(e.value),
          selected: e.key == value,
          onSelected: (_) => setState(() => on(e.key)),
        ),
    ],
  );

  Widget _label(String t) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 8),
    child: Text(t, style: const TextStyle(fontWeight: FontWeight.w600)),
  );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Leave a spot')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0x1AFBBF24),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0x40FBBF24)),
            ),
            child: const Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.health_and_safety_outlined,
                  color: FliqColors.warning,
                ),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    "This goes exactly where you're standing. Don't leave spots at your home, school or anywhere that shows where you live. Shared spots appear 30 minutes after you leave them, and others only see a rough position.",
                    style: TextStyle(fontSize: 13),
                  ),
                ),
              ],
            ),
          ),
          _label('What to leave'),
          _chips({'message': 'Message', 'video': 'One of my videos'}, _kind, (
            v,
          ) {
            _kind = v;
            if (v == 'video') _loadVideos();
          }, 'spot_kind_'),
          const SizedBox(height: 12),
          if (_kind == 'message')
            TextField(
              key: const Key('spot_text'),
              controller: _text,
              maxLength: 500,
              maxLines: 4,
              minLines: 2,
              decoration: const InputDecoration(
                hintText: 'Say something to whoever finds this place…',
                border: OutlineInputBorder(),
              ),
            )
          else if (_myVideos == null)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_myVideos!.isEmpty)
            const Text(
              'Post a video first, then you can leave it here.',
              style: TextStyle(color: FliqColors.muted),
            )
          else
            SizedBox(
              height: 120,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final v in _myVideos!)
                    GestureDetector(
                      key: Key('spot_video_${v.id}'),
                      onTap: () => setState(() => _video = v),
                      child: Container(
                        width: 80,
                        margin: const EdgeInsets.only(right: 8),
                        decoration: BoxDecoration(
                          color: FliqColors.surface3,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: _video?.id == v.id
                                ? FliqColors.purple
                                : FliqColors.border,
                            width: _video?.id == v.id ? 3 : 1,
                          ),
                          image: (v.thumbnailUrl ?? '').isNotEmpty
                              ? DecorationImage(
                                  image: NetworkImage(v.thumbnailUrl!),
                                  fit: BoxFit.cover,
                                )
                              : null,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          _label('Who can find it'),
          _chips(
            spotVisibilities,
            _visibility,
            (v) => _visibility = v,
            'spot_vis_',
          ),
          if (_visibility == 'people') ...[
            const SizedBox(height: 12),
            TextField(
              key: const Key('spot_people'),
              controller: _people,
              decoration: const InputDecoration(
                hintText: 'Usernames, e.g. @noah',
                helperText:
                    'Only people you follow each other with (up to 10).',
                border: OutlineInputBorder(),
              ),
            ),
          ],
          _label('How close people must be to open it'),
          _chips(
            {25: '25 m', 50: '50 m', 100: '100 m', 200: '200 m'},
            _radius,
            (v) => _radius = v,
            'spot_radius_',
          ),
          _label('How long it stays'),
          _chips(spotDurations, _duration, (v) => _duration = v, 'spot_dur_'),
          if (_error != null) ...[
            const SizedBox(height: 16),
            Text(
              _error!,
              key: const Key('spot_error'),
              style: const TextStyle(color: FliqColors.danger),
            ),
          ],
          const SizedBox(height: 24),
          GradientButton(
            key: const Key('spot_submit'),
            label: 'Leave it here',
            icon: Icons.place_rounded,
            loading: _saving,
            onPressed: _saving ? null : _submit,
          ),
        ],
      ),
    );
  }
}
