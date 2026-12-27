import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/auth/fliq_user.dart';
import '../../core/data/fliq_api.dart';
import '../../core/data/live_fans_api.dart';
import '../../core/models/live_fans.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import '../feed/format.dart';

// LIVE Fan Clubs, like TikTok's: send Heart Me to join, earn points by
// watching, commenting and sending gifts, and wear the level as a badge.

/// The badge's colours change every 10 levels.
List<Color> _levelColors(int level) => switch ((level - 1) ~/ 10) {
  0 => const [Color(0xFFEC4899), Color(0xFFBE185D)],
  1 => const [Color(0xFF8B5CF6), Color(0xFF6D28D9)],
  2 => const [Color(0xFF3B82F6), Color(0xFF1D4ED8)],
  3 => const [Color(0xFFF97316), Color(0xFFC2410C)],
  _ => const [Color(0xFFCA8A04), Color(0xFF854D0E)],
};

/// The club's heart, its member's level and its name.
class FanBadge extends StatelessWidget {
  const FanBadge({
    super.key,
    required this.level,
    this.name,
    this.paused = false,
  });

  final int level;
  final String? name;
  final bool paused;

  @override
  Widget build(BuildContext context) => Semantics(
    label: '${name ?? 'Fan Club'} level $level${paused ? ', paused' : ''}',
    excludeSemantics: true,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        gradient: paused ? null : LinearGradient(colors: _levelColors(level)),
        color: paused ? Colors.white24 : null,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.favorite, size: 10, color: Colors.white),
          const SizedBox(width: 3),
          Text(
            name == null ? '$level' : '$level  $name',
            style: const TextStyle(
              fontSize: 10,
              height: 1.2,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
        ],
      ),
    ),
  );
}

/// In the room: "Join" for newcomers, my badge once I'm in, and the host's way
/// to their own club.
class FanClubPill extends StatelessWidget {
  const FanClubPill({
    super.key,
    required this.club,
    required this.isHost,
    required this.onTap,
  });

