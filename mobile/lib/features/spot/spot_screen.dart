import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/fliq_api.dart';
import '../../core/data/spot_api.dart';
import '../../core/location/spot_location.dart';
import '../../core/models/spot.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import 'leave_spot_screen.dart';
import 'spot_ar_screen.dart';
import 'spot_detail_screen.dart';

/// FLIQ SPOT: messages and videos people left at real places around you.
class SpotScreen extends StatefulWidget {
  const SpotScreen({super.key});

  @override
  State<SpotScreen> createState() => _SpotScreenState();
}

class _SpotScreenState extends State<SpotScreen> {
  SpotSettings? _settings;
  SpotFix? _fix;
  NearbySpots? _nearby;
  List<Spot>? _mine;
  SpotLocationException? _locationProblem;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final api = context.read<FliqApi>();
    setState(() {
      _loading = true;
      _error = null;
      _locationProblem = null;
    });
    try {
      final settings = await api.spotSettings();
      final mine = await api.mySpots();
      if (!mounted) return;
      setState(() {
        _settings = settings;
        _mine = mine;
      });
      final fix = await SpotLocator.instance.current();
      final nearby = await api.nearbySpots(fix.lat, fix.lng);
      if (!mounted) return;
      setState(() {
        _fix = fix;
        _nearby = nearby;
      });
    } on SpotLocationException catch (e) {
      if (mounted) setState(() => _locationProblem = e);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _setApproximate(bool on) async {
    try {
      final s = await context.read<FliqApi>().updateSpotSettings(
        approximate: on,
      );
      if (!mounted) return;
      setState(() => _settings = s);
      await _load();
    } on ApiException catch (e) {
      _snack(e.message);
    }
  }

  void _snack(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  bool get _approximate => _settings?.approximate ?? true;

  Future<void> _leave() async {
    if (_approximate) {
      _snack(
        'Turn off approximate location first: a spot goes exactly where you stand.',
      );
      return;
    }
    final fix = _fix;
    if (fix == null) return _load();
    if (!fix.precise) {
      _snack(
        "Your phone only shares an approximate location with FLIQ. Allow precise location in your phone's settings to leave a spot.",
      );
      return;
    }
    final left = await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute(builder: (_) => LeaveSpotScreen(fix: fix)));
    if (left == true && mounted) await _load();
  }

  Future<void> _openSpot(Spot s) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SpotDetailScreen(code: s.code, initial: s),
      ),
    );
    if (mounted) await _load();
  }

  Future<void> _settingsSheet() async {
    final s = _settings ?? const SpotSettings();
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: FliqColors.surface2,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'SPOT privacy',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                key: const Key('spot_settings_approx'),
                contentPadding: EdgeInsets.zero,
                value: s.approximate,
                title: const Text('Approximate location'),
                subtitle: const Text(
                  'FLIQ only uses a rough area (about 1 km). You can browse, but not leave or open spots.',
                ),
                onChanged: (v) {
                  Navigator.pop(ctx);
                  _setApproximate(v);
                },
              ),
              SwitchListTile(
                key: const Key('spot_settings_people'),
                contentPadding: EdgeInsets.zero,
                value: s.peopleSpots != 'nobody',
                title: const Text('Spots left just for me'),
                subtitle: const Text(
                  'People you follow each other with can leave a spot only you can find.',
                ),
                onChanged: (v) async {
                  Navigator.pop(ctx);
                  try {
                    final n = await context.read<FliqApi>().updateSpotSettings(
                      peopleSpots: v ? 'mutuals' : 'nobody',
                    );
                    if (mounted) setState(() => _settings = n);
                  } on ApiException catch (e) {
                    _snack(e.message);
                  }
                },
              ),
              const SizedBox(height: 8),
              const Text(
                "Others never see exactly where a spot is, who found it, or where you are. Your location is only used while SPOT is open and isn't kept.",
                style: TextStyle(color: FliqColors.muted, fontSize: 13),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('SPOT'),
          actions: [
            IconButton(
              key: const Key('spot_ar'),
              tooltip: 'Camera view',
              icon: const Icon(Icons.view_in_ar_rounded),
              onPressed: _nearby == null
                  ? null
                  : () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => SpotArScreen(
                          spots: _nearby!.spots,
                          onOpen: _openSpot,
                        ),
                      ),
                    ),
            ),
            IconButton(
              key: const Key('spot_settings'),
              tooltip: 'Privacy',
              icon: const Icon(Icons.shield_outlined),
              onPressed: _settingsSheet,
            ),
          ],
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Nearby'),
              Tab(text: 'My spots'),
            ],
          ),
        ),
        floatingActionButton: FloatingActionButton.extended(
          key: const Key('spot_leave'),
          onPressed: _loading ? null : _leave,
          icon: const Icon(Icons.add_location_alt_rounded),
          label: const Text('Leave a spot'),
        ),
        body: TabBarView(
          children: [
            RefreshIndicator(onRefresh: _load, child: _nearbyList()),
            RefreshIndicator(onRefresh: _load, child: _mineList()),
          ],
        ),
      ),
    );
  }

  Widget _approxBanner() => Container(
    key: const Key('spot_approx_banner'),
    margin: const EdgeInsets.fromLTRB(16, 12, 16, 4),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: FliqColors.surface2,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: FliqColors.border),
    ),
    child: Row(
      children: [
        Icon(
          _approximate ? Icons.blur_on_rounded : Icons.my_location_rounded,
          color: _approximate ? FliqColors.cyan : FliqColors.success,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            _approximate
                ? 'Approximate location is on. You see spots in your area, but to open or leave one, switch to your exact location.'
                : 'Using your exact location while SPOT is open. Others never see it.',
            style: const TextStyle(fontSize: 13),
          ),
        ),
        Switch(
          key: const Key('spot_precise_switch'),
          value: !_approximate,
          onChanged: (v) => _setApproximate(!v),
        ),
      ],
    ),
  );

  Widget _nearbyList() {
    if (_loading && _nearby == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final problem = _locationProblem;
    if (problem != null) {
      return ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const SizedBox(height: 40),
          const Icon(
            Icons.location_on_outlined,
            size: 56,
            color: FliqColors.purple,
          ),
          const SizedBox(height: 16),
          Text(
            problem.message,
            key: const Key('spot_location_problem'),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          const Text(
            'FLIQ uses your location only while SPOT is open, to show and open spots around you.',
            textAlign: TextAlign.center,
            style: TextStyle(color: FliqColors.muted, fontSize: 13),
          ),
          const SizedBox(height: 20),
          Center(
            child: FilledButton(
              key: const Key('spot_allow_location'),
              onPressed: problem.problem == SpotLocationProblem.deniedForever
                  ? SpotLocator.instance.openSettings
                  : _load,
              child: Text(
                problem.problem == SpotLocationProblem.deniedForever
                    ? 'Open settings'
                    : 'Allow location',
              ),
            ),
          ),
        ],
      );
    }
    if (_error != null) {
      return ListView(
        padding: const EdgeInsets.all(24),
        children: [Text(_error!, textAlign: TextAlign.center)],
      );
    }
    final spots = _nearby?.spots ?? const <Spot>[];
    return ListView(
      padding: const EdgeInsets.only(bottom: 96),
      children: [
        _approxBanner(),
        if (spots.isEmpty)
          const Padding(
            padding: EdgeInsets.fromLTRB(24, 48, 24, 0),
            child: Text(
              'Nothing has been left around here yet.\nLeave the first spot: a message or video people find when they come to this place.',
              textAlign: TextAlign.center,
              style: TextStyle(color: FliqColors.muted),
            ),
          ),
        for (final s in spots) _SpotTile(spot: s, onTap: () => _openSpot(s)),
      ],
    );
  }

  Widget _mineList() {
    final mine = _mine;
    if (mine == null) return const Center(child: CircularProgressIndicator());
    if (mine.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(32),
        children: const [
          Text(
            "Spots you leave show here, with how many people found them.",
            textAlign: TextAlign.center,
            style: TextStyle(color: FliqColors.muted),
          ),
        ],
      );
    }
    return ListView(
      padding: const EdgeInsets.only(bottom: 96),
      children: [
        for (final s in mine) _SpotTile(spot: s, onTap: () => _openSpot(s)),
      ],
    );
  }
}

