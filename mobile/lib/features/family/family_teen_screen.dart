import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/family_api.dart';
import '../../core/data/fliq_api.dart';
import '../../core/models/family.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../feed/format.dart';
import '../profile/profile_screen.dart';
import 'family_format.dart';
import 'family_week.dart';

/// A parent's view of one teen: time spent, and the rules.
class FamilyTeenScreen extends StatefulWidget {
  const FamilyTeenScreen({super.key, required this.teen});
  final FamilyTeen teen;

  @override
  State<FamilyTeenScreen> createState() => _FamilyTeenScreenState();
}

class _FamilyTeenScreenState extends State<FamilyTeenScreen> {
  late final FliqApi _api = context.read<FliqApi>();
  late FamilyRules _rules = widget.teen.rules;
  late bool _asked = widget.teen.askedAt != null;
  bool _busy = false;

  String get _username => widget.teen.user.username;
  String get _name => widget.teen.user.displayName;

  void _say(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<bool> _run(Future<void> Function() step) async {
    setState(() => _busy = true);
    try {
      await step();
      return true;
    } on ApiException catch (e) {
      if (mounted) _say(e.message);
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _set(Map<String, dynamic> changes) => _run(() async {
    final rules = await _api.setFamilyRules(_username, changes);
    if (mounted) setState(() => _rules = rules);
  });

  Future<void> _more(int minutes) async {
    final ok = await _run(() async {
      final rules = await _api.giveMoreTime(_username, minutes);
      if (mounted) {
        setState(() {
          _rules = rules;
          _asked = false;
        });
      }
    });
    if (ok && mounted) _say('$_name has $minutes more minutes from now');
  }

  Future<T?> _pick<T>(String title, Map<T, String> options, T current) =>
      showModalBottomSheet<T>(
        context: context,
        isScrollControlled: true,
        builder: (sheet) => SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: Text(
                    title,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                for (final e in options.entries)
                  ListTile(
                    key: Key('family_option_${e.key}'),
                    title: Text(e.value),
                    trailing: e.key == current ? const Icon(Icons.check) : null,
                    onTap: () => Navigator.of(sheet).pop(e.key),
                  ),
              ],
            ),
          ),
        ),
      );

  Future<void> _pickLimit() async {
    final m = await _pick('Daily screen time', {
      0: 'No limit',
      for (final m in const [30, 40, 60, 90, 120, 180]) m: minutesText(m),
    }, _rules.dailyMinutes);
    if (m != null) await _set({'dailyMinutes': m});
  }

  Future<int?> _pickTime(int start, String help) async {
    final t = await showTimePicker(
      context: context,
      helpText: help,
      initialTime: TimeOfDay(hour: start ~/ 60, minute: start % 60),
    );
    return t == null ? null : t.hour * 60 + t.minute;
  }

  Future<void> _pickAway() async {
    final from = await _pickTime(_rules.awayFrom ?? 21 * 60, 'FLIQ closes at');
    if (from == null || !mounted) return;
    final to = await _pickTime(_rules.awayTo ?? 7 * 60, 'FLIQ opens at');
    if (to != null) await _set({'awayFrom': from, 'awayTo': to});
  }

  Future<void> _pickMessages() async {
    final m = await _pick('Who can message $_name', {
      for (final from in const ['everyone', 'followers', 'none'])
        from: messagesText(from),
    }, _rules.messagesFrom);
    if (m != null) await _set({'messagesFrom': m});
  }

  Future<void> _addWord() async {
    final word = await showDialog<String>(
      context: context,
      builder: (_) => const _WordDialog(),
    );
    final w = word?.trim() ?? '';
    if (w.isEmpty || _rules.words.contains(w)) return;
    await _set({
      'words': [..._rules.words, w],
    });
  }