  final RoomFanClub club;
  final bool isHost;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final level = club.level;
    return Semantics(
      button: true,
      label: isHost
          ? 'Your Fan Club'
          : level == null
          ? 'Join the Fan Club'
          : '${club.name}, level $level',
      excludeSemantics: true,
      child: Material(
        color: Colors.black54,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          key: const Key('fan_club_pill'),
          onTap: onTap,
          borderRadius: BorderRadius.circular(20),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: level != null
                ? FanBadge(level: level, name: club.name, paused: club.paused)
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.favorite,
                        size: 16,
                        color: FliqColors.pink,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        isHost ? club.name : 'Join club',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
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

/// A creator's Fan Club. With [liveId] (opened from their LIVE) people can
/// join it. Creators open their own to name it, switch it off or take someone
/// out.
class FanClubSheet extends StatefulWidget {
  const FanClubSheet({
    super.key,
    required this.api,
    required this.username,
    this.liveId,
    this.onChanged,
  });

  final FliqApi api;
  final String username;
  final String? liveId;
  final VoidCallback? onChanged;

  @override
  State<FanClubSheet> createState() => _FanClubSheetState();
}

class _FanClubSheetState extends State<FanClubSheet> {
  FanClubPage? _page;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final page = await widget.api.fanClub(widget.username);
      if (mounted) {
        setState(() {
          _page = page;
          _error = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = "Couldn't load the Fan Club.");
    }
  }

  /// Does one thing, then shows the club as it is now.
  Future<void> _do(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await action();
      widget.onChanged?.call();
      await _load();
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text("That didn't work. Try again.")),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _join(FanClubPage p) => _do(() async {
    // The gift is what joins, so without the coins nothing happens.
    await widget.api.sendGiftOnce(widget.liveId!, p.joinGift!.id);
    if (p.followStatus == 'none') {
      await widget.api.setFollowing(p.host.username, true);
    }
  });

  Future<bool> _sure(String title, String text, String yes) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(title),
          content: Text(text),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: Text(yes),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _leave(FanClubPage p) async {
    final sure = await _sure(
      'Leave ${p.name}?',
      "You'll lose your level and points. If you join again, you start from "
          'level 1.',
      'Leave',
    );
    if (sure) await _do(() => widget.api.leaveFanClub(p.host.username));
  }

  Future<void> _remove(FanRow m) async {
    final sure = await _sure(
      'Remove @${m.user.username}?',
      'They lose their level. They can join again unless you block them.',
      'Remove',
    );
    if (sure) await _do(() => widget.api.removeFan(m.user.username));
  }

  Future<void> _rename(FanClubPage p) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _ClubNameDialog(current: p.name),
    );
    if (name != null) await _do(() => widget.api.updateFanClub(name: name));
  }

  @override
  Widget build(BuildContext context) {
    final p = _page;
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.7,
        child: p == null
            ? Center(
                child: _error == null
                    ? const CircularProgressIndicator()
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(_error!),
                          TextButton(
                            onPressed: _load,
                            child: const Text('Try again'),
                          ),
                        ],
                      ),
              )
            : ListView(
                padding: const EdgeInsets.symmetric(vertical: 20),
                children: [
                  _header(p),
                  if (p.isHost)
                    ..._settings(p)
                  else if (p.me == null)
                    _joinPart(p)
                  else
                    _mine(p, p.me!),
                  if (!p.isHost) _tasks(p),
                  _members(p),
                  if (p.me != null)
                    TextButton(
                      key: const Key('leave_fan_club'),
                      onPressed: _busy ? null : () => _leave(p),
                      child: const Text(
                        'Leave Fan Club',
                        style: TextStyle(color: FliqColors.muted),
                      ),
                    ),
                ],
              ),
      ),
    );
  }

  Widget _header(FanClubPage p) => Column(
    children: [
      Avatar(url: p.host.avatarUrl, name: p.host.displayName, size: 64),
      const SizedBox(height: 10),
      Text(
        p.name,
        style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
      ),
      const SizedBox(height: 2),
      Text(
        '@${p.host.username} · ${formatCount(p.memberCount)} '
        '${p.memberCount == 1 ? 'member' : 'members'}',
        style: const TextStyle(fontSize: 13, color: FliqColors.muted),
      ),
      const SizedBox(height: 16),
    ],
  );

  Widget _joinPart(FanClubPage p) {
    final gift = p.joinGift;
    final canJoin = gift != null && widget.liveId != null;
    final coins = gift == null
        ? ''
        : '${gift.coinCost} ${gift.coinCost == 1 ? 'coin' : 'coins'}';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Column(
        children: [
          Text(
            canJoin
                ? 'Get a badge next to your name in this LIVE, and raise its '
                      'level by joining in.'
                : 'Join from one of their LIVEs by sending Heart Me.',
            textAlign: TextAlign.center,
            style: const TextStyle(color: FliqColors.muted),
          ),
          if (canJoin) ...[
            const SizedBox(height: 14),
            GradientButton(
              key: const Key('join_fan_club'),
              label: p.followStatus == 'none'
                  ? 'Follow and join · $coins'
                  : 'Send ${gift.emoji} ${gift.name} to join · $coins',
              loading: _busy,
              onPressed: () => _join(p),
            ),
          ],
        ],
      ),
    );
  }

  Widget _mine(FanClubPage p, FanMembership me) {
    final next = me.nextLevelPoints;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              FanBadge(level: me.level, name: p.name, paused: me.paused),
              const Spacer(),
              Text(
                next == null
                    ? '${formatCoins(me.points)} points'
                    : '${formatCoins(me.points)} / ${formatCoins(next)} points',
                style: const TextStyle(fontSize: 12, color: FliqColors.muted),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: me.progress,
              minHeight: 8,
              color: FliqColors.pink,
              backgroundColor: Colors.white12,
            ),
          ),
          if (me.paused) ...[
            const SizedBox(height: 10),
            const Text(
              'Paused: your badge is hidden. Earn a point to bring it back.',
              style: TextStyle(fontSize: 13, color: FliqColors.warning),
            ),
          ],
        ],
      ),
    );
  }

  Widget _tasks(FanClubPage p) {
    final r = p.rules;
    Widget task(IconData icon, String what, String points, [String? done]) =>
        ListTile(
          dense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 24),
          leading: Icon(icon, size: 22),
          title: Text(what, style: const TextStyle(fontSize: 14)),
          subtitle: done == null || p.me == null ? null : Text(done),
          trailing: Text(
            points,
            style: const TextStyle(
              color: FliqColors.pink,
              fontWeight: FontWeight.w600,
            ),
          ),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _Title('Earn points'),
        task(
          Icons.live_tv_outlined,
          'Watch a minute of LIVE',
          '+${r.watchPoints}',
          '${p.me?.watchedToday ?? 0} of ${r.watchMinutesPerDay} today',
        ),
        task(
          Icons.chat_bubble_outline,
          'Comment',
          '+${r.chatPoints}',
          '${p.me?.commentsToday ?? 0} of ${r.chatsPerDay} today',
        ),
        task(
          Icons.card_giftcard,
          'Send a gift',
          '+${r.giftPointsPerCoin} per coin',
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 6, 24, 0),
          child: Text(
            'Your badge pauses if you earn nothing for ${r.pauseAfterDays} '
            'days after a LIVE.',
            style: const TextStyle(fontSize: 12, color: FliqColors.muted),
          ),
        ),
      ],
    );
  }

  List<Widget> _settings(FanClubPage p) => [
    ListTile(
      key: const Key('rename_fan_club'),
      contentPadding: const EdgeInsets.symmetric(horizontal: 24),
      title: const Text('Name on the badge'),
      subtitle: Text(p.name),
      trailing: const Icon(Icons.chevron_right),
      onTap: _busy ? null : () => _rename(p),
    ),
    SwitchListTile(
      key: const Key('fan_club_switch'),
      contentPadding: const EdgeInsets.symmetric(horizontal: 24),
      title: const Text('Fan Club'),
      subtitle: const Text('Fans join by sending Heart Me in your LIVE'),
      value: p.enabled,
      onChanged: _busy
          ? null
          : (on) => _do(() => widget.api.updateFanClub(enabled: on)),
    ),
  ];

  Widget _members(FanClubPage p) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const _Title('Top members'),
      if (p.members.isEmpty)
        const Padding(
          padding: EdgeInsets.fromLTRB(24, 8, 24, 16),
          child: Text(
            'No one has joined yet.',
            style: TextStyle(color: FliqColors.muted),
          ),
        ),
      for (final (i, m) in p.members.indexed)
        ListTile(
          dense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 24),
          leading: RankedAvatar(place: i + 1, user: m.user),
          title: Text('@${m.user.username}', overflow: TextOverflow.ellipsis),
          subtitle: Text('${formatCoins(m.points)} points'),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              FanBadge(level: m.level, paused: m.paused),
              if (p.isHost)
                IconButton(
                  tooltip: 'Remove @${m.user.username}',
                  onPressed: _busy ? null : () => _remove(m),
                  icon: const Icon(Icons.person_remove_outlined, size: 20),
                ),
            ],
          ),
        ),
    ],
  );
}

