import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import '../../core/data/fliq_api.dart';
import '../../core/models/capsule.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import '../feed/format.dart';
import '../inbox/chat_widgets.dart' show VoiceNotePlayer;
import '../profile/profile_screen.dart';
import 'capsule_media.dart';
import 'future_screen.dart' show formatDay;

/// One time capsule: a countdown while sealed (with adding, people and
/// cancelling for those allowed), everything inside once open.
class CapsuleScreen extends StatefulWidget {
  const CapsuleScreen({super.key, required this.capsuleId});
  final String capsuleId;

  @override
  State<CapsuleScreen> createState() => _CapsuleScreenState();
}

class _CapsuleScreenState extends State<CapsuleScreen> {
  TimeCapsule? _capsule;
  String? _error;
  Timer? _tick;
  bool _busy = false;
  final _person = TextEditingController();

  FliqApi get _api => context.read<FliqApi>();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _tick?.cancel();
    _person.dispose();
    super.dispose();
  }

  void _toast(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  void _show(TimeCapsule c) {
    setState(() {
      _capsule = c;
      _error = null;
    });
    _tick?.cancel();
    if (c.isSealed) {
      // Counts down every second, and opens itself when the time comes.
      _tick = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        if (!c.unlockAt.isAfter(DateTime.now())) {
          _tick?.cancel();
          _load();
        } else {
          setState(() {});
        }
      });
    }
  }

  Future<void> _load() async {
    try {
      final c = await _api.capsule(widget.capsuleId);
      if (mounted) _show(c);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  /// Runs a change that returns the updated capsule.
  Future<void> _change(Future<TimeCapsule> Function() run) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final c = await run();
      if (mounted) _show(c);
    } on ApiException catch (e) {
      if (mounted) _toast(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _add() async {
    final choice = await askCapsuleAddChoice(context);
    if (choice == null || !mounted) return;
    if (choice == CapsuleAddChoice.note) {
      final text = await askCapsuleNote(context);
      if (text == null || !mounted) return;
      return _change(
        () => _api.addCapsuleItem(widget.capsuleId, {
          'kind': 'text',
          'text': text,
        }),
      );
    }
    final file = await getCapsuleFile(context, choice);
    if (file == null || !mounted) return;
    await _change(() async {
      final (url, kind) = await _api.uploadCapsuleMedia(file);
      return _api.addCapsuleItem(widget.capsuleId, {'kind': kind, 'url': url});
    });
  }

  Future<bool> _confirm(String title, String body, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(d).pop(false),
              child: const Text('Keep'),
            ),
            TextButton(
              key: const Key('capsule_confirm'),
              onPressed: () => Navigator.of(d).pop(true),
              child: Text(
                action,
                style: const TextStyle(color: Colors.redAccent),
              ),
            ),
          ],
        ),
      ) ==
      true;

  Future<void> _delete(TimeCapsule c) async {
    final sealed = c.isSealed;
    final ok = await _confirm(
      sealed ? 'Cancel this capsule?' : 'Delete this capsule?',
      sealed
          ? "It won't open, and everything inside is deleted. "
                'The people you invited are told it was cancelled.'
          : "It's gone for good, for everyone.",
      sealed ? 'Cancel capsule' : 'Delete',
    );
    if (!ok || !mounted) return;
    try {
      await _api.deleteCapsule(widget.capsuleId);
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (mounted) _toast(e.message);
    }
  }

  Future<void> _leave() async {
    final ok = await _confirm(
      'Leave this capsule?',
      "You won't get it when it opens. Anything you added while it's "
          'sealed is taken out.',
      'Leave',
    );
    if (!ok || !mounted) return;
    try {
      await _api.leaveCapsule(widget.capsuleId);
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (mounted) _toast(e.message);
    }
  }

  Future<void> _changeDate(TimeCapsule c) async {
    final now = DateTime.now();
    final day = await showDatePicker(
      context: context,
      initialDate: c.unlockAt.isAfter(now) ? c.unlockAt : now,
      firstDate: now,
      lastDate: DateTime(now.year + 25),
    );
    if (day == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(c.unlockAt),
    );
    if (!mounted) return;
    final at = DateTime(
      day.year,
      day.month,
      day.day,
      time?.hour ?? 9,
      time?.minute ?? 0,
    );
    await _change(() => _api.updateCapsule(c.id, unlockAt: at));
  }

  @override
  Widget build(BuildContext context) {
    final c = _capsule;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Time capsule'),
        actions: [
          if (c?.isMine ?? false)
            IconButton(
              key: const Key('capsule_delete'),
              tooltip: c!.isSealed ? 'Cancel capsule' : 'Delete',
              onPressed: () => _delete(c),
              icon: const Icon(Icons.delete_outline),
            )
          else if (c?.isMember ?? false)
            IconButton(
              key: const Key('capsule_leave'),
              tooltip: 'Leave',
              onPressed: _leave,
              icon: const Icon(Icons.logout_rounded),
            ),
        ],
      ),
      floatingActionButton: c != null && c.isSealed && c.canAdd
          ? FloatingActionButton.extended(
              key: const Key('capsule_add'),
              onPressed: _busy ? null : _add,
              backgroundColor: FliqColors.pink,
              icon: const Icon(Icons.add_rounded),
              label: Text(_busy ? 'Adding…' : 'Add to it'),
            )
          : null,
      body: c == null
          ? (_error == null
                ? const Center(child: CircularProgressIndicator())
                : EmptyState(
                    icon: Icons.lock_outline,
                    title: "Couldn't open this capsule",
                    message: _error,
                    actionLabel: 'Try again',
                    onAction: _load,
                  ))
          : c.isSealed
          ? _sealed(c)
          : _open(c),
    );
  }

  Widget _owner(TimeCapsule c) => InkWell(
    onTap: () => Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ProfileScreen(username: c.owner.username),
      ),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Avatar(url: c.owner.avatarUrl, name: c.owner.displayName, size: 28),
        const SizedBox(width: 8),
        Text(
          c.isMine ? 'Sealed by you' : 'From @${c.owner.username}',
          style: const TextStyle(color: FliqColors.muted),
        ),
      ],
    ),
  );

  Widget _sealed(TimeCapsule c) {
    final mine = c.items.where((i) => i.mine).toList();
    // Built all at once: short, and the people editor keeps its text.
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 110),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 132,
              height: 132,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: FliqColors.brandGradient,
                boxShadow: [
                  BoxShadow(
                    color: FliqColors.magenta.withValues(alpha: 0.45),
                    blurRadius: 40,
                  ),
                ],
              ),
              child: c.occasion == null
                  ? const Icon(
                      Icons.lock_clock_rounded,
                      size: 60,
                      color: Colors.white,
                    )
                  : Center(
                      child: Text(
                        c.occasion!.emoji,
                        style: const TextStyle(fontSize: 56),
                      ),
                    ),
            ),
          ),
          const SizedBox(height: 20),
          Text(
            c.title,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
          ),
          if (c.occasion != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                c.occasion!.label,
                textAlign: TextAlign.center,
                style: const TextStyle(color: FliqColors.muted),
              ),
            ),
          const SizedBox(height: 10),
          Center(child: _owner(c)),
          const SizedBox(height: 20),
          Text(
            timeUntil(c.unlockAt),
            key: const Key('capsule_countdown'),
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 30,
              fontWeight: FontWeight.w800,
              color: FliqColors.cyan,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'until it opens on ${formatDay(c.unlockAt)}',
            textAlign: TextAlign.center,
            style: const TextStyle(color: FliqColors.muted),
          ),
          if (c.isMine)
            Center(
              child: TextButton.icon(
                key: const Key('capsule_change_date'),
                onPressed: _busy ? null : () => _changeDate(c),
                icon: const Icon(Icons.edit_calendar_rounded, size: 18),
                label: const Text('Change date'),
              ),
            ),
          const SizedBox(height: 12),
          Text(
            '${c.itemCount} ${c.itemCount == 1 ? 'thing' : 'things'} sealed '
            'inside. Nobody can open it before then, not even '
            '${c.isMine ? 'you' : 'its maker'}.',
            key: const Key('capsule_item_count'),
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70),
          ),
          if (mine.isNotEmpty) ...[
            const SizedBox(height: 18),
            const Text(
              'What you added (only you can see these until then)',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            for (final item in mine)
              ListTile(
                key: Key('capsule_item_${item.id}'),
                contentPadding: EdgeInsets.zero,
                leading: Icon(capsuleKindIcon(item.kind)),
                title: Text(
                  item.kind == 'text'
                      ? (item.text ?? '')
                      : switch (item.kind) {
                          'video' => 'Video',
                          'audio' => 'Audio clip',
                          _ => 'Photo',
                        },
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: IconButton(
                  key: Key('capsule_item_remove_${item.id}'),
                  tooltip: 'Take it out',
                  onPressed: _busy
                      ? null
                      : () => _change(
                          () => _api.removeCapsuleItem(c.id, item.id),
                        ),
                  icon: const Icon(Icons.remove_circle_outline),
                ),
              ),
          ],
          if (c.isMine)
            _peopleEditor(c)
          else if (c.people.isNotEmpty) ...[
            const SizedBox(height: 18),
            Text(
              'Also invited',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            for (final p in c.people)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Avatar(
                  url: p.user.avatarUrl,
                  name: p.user.displayName,
                  size: 32,
                ),
                title: Text('@${p.user.username}'),
                subtitle: Text(p.role.label),
              ),
          ],
        ],
      ),
    );
  }

  /// The owner manages who receives the capsule and who may add to it.
  Widget _peopleEditor(TimeCapsule c) {
    Future<void> add(CapsuleRole role) async {
      final name = _person.text.trim().replaceFirst('@', '').toLowerCase();
      if (name.isEmpty) return;
      _person.clear();
      await _change(
        () => _api.updateCapsule(
          c.id,
          addPeople: {name: role},
          audience: c.audience == CapsuleAudience.self
              ? CapsuleAudience.people
              : null,
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 18),
        Text(
          'People · ${c.audience.label}',
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        for (final p in c.people)
          ListTile(
            key: Key('capsule_person_${p.user.username}'),
            contentPadding: EdgeInsets.zero,
            leading: Avatar(
              url: p.user.avatarUrl,
              name: p.user.displayName,
              size: 32,
            ),
            title: Text('@${p.user.username}'),
            subtitle: Text('${p.role.label} · tap to switch'),
            onTap: _busy
                ? null
                : () => _change(
                    () => _api.updateCapsule(
                      c.id,
                      setRoles: {
                        p.user.username: p.role == CapsuleRole.recipient
                            ? CapsuleRole.contributor
                            : CapsuleRole.recipient,
                      },
                    ),
                  ),
            trailing: IconButton(
              key: Key('capsule_person_remove_${p.user.username}'),
              tooltip: 'Remove',
              onPressed: _busy
                  ? null
                  : () => _change(
                      () => _api.updateCapsule(
                        c.id,
                        removePeople: [p.user.username],
                      ),
                    ),
              icon: const Icon(Icons.person_remove_outlined),
            ),
          ),
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const Key('capsule_invite_field'),
                controller: _person,
                decoration: const InputDecoration(
                  hintText: 'Invite a username',
                  prefixText: '@',
                ),
              ),
            ),
            IconButton(
              key: const Key('capsule_invite_recipient'),
              tooltip: 'Invite to receive it',
              onPressed: _busy ? null : () => add(CapsuleRole.recipient),
              icon: const Icon(Icons.card_giftcard_rounded),
            ),
            IconButton(
              key: const Key('capsule_invite_contributor'),
              tooltip: 'Invite to add to it',
              onPressed: _busy ? null : () => add(CapsuleRole.contributor),
              icon: const Icon(Icons.edit_note_rounded),
            ),
          ],
        ),
      ],
    );
  }

  Widget _open(TimeCapsule c) {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text(
          '${c.occasion?.emoji ?? '🔓'} ${c.title}',
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        Align(alignment: Alignment.centerLeft, child: _owner(c)),
        const SizedBox(height: 4),
        Text(
          'Sealed ${formatDay(c.createdAt)} · opened ${formatDay(c.unlockAt)}',
          style: const TextStyle(color: FliqColors.muted, fontSize: 12.5),
        ),
        for (final item in c.items) ...[
          const SizedBox(height: 18),
          if (item.addedBy.id != c.owner.id)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                'From @${item.addedBy.username}',
                style: const TextStyle(color: FliqColors.muted, fontSize: 12.5),
              ),
            ),
          _itemView(item),
        ],
        if (c.isMine && c.people.any((p) => p.deliveryProblem != null)) ...[
          const SizedBox(height: 24),
          const Text(
            "Couldn't deliver to everyone",
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          for (final p in c.people.where((p) => p.deliveryProblem != null))
            Text(
              '@${p.user.username}: ${p.deliveryProblem}',
              key: Key('capsule_problem_${p.user.username}'),
              style: const TextStyle(color: FliqColors.muted),
            ),
        ],
      ],
    );
  }

  Widget _itemView(CapsuleItem item) {
    final url = item.url;
    switch (item.kind) {
      case 'text':
        return Text(
          item.text ?? '',
          key: Key('capsule_note_${item.id}'),
          style: const TextStyle(fontSize: 16, height: 1.45),
        );
      case 'audio' when url != null:
        return VoiceNotePlayer(key: Key('capsule_audio_${item.id}'), url: url);
      case 'video' when url != null:
        return ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: _CapsuleVideo(url: url),
        );
      case 'image' when url != null:
        return ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: Image.network(
            url,
            key: Key('capsule_image_${item.id}'),
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => const SizedBox(
              height: 200,
              child: Center(child: Icon(Icons.broken_image_outlined)),
            ),
          ),
        );
      default:
        return const Text(
          "This part couldn't be opened.",
          style: TextStyle(color: FliqColors.muted),
        );
    }
  }
}

class _CapsuleVideo extends StatefulWidget {
  const _CapsuleVideo({required this.url});
  final String url;

  @override
  State<_CapsuleVideo> createState() => _CapsuleVideoState();
}

class _CapsuleVideoState extends State<_CapsuleVideo> {
  late final VideoPlayerController _player = VideoPlayerController.networkUrl(
    Uri.parse(widget.url),
  );

  @override
  void initState() {
    super.initState();
    _player.initialize().then((_) {
      if (!mounted) return;
      _player.setLooping(true);
      setState(() {});
    });
  }

  @override
  void dispose() {
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_player.value.isInitialized) {
      return const AspectRatio(
        aspectRatio: 9 / 16,
        child: Center(child: CircularProgressIndicator()),
      );
    }
    return GestureDetector(
      onTap: () => setState(
        () => _player.value.isPlaying ? _player.pause() : _player.play(),
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          AspectRatio(
            aspectRatio: _player.value.aspectRatio,
            child: VideoPlayer(_player),
          ),
          if (!_player.value.isPlaying)
            const Icon(
              Icons.play_circle_fill_rounded,
              size: 64,
              color: Colors.white70,
            ),
        ],
      ),
    );
  }
}
