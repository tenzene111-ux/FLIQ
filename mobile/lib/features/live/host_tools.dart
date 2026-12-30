import 'package:flutter/material.dart';

import '../../core/auth/fliq_user.dart';
import '../../core/data/fliq_api.dart';
import '../../core/data/live_host_api.dart';
import '../../core/models/live_host.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import '../feed/format.dart';
import 'live_camera.dart';

/// One of the host's buttons: an icon with its name below.
class HostTool extends StatelessWidget {
  const HostTool({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.on = false,
    this.badge = 0,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  /// Lit up while what it does is on.
  final bool on;
  final int badge;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    toggled: on ? true : null,
    child: InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Badge(
              isLabelVisible: badge > 0,
              label: Text('$badge'),
              child: Icon(
                icon,
                size: 23,
                color: on ? FliqColors.warning : Colors.white,
              ),
            ),
            const SizedBox(height: 4),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                maxLines: 1,
                style: const TextStyle(fontSize: 11.5, height: 1.2),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Everything else the host can do, behind "More". Tapping one closes it.
class HostToolsSheet extends StatelessWidget {
  const HostToolsSheet({super.key, required this.tools});
  final List<HostTool> tools;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(12, 18, 12, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _SheetTitle('LIVE tools'),
          LayoutBuilder(
            builder: (context, box) => Wrap(
              runSpacing: 8,
              children: [
                for (final t in tools)
                  SizedBox(
                    width: box.maxWidth / 4,
                    child: HostTool(
                      key: t.key,
                      icon: t.icon,
                      label: t.label,
                      on: t.on,
                      badge: t.badge,
                      onTap: () {
                        Navigator.pop(context);
                        t.onTap();
                      },
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class _SheetTitle extends StatelessWidget {
  const _SheetTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
    child: Text(
      text,
      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
    ),
  );
}

/// Smoother skin, more light and sharper edges. Changes show at once.
class EnhanceSheet extends StatelessWidget {
  const EnhanceSheet({super.key, required this.camera});
  final LiveCamera camera;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: camera,
    builder: (context, _) {
      final look = camera.look;
      Widget slider(
        String key,
        String label,
        double value,
        LiveLook Function(double) set,
      ) => Row(
        children: [
          SizedBox(width: 78, child: Text(label)),
          Expanded(
            child: Slider(
              key: Key(key),
              value: value,
              divisions: 10,
              label: '${(value * 100).round()}',
              onChanged: (v) => camera.setLook(set(v), save: false),
              onChangeEnd: (v) => camera.setLook(set(v)),
            ),
          ),
        ],
      );
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Enhance',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (look.beauty || look.lowLight)
                    TextButton(
                      key: const Key('enhance_reset'),
                      onPressed: () =>
                          camera.setLook(LiveLook(mirror: look.mirror)),
                      child: const Text('Reset'),
                    ),
                ],
              ),
              slider(
                'enhance_smooth',
                'Smooth',
                look.smooth,
                (v) => look.copyWith(smooth: v),
              ),
              slider(
                'enhance_brighten',
                'Brighten',
                look.brighten,
                (v) => look.copyWith(brighten: v),
              ),
              slider(
                'enhance_sharpen',
                'Sharpen',
                look.sharpen,
                (v) => look.copyWith(sharpen: v),
              ),
              SwitchListTile(
                key: const Key('enhance_low_light'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Clearer in a dark room'),
                value: look.lowLight,
                onChanged: (v) => camera.setLook(look.copyWith(lowLight: v)),
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// Comments, slow mode, blocked words, gifts and guests, during a LIVE.
class LiveSettingsSheet extends StatefulWidget {
  const LiveSettingsSheet({
    super.key,
    required this.api,
    required this.liveId,
    required this.onChanged,
  });
  final FliqApi api;
  final String liveId;
  final VoidCallback onChanged;

  @override
  State<LiveSettingsSheet> createState() => _LiveSettingsSheetState();
}

class _LiveSettingsSheetState extends State<LiveSettingsSheet> {
  LiveSettings? _settings;
  String? _error;
  final _word = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _word.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final s = await widget.api.liveSettings(widget.liveId);
      if (mounted) setState(() => _settings = s);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _save(Map<String, dynamic> changes) async {
    setState(() => _error = null);
    try {
      final s = await widget.api.saveLiveSettings(widget.liveId, changes);
      widget.onChanged();
      if (mounted) setState(() => _settings = s);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _addWord() {
    final word = _word.text.trim();
    if (word.isEmpty) return;
    _word.clear();
    _save({
      'blockedKeywords': [..._settings!.blockedKeywords, word],
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = _settings;
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          20,
          18,
          20,
          12 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'LIVE settings',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  _error!,
                  style: const TextStyle(color: FliqColors.danger),
                ),
              ),
            if (s == null && _error == null)
              const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: CircularProgressIndicator()),
              ),
            if (s != null) ...[
              SwitchListTile(
                key: const Key('settings_comments'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Comments'),
                value: s.commentsOn,
                onChanged: (v) => _save({'commentsOn': v}),
              ),
              if (s.commentsOn) ...[
                const Text('Slow mode'),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final n in const [0, 5, 10, 30, 60])
                      ChoiceChip(
                        key: Key('slow_$n'),
                        label: Text(n == 0 ? 'Off' : '$n s'),
                        selected: s.slowModeSeconds == n,
                        onSelected: (_) => _save({'slowModeSeconds': n}),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                const Text('Blocked words'),
                TextField(
                  key: const Key('blocked_word_field'),
                  controller: _word,
                  maxLength: 40,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _addWord(),
                  decoration: InputDecoration(
                    counterText: '',
                    hintText: 'Comments with this word are stopped',
                    suffixIcon: IconButton(
                      key: const Key('add_blocked_word'),
                      tooltip: 'Add',
                      onPressed: _addWord,
                      icon: const Icon(Icons.add),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final w in s.blockedKeywords)
                      InputChip(
                        label: Text(w),
                        onDeleted: () => _save({
                          'blockedKeywords': [
                            for (final x in s.blockedKeywords)
                              if (x != w) x,
                          ],
                        }),
                      ),
                  ],
                ),
              ],
              SwitchListTile(
                key: const Key('settings_gifts'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Gifts'),
                value: s.giftsEnabled,
                onChanged: (v) => _save({'giftsEnabled': v}),
              ),
              SwitchListTile(
                key: const Key('settings_guests'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Viewers can ask to join'),
                value: s.guestsEnabled,
                onChanged: (v) => _save({'guestsEnabled': v}),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// People who help the host: they can pin and remove comments.
class ModeratorsSheet extends StatefulWidget {
  const ModeratorsSheet({super.key, required this.api, required this.liveId});
  final FliqApi api;
  final String liveId;

  @override
  State<ModeratorsSheet> createState() => _ModeratorsSheetState();
}

class _ModeratorsSheetState extends State<ModeratorsSheet> {
  List<FliqUser>? _people;
  String? _error;
  final _name = TextEditingController();

  @override
  void initState() {
    super.initState();
    _do(null);
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _do(Future<void> Function()? change) async {
    try {
      await change?.call();
      final people = await widget.api.liveModerators(widget.liveId);
      if (mounted) {
        setState(() {
          _people = people;
          _error = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _add() {
    final name = _name.text.trim().replaceFirst('@', '');
    if (name.isEmpty) return;
    _name.clear();
    _do(() => widget.api.addLiveModerator(widget.liveId, name));
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        20,
        18,
        20,
        12 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Moderators',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          const Text(
            'They can pin and remove comments in this LIVE.',
            style: TextStyle(color: FliqColors.muted),
          ),
          const SizedBox(height: 10),
          TextField(
            key: const Key('moderator_field'),
            controller: _name,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _add(),
            decoration: InputDecoration(
              hintText: 'Username',
              prefixText: '@',
              suffixIcon: IconButton(
                key: const Key('add_moderator'),
                tooltip: 'Add',
                onPressed: _add,
                icon: const Icon(Icons.add),
              ),
            ),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                _error!,
                style: const TextStyle(color: FliqColors.danger),
              ),
            ),
          for (final u in _people ?? const <FliqUser>[])
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Avatar(url: u.avatarUrl, name: u.displayName),
              title: Text(u.displayName),
              subtitle: Text('@${u.username}'),
              trailing: IconButton(
                tooltip: 'Remove',
                onPressed: () => _do(
                  () =>
                      widget.api.removeLiveModerator(widget.liveId, u.username),
                ),
                icon: const Icon(Icons.close),
              ),
            ),
        ],
      ),
    ),
  );
}

/// How the LIVE went, once it's over.
class LiveEndView extends StatelessWidget {
  const LiveEndView({super.key, required this.summary, required this.onDone});
  final LiveSummary summary;
  final VoidCallback onDone;

  static String _time(Duration d) {
    String two(int n) => n.toString().padLeft(2, '0');
    final rest = '${two(d.inMinutes % 60)}:${two(d.inSeconds % 60)}';
    return d.inHours > 0 ? '${d.inHours}:$rest' : rest;
  }

  @override
  Widget build(BuildContext context) {
    final s = summary;
    final numbers = [
      ('Time', _time(s.duration)),
      ('Viewers', formatCount(s.viewers)),
      ('Most at once', formatCount(s.peakViewers)),
      ('New followers', formatCount(s.newFollowers)),
      ('Comments', formatCount(s.comments)),
      ('Hearts', formatCount(s.likes)),
    ];
    return ColoredBox(
      key: const Key('live_end_view'),
      color: FliqColors.background,
      child: SafeArea(
        minimum: const EdgeInsets.all(20),
        child: Column(
          children: [
            Expanded(
              child: Center(
                child: SingleChildScrollView(
                  child: Column(
                    children: [
                      const Text(
                        'Your LIVE has ended',
                        style: TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 22),
                      Text(
                        '${s.coins} coins',
                        style: const TextStyle(
                          fontSize: 34,
                          fontWeight: FontWeight.w700,
                          color: FliqColors.warning,
                        ),
                      ),
                      const Text(
                        'in gifts',
                        style: TextStyle(color: FliqColors.muted),
                      ),
                      const SizedBox(height: 22),
                      for (var i = 0; i < numbers.length; i += 2)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Row(
                            children: [
                              for (final n in numbers.skip(i).take(2))
                                Expanded(
                                  child: Container(
                                    margin: const EdgeInsets.symmetric(
                                      horizontal: 5,
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 14,
                                    ),
                                    decoration: BoxDecoration(
                                      color: FliqColors.surface2,
                                      borderRadius: BorderRadius.circular(18),
                                    ),
                                    child: Column(
                                      children: [
                                        Text(
                                          n.$2,
                                          style: const TextStyle(
                                            fontSize: 22,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                        Text(
                                          n.$1,
                                          style: const TextStyle(
                                            fontSize: 13,
                                            color: FliqColors.muted,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            SizedBox(
              width: double.infinity,
              child: GradientButton(
                key: const Key('live_end_done'),
                label: 'Done',
                onPressed: onDone,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
