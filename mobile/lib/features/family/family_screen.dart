import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/family_api.dart';
import '../../core/data/fliq_api.dart';
import '../../core/models/family.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import '../feed/format.dart';
import 'family_format.dart';
import 'family_guard.dart';
import 'family_pair_screens.dart';
import 'family_teen_screen.dart';
import 'family_week.dart';

/// Settings → Family Pairing: a parent's teens, or a teen's parent.
class FamilyScreen extends StatefulWidget {
  const FamilyScreen({super.key});

  @override
  State<FamilyScreen> createState() => _FamilyScreenState();
}

class _FamilyScreenState extends State<FamilyScreen> {
  late final FliqApi _api = context.read<FliqApi>();
  FamilyOverview? _family;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      _show(await _api.family());
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _show(FamilyOverview f) {
    if (!mounted) return;
    setState(() => _family = f);
    // The time limits start (or stop) on this phone straight away.
    context.read<FamilyGuard?>()?.use(f);
  }

  Future<void> _open(Widget page) async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => page));
    if (mounted) await _load();
  }

  Future<void> _leave({required bool stay}) async {
    if (!stay) {
      final yes = await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: const Text('Leave Family Pairing?'),
          content: const Text(
            "Your parent is told now, and their settings stay on for 48 hours. You can change your mind until then.",
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(d).pop(false),
              child: const Text('Cancel'),
            ),
            TextButton(
              key: const Key('family_leave_yes'),
              onPressed: () => Navigator.of(d).pop(true),
              child: const Text('Leave'),
            ),
          ],
        ),
      );
      if (yes != true) return;
    }
    try {
      _show(await _api.leaveFamily(stay: stay));
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final f = _family;
    return Scaffold(
      appBar: AppBar(title: const Text('Family Pairing')),
      body: f == null
          ? Center(
              child: _error == null
                  ? const CircularProgressIndicator()
                  : TextButton(
                      onPressed: _load,
                      child: Text('$_error\nTap to try again'),
                    ),
            )
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: f.parent != null
                    ? _asTeen(f.parent!)
                    : f.teens.isNotEmpty
                    ? _asParent(f.teens)
                    : _start(),
              ),
            ),
    );
  }

  List<Widget> _start() => [
    const SizedBox(height: 24),
    const Icon(
      Icons.family_restroom_rounded,
      size: 64,
      color: FliqColors.magenta,
    ),
    const SizedBox(height: 16),
    const Text(
      'Look after your teen on FLIQ',
      textAlign: TextAlign.center,
      style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
    ),
    const SizedBox(height: 8),
    const Text(
      "Connect your account to your teen's to set screen time, time away, who can message them, and what they see.",
      textAlign: TextAlign.center,
      style: TextStyle(color: FliqColors.muted),
    ),
    const SizedBox(height: 28),
    GradientButton(
      key: const Key('family_i_am_parent'),
      label: "I'm the parent",
      onPressed: () => _open(const FamilyCodeScreen()),
    ),
    const SizedBox(height: 12),
    OutlinedButton(
      key: const Key('family_i_am_teen'),
      onPressed: () => _open(const FamilyJoinScreen()),
      child: const Text("I'm the teen"),
    ),
  ];

  List<Widget> _asParent(List<FamilyTeen> teens) => [
    for (final t in teens)
      ListTile(
        key: Key('family_teen_${t.user.username}'),
        contentPadding: EdgeInsets.zero,
        leading: Avatar(
          url: t.user.avatarUrl,
          name: t.user.displayName,
          size: 48,
        ),
        title: Text(t.user.displayName),
        subtitle: Text(
          t.askedAt != null
              ? 'Asking for more time'
              : '${minutesText(secondsOnDay(t.days, dayKey(DateTime.now())) ~/ 60)} today',
          style: t.askedAt != null
              ? const TextStyle(color: FliqColors.magenta)
              : null,
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => _open(FamilyTeenScreen(teen: t)),
      ),
    const SizedBox(height: 12),
    OutlinedButton.icon(
      key: const Key('family_add_teen'),
      onPressed: () => _open(const FamilyCodeScreen()),
      icon: const Icon(Icons.add),
      label: const Text('Add another teen'),
    ),
  ];

  List<Widget> _asTeen(FamilyParent p) {
    final r = p.rules;
    Widget row(IconData icon, String label, String value) => ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon),
      title: Text(label),
      trailing: Text(value, style: const TextStyle(color: FliqColors.muted)),
    );
    return [
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Avatar(
          url: p.user.avatarUrl,
          name: p.user.displayName,
          size: 48,
        ),
        title: Text('Paired with ${p.user.displayName}'),
        subtitle: Text('@${p.user.username}'),
      ),
      const SizedBox(height: 8),
      FamilyWeek(days: p.days),
      const SizedBox(height: 8),
      row(
        Icons.hourglass_bottom_rounded,
        'Daily screen time',
        r.dailyMinutes == 0 ? 'No limit' : minutesText(r.dailyMinutes),
      ),
      row(
        Icons.bedtime_outlined,
        'Time away',
        r.awayFrom == null
            ? 'Off'
            : '${clockTime(context, r.awayFrom!)} to ${clockTime(context, r.awayTo!)}',
      ),
      row(Icons.search, 'Search', r.searchOff ? 'Off' : 'On'),
      row(
        Icons.chat_bubble_outline,
        'Messages',
        r.messagesFrom == 'none'
            ? 'Only ${p.user.displayName}'
            : messagesText(r.messagesFrom),
      ),
      row(
        Icons.lock_outline,
        'Private account',
        r.privateOnly ? 'Always on' : 'Up to you',
      ),
      row(Icons.block, 'Blocked words', '${r.words.length}'),
      const SizedBox(height: 16),
      if (r.endsAt == null)
        OutlinedButton(
          key: const Key('family_leave'),
          onPressed: () => _leave(stay: false),
          child: const Text('Leave Family Pairing'),
        )
      else ...[
        Text(
          "You left. These settings stop on ${MaterialLocalizations.of(context).formatMediumDate(r.endsAt!.toLocal())} at ${TimeOfDay.fromDateTime(r.endsAt!.toLocal()).format(context)}.",
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 12),
        OutlinedButton(
          key: const Key('family_stay'),
          onPressed: () => _leave(stay: true),
          child: const Text('Stay paired'),
        ),
      ],
    ];
  }
}