/// "NE" for 45°.
String compassWord(double deg) {
  const w = ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'];
  return w[((deg % 360) / 45).round() % 8];
}

String spotExpiry(Spot s) {
  final e = s.expiresAt;
  if (e == null) return 'Stays until deleted';
  final left = e.difference(DateTime.now());
  if (left.inMinutes < 60) return 'Gone in ${left.inMinutes.clamp(1, 59)} min';
  if (left.inHours < 48) return 'Gone in ${left.inHours} h';
  return 'Gone in ${left.inDays} days';
}

class _SpotTile extends StatelessWidget {
  const _SpotTile({required this.spot, required this.onTap});
  final Spot spot;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = spot;
    final where = [
      if (s.distance != null) s.distance!,
      if (s.bearing != null) compassWord(s.bearing!),
    ].join(' · ');
    final status = s.mine
        ? '${s.finds ?? 0} found it · ${spotVisibilities[s.visibility] ?? s.visibility} · ${spotExpiry(s)}'
        : s.found
        ? 'Found'
        : s.canOpen
        ? "You're here. Tap to open"
        : 'Get within ${s.radiusM} m to open';
    return ListTile(
      key: Key('spot_${s.code}'),
      onTap: onTap,
      leading: CircleAvatar(
        backgroundColor: s.canOpen && !s.isOpen
            ? FliqColors.purple
            : FliqColors.surface3,
        child: Icon(
          s.isOpen
              ? (s.isVideo
                    ? Icons.play_arrow_rounded
                    : Icons.chat_bubble_outline)
              : Icons.lock_outline_rounded,
          color: Colors.white,
        ),
      ),
      title: Text(
        s.mine
            ? (s.isOpen && s.text != null
                  ? s.text!
                  : 'Your ${s.isVideo ? 'video' : 'message'}')
            : '${s.isVideo ? 'A video' : 'A message'} from @${s.owner?.username ?? 'someone'}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        [if (where.isNotEmpty) where, status].join('\n'),
        style: const TextStyle(color: FliqColors.muted, fontSize: 12),
      ),
      isThreeLine: where.isNotEmpty,
      trailing: s.bearing == null
          ? null
          : Transform.rotate(
              angle: s.bearing! * 3.1415926535 / 180,
              child: const Icon(
                Icons.navigation_rounded,
                color: FliqColors.cyan,
              ),
            ),
    );
  }
}
