import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/data/fliq_api.dart';
import '../../core/data/live_fans_api.dart';
import '../../core/models/live.dart';
import '../../core/models/live_fans.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/glass.dart';
import '../../core/ui/fliq_widgets.dart';
import '../feed/format.dart';
import 'gift_fx.dart';

const _maxGifts = 3;
const _gold = Color(0xFFFFD54F);

/// The goal as a glass tube that fills up as its gifts come in: the target
/// at the top, what's been sent in the fill. The host sees "Set a goal"
/// until there is one.
class LiveGoalTube extends StatelessWidget {
  const LiveGoalTube({super.key, required this.goal, required this.onTap});

  final LiveGoal? goal;
  final VoidCallback onTap;

  static const _number = TextStyle(fontSize: 13, fontWeight: FontWeight.w700);

  @override
  Widget build(BuildContext context) {
    final g = goal;
    return Semantics(
      button: true,
      label: g == null
          ? 'Set a LIVE goal'
          : 'LIVE goal, ${(g.progress * 100).floor()} percent',
      excludeSemantics: true,
      child: Glass(
        radius: 29,
        width: 58,
        child: InkWell(
          key: const Key('live_goal_pill'),
          onTap: onTap,
          child: g == null ? _empty() : _tube(g),
        ),
      ),
    );
  }

  Widget _empty() => const Padding(
    padding: EdgeInsets.symmetric(horizontal: 6, vertical: 14),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.flag_rounded, size: 20, color: _gold),
        SizedBox(height: 4),
        Text(
          'Set a goal',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 12,
            height: 1.15,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    ),
  );

  Widget _tube(LiveGoal g) {
    final sent = g.items.fold(0, (n, i) => n + i.count);
    final target = g.items.fold(0, (n, i) => n + i.target);
    return Padding(
      padding: const EdgeInsets.all(5),
      child: LayoutBuilder(
        builder: (context, box) {
          // Never less than its round end, so the count always fits in it.
          final fill = 48 + (box.maxHeight - 48) * g.progress.clamp(0, 1);
          return Stack(
            alignment: Alignment.topCenter,
            children: [
              if (!g.reached)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(formatCount(target), style: _number),
                      const SizedBox(height: 2),
                      Text(
                        g.items.map((i) => i.gift.emoji).join(),
                        style: const TextStyle(fontSize: 13),
                      ),
                    ],
                  ),
                ),
              Align(
                alignment: Alignment.bottomCenter,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 600),
                  curve: Curves.easeOutCubic,
                  height: fill,
                  width: 48,
                  alignment: Alignment.bottomCenter,
                  padding: const EdgeInsets.fromLTRB(2, 0, 2, 15),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(24),
                    gradient: const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0xFFFFD35C), Color(0xFFFF7A3D)],
                    ),
                  ),
                  child: g.reached
                      ? Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.celebration,
                              size: 20,
                              color: Colors.black,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Goal reached!',
                              textAlign: TextAlign.center,
                              style: _number.copyWith(
                                fontSize: 11,
                                height: 1.15,
                                color: Colors.black,
                              ),
                            ),
                          ],
                        )
                      : Text(
                          formatCount(sent),
                          style: _number.copyWith(color: Colors.black),
                        ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Viewers: what the goal is for, how far it is, and a button to send each
/// gift.
class LiveGoalSheet extends StatefulWidget {
  const LiveGoalSheet({
    super.key,
    required this.api,
    required this.liveId,
    required this.goal,
    required this.onSent,
  });

  final FliqApi api;
  final String liveId;
  final LiveGoal goal;
  final VoidCallback onSent;

  @override
  State<LiveGoalSheet> createState() => _LiveGoalSheetState();
}

class _LiveGoalSheetState extends State<LiveGoalSheet> {
  String? _sending;
  final Map<String, int> _sent = {}; // mine, since this was opened

  Future<void> _send(GiftItem gift) async {
    if (_sending != null) return;
    setState(() => _sending = gift.id);
    final messenger = ScaffoldMessenger.of(context);
    // Out of the way at once, so the sender sees their own gift play.
    if (gift.fillsScreen) Navigator.of(context).pop();
    try {
      await widget.api.sendGiftOnce(widget.liveId, gift.id);
      widget.onSent();
      if (mounted) {
        setState(() => _sent.update(gift.id, (n) => n + 1, ifAbsent: () => 1));
      }
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _sending = null);
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'LIVE goal',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          if (widget.goal.description.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(widget.goal.description, textAlign: TextAlign.center),
          ],
          const SizedBox(height: 8),
          for (final i in widget.goal.items) _item(i),
        ],
      ),
    ),
  );

  Widget _item(GoalGift i) {
    final now = GoalGift(
      gift: i.gift,
      target: i.target,
      count: i.count + (_sent[i.gift.id] ?? 0),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Text(i.gift.emoji, style: const TextStyle(fontSize: 30)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          Flexible(
                            child: Text(
                              i.gift.name,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          CoinAmount(i.gift.coinCost, size: 12),
                          const SizedBox(width: 8),
                        ],
                      ),
                    ),
                    Text(
                      '${now.count}/${now.target}',
                      style: TextStyle(
                        fontSize: 13,
                        color: now.done ? _gold : null,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: now.progress,
                    minHeight: 6,
                    color: now.done ? _gold : FliqColors.pink,
                    backgroundColor: Colors.white12,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          FilledButton(
            key: Key('goal_send_${i.gift.id}'),
            onPressed: _sending == null ? () => _send(i.gift) : null,
            child: const Text('Send'),
          ),
        ],
      ),
    );
  }
}

