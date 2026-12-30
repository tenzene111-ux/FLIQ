import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/fliq_api.dart';
import '../../core/data/realm_api.dart';
import '../../core/models/realm.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../mirror/mirror_engine.dart';
import 'realm_editor_screen.dart';
import 'realm_world.dart';

/// Playing a FLIQ REALM world with whoever else is in it. You walk by
/// dragging (sideways to turn, up and down to walk) or by tapping the map in
/// the 2D view; tap something to walk over and use it. Where you are is sent
/// to the server about once a second, and everyone else comes back with it.
class RealmPlayScreen extends StatefulWidget {
  const RealmPlayScreen({super.key, required this.code});
  final String code;

  /// Tests (and phones that ask for less motion) can start in 2D.
  static bool? prefer2D;

  /// How often to send where you are.
  static Duration tick = const Duration(milliseconds: 1000);

  @override
  State<RealmPlayScreen> createState() => _RealmPlayScreenState();
}

class _RealmPlayScreenState extends State<RealmPlayScreen>
    with SingleTickerProviderStateMixin {
  late final FliqApi _api = context.read<FliqApi>();
  Realm? _realm;
  String? _error;
  MirrorCamera _cam = const MirrorCamera(z: -500);
  List<RealmPlayer> _players = const [];
  final List<RealmEvent> _feed = [];
  final Set<String> _seenEvents = {};
  List<RealmLeader> _board = const [];
  Set<String> _done = {};
  int _points = 0;
  String? _since;
  Timer? _timer;
  bool _sending = false;
  bool? _flat;
  String? _toast;
  Timer? _toastTimer;
  int? _raceNext;
  double _lastScale = 1;

  // Walking somewhere on its own (after a tap).
  late final AnimationController _walk = AnimationController(vsync: this)
    ..addListener(_walkStep);
  MirrorCamera? _from, _to;
  VoidCallback? _arrived;

  static const _speed = 450.0; // units a second, under the server's limit

  double get _limit => 880;

  @override
  void initState() {
    super.initState();
    _enter();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _toastTimer?.cancel();
    _walk.dispose();
    if (_realm != null)
      unawaited(_api.realmLeave(widget.code).catchError((_) {}));
    super.dispose();
  }

  Future<void> _enter() async {
    try {
      final j = await _api.realmJoin(widget.code);
      if (!mounted) return;
      setState(() {
        _realm = j.realm;
        _done = {...j.realm.done};
        _points = j.realm.myPoints;
        _board = j.realm.leaderboard;
        _cam = MirrorCamera(x: j.x, z: j.z, yaw: 0);
        _error = null;
      });
      _timer?.cancel();
      _timer = Timer.periodic(RealmPlayScreen.tick, (_) => _send());
      unawaited(_send());
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _send() async {
    if (_sending || _realm == null) return;
    _sending = true;
    try {
      final t = await _api.realmState(
        widget.code,
        x: _cam.x,
        z: _cam.z,
        yaw: _cam.yaw,
        since: _since,
      );
      if (!mounted) return;
      setState(() {
        if (t.corrected) _cam = _cam.copyWith(x: t.x, z: t.z);
        _players = t.players;
        _board = t.leaderboard;
        _since = t.now;
        for (final e in t.events) {
          if (_seenEvents.add(e.id)) _feed.add(e);
        }
        if (_feed.length > 30) _feed.removeRange(0, _feed.length - 30);
      });
      if (t.version != _realm!.version) unawaited(_reload());
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.statusCode == 409) {
        await _enter();
      } else if (e.statusCode == 403 || e.statusCode == 404) {
        _timer?.cancel();
        setState(() => _error = e.message);
      }
    } catch (_) {
      // A dropped connection: the next tick tries again.
    } finally {
      _sending = false;
    }
  }

  /// The creator changed the world while you're in it.
  Future<void> _reload() async {
    try {
      final r = await _api.realmGet(widget.code);
      if (mounted) setState(() => _realm = r);
    } on ApiException {
      // Keep playing what we have.
    }
  }

  void _say(String text) {
    _toastTimer?.cancel();
    setState(() => _toast = text);
    _toastTimer = Timer(const Duration(milliseconds: 2600), () {
      if (mounted) setState(() => _toast = null);
    });
  }

  // ---------- moving ----------

  void _walkStep() {
    final a = _from, b = _to;
    if (a == null || b == null) return;
    final t = Curves.easeInOut.transform(_walk.value);
    setState(() {
      _cam = MirrorCamera(
        x: a.x + (b.x - a.x) * t,
        z: a.z + (b.z - a.z) * t,
        yaw: a.yaw + turnBetween(a.yaw, b.yaw) * math.min(1, t * 2),
      );
    });
    if (_walk.isCompleted) {
      final done = _arrived;
      _arrived = null;
      done?.call();
    }
  }

  void _walkTo(MirrorCamera to, {VoidCallback? then}) {
    final d = realmDistance(_cam.x, _cam.z, to.x, to.z);
    _from = _cam;
    _to = to;
    _arrived = then;
    _walk.duration = Duration(
      milliseconds: math.max(250, (d / _speed * 1000).round()),
    );
    _walk.forward(from: 0);
  }

  void _drag(ScaleUpdateDetails d) {
    _walk.stop();
    _arrived = null;
    setState(() {
      var cam = _cam.copyWith(yaw: _cam.yaw - d.focalPointDelta.dx * 0.006);
      // Small steps per frame keep walking at a normal speed.
      final step = (d.focalPointDelta.dy * 2).clamp(-8.0, 8.0);
      cam = cam.walk(step, limit: _limit);
      if (d.pointerCount > 1) {
        cam = cam.walk(
          ((d.scale - _lastScale) * 300).clamp(-8.0, 8.0),
          limit: _limit,
        );
        _lastScale = d.scale;
      }
      _cam = cam;
    });
  }

  // ---------- using things ----------

  void _tapObject(RealmObject o) {
    final reach = 150.0;
    if (realmDistance(_cam.x, _cam.z, o.x, o.z) > reach) {
      _walkTo(realmApproach(_cam, o.x, o.z, 110), then: () => _use(o));
    } else {
      _use(o);
    }
  }

  Future<void> _use(RealmObject o) async {
    if (o.type == 'sign') {
      _say(o.label ?? '');
      return;
    }
    if (!o.isInteractive) return;
    int? answer;
    if (o.type == 'quiz') {
      if (_done.contains(o.id)) {
        _say('You already answered this one.');
        return;
      }
      answer = await _ask(o);
      if (answer == null) return;
    }
    // Let the server know exactly where you are first.
    while (_sending) {
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }
    await _send();
    try {
      final r = await _api.realmAct(widget.code, o.id, answer: answer);
      if (!mounted) return;
      final pts = (r['points'] as num?)?.toInt() ?? 0;
      final result = r['result'] as String?;
      setState(() {
        if (pts > 0) _points += pts;
        if ({'collected', 'correct', 'finished'}.contains(result)) {
          _done.add(o.id);
        }
        if (r['next'] != null) _raceNext = (r['next'] as num).toInt();
        if (result == 'finished') _raceNext = null;
      });
      _say(switch (result) {
        'collected' => '+$pts! You found a ${o.type}.',
        'already' => 'Already yours.',
        'correct' => 'Right! +$pts',
        'wrong' => 'Not quite. Try again.',
        'race_started' => 'Race started! Go to checkpoint ${r['next']}.',
        'checkpoint' => 'Checkpoint! Next: ${r['next']} of ${r['total']}.',
        'wrong_order' => 'Go to checkpoint ${r['next']} first.',
        'finished' =>
          'Finished in ${((r['ms'] as num) / 1000).toStringAsFixed(1)} s${pts > 0 ? ' · +$pts' : ''}',
        _ => '',
      });
    } on ApiException catch (e) {
      if (mounted) _say(e.message);
    }
  }

  Future<int?> _ask(RealmObject o) => showModalBottomSheet<int>(
    context: context,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(FliqSizes.pad),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              o.question ?? '',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 12),
            for (var i = 0; i < o.options.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: OutlinedButton(
                  key: Key('realm_answer_$i'),
                  onPressed: () => Navigator.pop(ctx, i),
                  child: Text(o.options[i]),
                ),
              ),
          ],
        ),
      ),
    ),
  );

  Future<void> _chat() async {
    final c = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Say something'),
        content: TextField(
          key: const Key('realm_chat_field'),
          controller: c,
          autofocus: true,
          maxLength: 200,
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          TextButton(
            key: const Key('realm_chat_send'),
            onPressed: () => Navigator.pop(ctx, c.text),
            child: const Text('Send'),
          ),
        ],
      ),
    );
    if (text == null || text.trim().isEmpty) return;
    try {
      await _api.realmChat(widget.code, text.trim());
      unawaited(_send());
    } on ApiException catch (e) {
      if (mounted) _say(e.message);
    }
  }

  void _showBoard() => showModalBottomSheet<void>(
    context: context,
    builder: (ctx) => SafeArea(
      child: ListView(
        key: const Key('realm_board'),
        shrinkWrap: true,
        padding: const EdgeInsets.all(FliqSizes.pad),
        children: [
          const Text(
            'Leaderboard',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          if (_board.isEmpty)
            const Text(
              'No points yet. Be the first!',
              style: TextStyle(color: FliqColors.muted),
            ),
          for (var i = 0; i < _board.length; i++)
            ListTile(
              dense: true,
              leading: Text(
                '${i + 1}',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              title: Text('@${_board[i].user.username}'),
              trailing: Text('${_board[i].points} pts'),
            ),
        ],
      ),
    ),
  );

  Future<void> _report() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Report this world?'),
        content: const Text(
          'Our team checks reported worlds. Worlds reported by several people are hidden.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            key: const Key('realm_report_yes'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Report'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _api.realmReport(widget.code, 'Reported from the app');
      if (mounted) _say('Thanks. Our team will take a look.');
    } on ApiException catch (e) {
      if (mounted) _say(e.message);
    }
  }

  Future<void> _edit() async {
    _timer?.cancel();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => RealmEditorScreen(code: widget.code),
      ),
    );
    if (mounted) await _enter();
  }

  // ---------- drawing ----------

  @override
  Widget build(BuildContext context) {
    final r = _realm;
    final flat =
        _flat ??
        RealmPlayScreen.prefer2D ??
        MediaQuery.of(context).disableAnimations;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: Text(r?.title ?? 'World', overflow: TextOverflow.ellipsis),
        actions: [
          if (r != null) ...[
            IconButton(
              key: const Key('realm_toggle'),
              tooltip: flat ? '3D view' : 'Simple 2D map',
              icon: Icon(flat ? Icons.view_in_ar_rounded : Icons.map_rounded),
              onPressed: () => setState(() => _flat = !flat),
            ),
            if (r.canEdit)
              IconButton(
                key: const Key('realm_edit'),
                tooltip: 'Edit this world',
                icon: const Icon(Icons.edit_rounded),
                onPressed: _edit,
              )
            else
              IconButton(
                key: const Key('realm_report'),
                tooltip: 'Report',
                icon: const Icon(Icons.flag_outlined),
                onPressed: _report,
              ),
          ],
        ],
      ),
      body: _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  _error!,
                  key: const Key('realm_error'),
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : r == null
          ? const Center(child: CircularProgressIndicator())
          : Stack(
              children: [
                Positioned.fill(child: flat ? _map(r) : _world(r)),
                Positioned(left: 12, right: 12, top: 10, child: _hud(r)),
                Positioned(
                  left: 12,
                  bottom: 84,
                  right: 120,
                  child: _feedView(),
                ),
                if (_toast != null)
                  Positioned(
                    left: 24,
                    right: 24,
                    top: 70,
                    child: Center(
                      child: Container(
                        key: const Key('realm_toast'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black87,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Text(
                          _toast!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.white),
                        ),
                      ),
                    ),
                  ),
                Positioned(
                  right: 12,
                  bottom: 20,
                  child: Column(
                    children: [
                      _round(
                        'realm_leaders',
                        Icons.emoji_events_rounded,
                        _showBoard,
                      ),
                      const SizedBox(height: 10),
                      _round('realm_chat', Icons.chat_bubble_rounded, _chat),
                    ],
                  ),
                ),
                Positioned(
                  left: 12,
                  bottom: 24,
                  right: 80,
                  child: Text(
                    flat
                        ? 'Tap the map to walk · tap something to use it'
                        : 'Drag to look and walk · tap something to use it',
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                ),
              ],
            ),
    );
  }

  Widget _round(String key, IconData icon, VoidCallback onTap) => Material(
    color: Colors.black54,
    shape: const CircleBorder(),
    child: IconButton(
      key: Key(key),
      icon: Icon(icon, color: Colors.white),
      onPressed: onTap,
    ),
  );

  Widget _hud(Realm r) {
    final total = r.objects.where((o) => o.isCollectible).length;
    final found = r.objects
        .where((o) => o.isCollectible && _done.contains(o.id))
        .length;
    final checkpoints = r.objects.where((o) => o.type == 'checkpoint').length;
    Widget chip(String key, IconData icon, String text) => Container(
      key: Key(key),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.black54,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: Colors.white),
          const SizedBox(width: 4),
          Text(text, style: const TextStyle(color: Colors.white, fontSize: 13)),
        ],
      ),
    );
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      children: [
        chip('realm_points', Icons.bolt_rounded, '$_points pts'),
        chip(
          'realm_here',
          Icons.people_alt_rounded,
          '${_players.length + 1} here',
        ),
        if (total > 0)
          chip('realm_found', Icons.star_rounded, '$found / $total found'),
        if (checkpoints > 0)
          chip(
            'realm_race',
            Icons.flag_rounded,
            _raceNext == null
                ? 'Race: start at 1'
                : 'Race: next $_raceNext / $checkpoints',
          ),
        chip(
          'realm_ai_label',
          Icons.auto_awesome_rounded,
          r.aiMade ? 'Set up with AI' : 'By @${r.owner.username}',
        ),
      ],
    );
  }

  Widget _feedView() {
    final recent = _feed.reversed.take(4).toList().reversed;
    return IgnorePointer(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final e in recent)
            Container(
              margin: const EdgeInsets.only(top: 4),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: Colors.black45,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: '@${e.user.username} ',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    TextSpan(text: e.line),
                  ],
                ),
                style: const TextStyle(color: Colors.white, fontSize: 13),
              ),
            ),
        ],
      ),
    );
  }

  List<RealmObject> _visible(Realm r) => r.objects
      .where((o) => !(o.isCollectible && _done.contains(o.id)))
      .toList();

  Widget _world(Realm r) {
    final palette = realmPalette(r.theme);
    final things = _visible(r);
    return LayoutBuilder(
      builder: (context, box) {
        final size = Size(box.maxWidth, box.maxHeight);
        final places = [
          for (final o in things) realmPlace(o.x, o.z, o.type, _cam),
          for (final p in _players) realmPlace(p.x, p.z, 'player', _cam),
        ];
        final eye = realmEye(_cam);
        final drawn = projectAll(places, eye, size, horizon: kHorizon);
        return GestureDetector(
          key: const Key('realm_3d'),
          behavior: HitTestBehavior.opaque,
          onScaleStart: (_) => _lastScale = 1,
          onScaleUpdate: _drag,
          child: Stack(
            clipBehavior: Clip.hardEdge,
            children: [
              Positioned.fill(
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: RealmGroundPainter(
                      cam: eye,
                      palette: palette,
                      template: r.template,
                      radius: 900,
                    ),
                  ),
                ),
              ),
              for (final p in drawn)
                Positioned(
                  left: 0,
                  top: 0,
                  child: Transform(
                    transform: p.matrix,
                    child: p.index < things.length
                        ? GestureDetector(
                            onTap: () => _tapObject(things[p.index]),
                            child: RealmThing(
                              key: Key('realm_obj_${things[p.index].id}'),
                              object: things[p.index],
                              accent: palette.accent,
                              near:
                                  realmDistance(
                                    _cam.x,
                                    _cam.z,
                                    things[p.index].x,
                                    things[p.index].z,
                                  ) <
                                  150,
                            ),
                          )
                        : RealmAvatar(
                            key: Key(
                              'realm_player_${_players[p.index - things.length].user.username}',
                            ),
                            user: _players[p.index - things.length].user,
                            accent: palette.accent,
                          ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _map(Realm r) {
    final palette = realmPalette(r.theme);
    final things = _visible(r);
    return LayoutBuilder(
      builder: (context, box) {
        final size = Size(box.maxWidth, box.maxHeight);
        return GestureDetector(
          key: const Key('realm_2d'),
          behavior: HitTestBehavior.opaque,
          onTapUp: (d) {
            final (x, z) = realmFromMap(d.localPosition, size, 900);
            final c = MirrorCamera(
              x: x,
              z: z,
              yaw: math.atan2(x - _cam.x, z - _cam.z),
            );
            _walkTo(c);
          },
          child: Stack(
            children: [
              Positioned.fill(
                child: CustomPaint(
                  painter: RealmMapPainter(
                    radius: 900,
                    palette: palette,
                    template: r.template,
                    me: _cam,
                    players: _players,
                  ),
                ),
              ),
              for (final o in things)
                Builder(
                  builder: (_) {
                    final at = realmToMap(o.x, o.z, size, 900);
                    return Positioned(
                      left: at.dx - 18,
                      top: at.dy - 18,
                      child: GestureDetector(
                        key: Key('realm_map_${o.id}'),
                        onTap: () => _tapObject(o),
                        child: SizedBox(
                          width: 36,
                          height: 36,
                          child: Icon(
                            realmIconOf(o.type),
                            color: realmColourOf(o.type, palette.accent),
                            size: o.isInteractive ? 30 : 24,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              for (final p in _players)
                Builder(
                  builder: (_) {
                    final at = realmToMap(p.x, p.z, size, 900);
                    return Positioned(
                      left: at.dx + 8,
                      top: at.dy - 8,
                      child: Text(
                        p.user.username,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                        ),
                      ),
                    );
                  },
                ),
            ],
          ),
        );
      },
    );
  }
}