class _Title extends StatelessWidget {
  const _Title(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(24, 24, 24, 4),
    child: Text(
      text,
      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
    ),
  );
}

class _ClubNameDialog extends StatefulWidget {
  const _ClubNameDialog({required this.current});
  final String current;

  @override
  State<_ClubNameDialog> createState() => _ClubNameDialogState();
}

class _ClubNameDialogState extends State<_ClubNameDialog> {
  late final _name = TextEditingController(text: widget.current);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _done() {
    final name = _name.text.trim();
    if (name.isNotEmpty) Navigator.of(context).pop(name);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Name your Fan Club'),
    content: TextField(
      key: const Key('fan_club_name'),
      controller: _name,
      autofocus: true,
      maxLength: 12,
      onSubmitted: (_) => _done(),
      decoration: const InputDecoration(
        hintText: 'What your fans call themselves',
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _done, child: const Text('Save')),
    ],
  );
}

/// Someone's place in a list and their picture.
class RankedAvatar extends StatelessWidget {
  const RankedAvatar({super.key, required this.place, required this.user});
  final int place;
  final FliqUser user;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      SizedBox(
        width: 28,
        child: Text(
          '$place',
          style: TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 15,
            color: switch (place) {
              1 => const Color(0xFFFFD54F),
              2 => const Color(0xFFCBD5E1),
              3 => const Color(0xFFE0995E),
              _ => FliqColors.muted,
            },
          ),
        ),
      ),
      Avatar(url: user.avatarUrl, name: user.displayName, size: 36),
    ],
  );
}

/// Settings → Fan Clubs: the ones I'm in, and my own.
class MyFanClubsScreen extends StatefulWidget {
  const MyFanClubsScreen({super.key, required this.username});

  /// Me.
  final String username;

  @override
  State<MyFanClubsScreen> createState() => _MyFanClubsScreenState();
}

class _MyFanClubsScreenState extends State<MyFanClubsScreen> {
  late final _api = context.read<FliqApi>();
  late Future<List<MyFanClub>> _load = _api.myFanClubs();

  void _again() => setState(() {
    _load = _api.myFanClubs();
  });

  Future<void> _open(String username) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: FliqColors.surface2,
      builder: (_) => FanClubSheet(api: _api, username: username),
    );
    if (mounted) _again();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Fan Clubs')),
    body: FutureBuilder<List<MyFanClub>>(
      future: _load,
      builder: (context, snap) {
        final clubs = snap.data;
        return ListView(
          children: [
            ListTile(
              key: const Key('own_fan_club'),
              leading: const Icon(Icons.favorite_outline),
              title: const Text('Your Fan Club'),
              subtitle: const Text('Name, members and on or off'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _open(widget.username),
            ),
            const _Title("Clubs you're in"),
            if (snap.hasError)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  children: [
                    const Text("Couldn't load your clubs."),
                    TextButton(
                      onPressed: _again,
                      child: const Text('Try again'),
                    ),
                  ],
                ),
              )
            else if (clubs == null)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (clubs.isEmpty)
              const Padding(
                padding: EdgeInsets.fromLTRB(24, 8, 24, 0),
                child: Text(
                  'None yet. Send Heart Me in a LIVE to join one.',
                  style: TextStyle(color: FliqColors.muted),
                ),
              )
            else
              for (final c in clubs)
                ListTile(
                  leading: Avatar(
                    url: c.host.avatarUrl,
                    name: c.host.displayName,
                    size: 40,
                  ),
                  title: Text('@${c.host.username}'),
                  subtitle: Text(c.name),
                  trailing: FanBadge(level: c.me.level, paused: c.me.paused),
                  onTap: () => _open(c.host.username),
                ),
          ],
        );
      },
    ),
  );
}