/// Host: pick up to 3 gifts, how many of each, and what it's for.
class LiveGoalEditor extends StatefulWidget {
  const LiveGoalEditor({
    super.key,
    required this.api,
    required this.liveId,
    required this.goal,
    required this.onChanged,
  });

  final FliqApi api;
  final String liveId;
  final LiveGoal? goal;
  final VoidCallback onChanged;

  @override
  State<LiveGoalEditor> createState() => _LiveGoalEditorState();
}

class _LiveGoalEditorState extends State<LiveGoalEditor> {
  late final _description = TextEditingController(
    text: widget.goal?.description,
  );
  late final Map<String, TextEditingController> _targets = {
    for (final i in widget.goal?.items ?? const <GoalGift>[])
      i.gift.id: TextEditingController(text: '${i.target}'),
  };
  List<GiftItem>? _gifts;
  bool _failed = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _failed = false);
    try {
      final gifts = await widget.api.gifts();
      if (mounted) setState(() => _gifts = gifts);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    _description.dispose();
    for (final t in _targets.values) {
      t.dispose();
    }
    super.dispose();
  }

  void _say(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  void _toggle(GiftItem g) {
    if (_targets.containsKey(g.id)) {
      setState(() => _targets.remove(g.id));
    } else if (_targets.length < _maxGifts) {
      setState(() => _targets[g.id] = TextEditingController(text: '10'));
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
      widget.onChanged();
      if (mounted) Navigator.of(context).pop();
    } on ApiException catch (e) {
      if (mounted) _say(e.message);
    } catch (_) {
      if (mounted) _say("That didn't work. Try again.");
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Map<String, int>? get _picked {
    final out = <String, int>{};
    for (final t in _targets.entries) {
      final n = int.tryParse(t.value.text) ?? 0;
      if (n < 1) return null;
      out[t.key] = n;
    }
    return out.isEmpty ? null : out;
  }

  @override
  Widget build(BuildContext context) {
    final gifts = _gifts;
    final full = _targets.length >= _maxGifts;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          20,
          16,
          12 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'LIVE goal',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 4),
              const Text(
                'Pick up to 3 gifts and how many you hope for.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: FliqColors.muted),
              ),
              const SizedBox(height: 14),
              if (_failed)
                TextButton(
                  onPressed: _load,
                  child: const Text("Couldn't load the gifts. Try again"),
                )
              else if (gifts == null)
                const Center(child: CircularProgressIndicator())
              else ...[
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    for (final g in gifts)
                      FilterChip(
                        key: Key('goal_gift_${g.id}'),
                        label: Text('${g.emoji} ${g.name}'),
                        selected: _targets.containsKey(g.id),
                        onSelected: full && !_targets.containsKey(g.id)
                            ? null
                            : (_) => _toggle(g),
                      ),
                  ],
                ),
                for (final g in gifts.where((g) => _targets.containsKey(g.id)))
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Row(
                      children: [
                        Expanded(child: Text('${g.emoji} ${g.name}')),
                        SizedBox(
                          width: 96,
                          child: TextField(
                            key: Key('goal_target_${g.id}'),
                            controller: _targets[g.id],
                            onChanged: (_) => setState(() {}),
                            keyboardType: TextInputType.number,
                            textAlign: TextAlign.center,
                            maxLength: 4,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                            ],
                            decoration: const InputDecoration(
                              counterText: '',
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
              const SizedBox(height: 14),
              TextField(
                key: const Key('goal_description'),
                controller: _description,
                maxLength: 60,
                decoration: const InputDecoration(
                  hintText: 'What will you do when you reach it? (optional)',
                ),
              ),
              const SizedBox(height: 8),
              GradientButton(
                key: const Key('save_goal'),
                label: widget.goal == null ? 'Set goal' : 'Save goal',
                loading: _busy,
                onPressed: _picked == null || _busy
                    ? null
                    : () => _run(
                        () => widget.api.setLiveGoal(
                          widget.liveId,
                          _description.text.trim(),
                          _picked!,
                        ),
                      ),
              ),
              if (widget.goal != null)
                TextButton(
                  key: const Key('remove_goal'),
                  onPressed: _busy
                      ? null
                      : () => _run(
                          () => widget.api.removeLiveGoal(widget.liveId),
                        ),
                  child: const Text('Remove goal'),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