  Future<void> _end() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('End pairing with $_name?'),
        content: const Text(
          'All the limits you set stop straight away, and they are told.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(d).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            key: const Key('family_end_yes'),
            onPressed: () => Navigator.of(d).pop(true),
            child: const Text('End pairing'),
          ),
        ],
      ),
    );
    if (yes != true) return;
    final ok = await _run(() => _api.unpairTeen(_username));
    if (ok && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.teen, r = _rules;
    final limited = r.dailyMinutes > 0 || r.awayFrom != null;
    return Scaffold(
      appBar: AppBar(title: Text(_name)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Avatar(
              url: t.user.avatarUrl,
              name: t.user.displayName,
              size: 48,
            ),
            title: Text('@$_username'),
            subtitle: Text(
              '${formatCount(t.followers)} followers · ${formatCount(t.following)} following',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => ProfileScreen(username: _username),
              ),
            ),
          ),
          if (r.endsAt != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                '$_name left Family Pairing. Your settings stop on ${MaterialLocalizations.of(context).formatMediumDate(r.endsAt!.toLocal())}.',
                style: const TextStyle(color: FliqColors.warning),
              ),
            ),
          FamilyWeek(days: t.days),
          if (_asked || limited) ...[
            const SizedBox(height: 16),
            Text(
              _asked ? '$_name is asking for more time' : 'Give more time',
              key: const Key('family_more_title'),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                for (final m in const [15, 30, 60])
                  ActionChip(
                    key: Key('family_more_$m'),
                    label: Text(minutesText(m)),
                    onPressed: _busy ? null : () => _more(m),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 16),
          _row(
            'limit',
            Icons.hourglass_bottom_rounded,
            'Daily screen time',
            r.dailyMinutes == 0 ? 'No limit' : minutesText(r.dailyMinutes),
            _pickLimit,
          ),
          SwitchListTile(
            key: const Key('family_away'),
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.bedtime_outlined),
            title: const Text('Time away'),
            subtitle: Text(
              r.awayFrom == null
                  ? 'Close FLIQ for part of every day'
                  : '${clockTime(context, r.awayFrom!)} to ${clockTime(context, r.awayTo!)}',
            ),
            value: r.awayFrom != null,
            activeThumbColor: Colors.black,
            activeTrackColor: FliqColors.magenta,
            onChanged: _busy
                ? null
                : (on) => on
                      ? _pickAway()
                      : _set({'awayFrom': null, 'awayTo': null}),
          ),
          const Text(
            'Screen time and time away work in the FLIQ phone app, not on the website.',
            style: TextStyle(color: FliqColors.muted, fontSize: 12),
          ),
          const Divider(height: 32),
          _switch(
            'search',
            Icons.search,
            'Search',
            'Can look for videos and people',
            !r.searchOff,
            (on) => _set({'searchOff': !on}),
          ),
          _row(
            'messages',
            Icons.chat_bubble_outline,
            'Who can message $_name',
            messagesText(r.messagesFrom),
            _pickMessages,
          ),
          _switch(
            'private',
            Icons.lock_outline,
            'Keep account private',
            'Only followers they approve see their videos',
            r.privateOnly,
            (on) => _set({'privateOnly': on}),
          ),
          const Divider(height: 32),
          const Text(
            'Blocked words',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          const Text(
            'Videos with these words or hashtags stay out of their feed.',
            style: TextStyle(color: FliqColors.muted, fontSize: 13),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              for (final w in r.words)
                InputChip(
                  label: Text(w),
                  onDeleted: _busy
                      ? null
                      : () => _set({
                          'words': [
                            for (final x in r.words)
                              if (x != w) x,
                          ],
                        }),
                ),
              ActionChip(
                key: const Key('family_add_word'),
                avatar: const Icon(Icons.add, size: 18),
                label: const Text('Add'),
                onPressed: _busy ? null : _addWord,
              ),
            ],
          ),
          const SizedBox(height: 32),
          TextButton(
            key: const Key('family_end'),
            onPressed: _busy ? null : _end,
            style: TextButton.styleFrom(foregroundColor: FliqColors.danger),
            child: const Text('End pairing'),
          ),
        ],
      ),
    );
  }

  Widget _row(
    String key,
    IconData icon,
    String label,
    String value,
    VoidCallback onTap,
  ) => ListTile(
    key: Key('family_$key'),
    contentPadding: EdgeInsets.zero,
    leading: Icon(icon),
    title: Text(label),
    subtitle: Text(value),
    trailing: const Icon(Icons.chevron_right),
    onTap: _busy ? null : onTap,
  );

  Widget _switch(
    String key,
    IconData icon,
    String label,
    String subtitle,
    bool on,
    ValueChanged<bool> onChanged,
  ) => SwitchListTile(
    key: Key('family_$key'),
    contentPadding: EdgeInsets.zero,
    secondary: Icon(icon),
    title: Text(label),
    subtitle: Text(subtitle),
    value: on,
    activeThumbColor: Colors.black,
    activeTrackColor: FliqColors.magenta,
    onChanged: _busy ? null : onChanged,
  );
}

class _WordDialog extends StatefulWidget {
  const _WordDialog();

  @override
  State<_WordDialog> createState() => _WordDialogState();
}

class _WordDialogState extends State<_WordDialog> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Block a word'),
    content: TextField(
      key: const Key('family_word_field'),
      controller: _text,
      autofocus: true,
      maxLength: 60,
      onSubmitted: (w) => Navigator.of(context).pop(w),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      TextButton(
        key: const Key('family_word_add'),
        onPressed: () => Navigator.of(context).pop(_text.text),
        child: const Text('Add'),
      ),
    ],
  );
}
