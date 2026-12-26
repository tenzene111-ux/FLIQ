import '../realm/realm_play_screen.dart';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/fliq_api.dart';
import '../../core/data/portals_api.dart';
import '../../core/models/live.dart';
import '../../core/models/portal.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../choice/choice_player.dart';
import '../feed/video_page.dart';
import '../future/capsule_screen.dart';
import '../inbox/chat_screen.dart';
import '../live/live_room_screen.dart';
import '../profile/profile_screen.dart';
import 'portal_card.dart';
import 'portal_history_screen.dart';

/// One step someone took through a portal in this session.
class PortalHop {
  const PortalHop({
    required this.code,
    required this.title,
    required this.kind,
    this.journey,
  });
  final String code;
  final String title;
  final String kind;
  final JourneyPlace? journey;
}

/// The portals gone through in this session, newest last, so each place
/// knows where you came from. (The server keeps the longer history.)
class PortalTrail extends ChangeNotifier {
  PortalTrail._();
  static final instance = PortalTrail._();

  final List<PortalHop> _hops = [];
  List<PortalHop> get hops => List.unmodifiable(_hops);

  void push(PortalHop hop) {
    _hops.add(hop);
    if (_hops.length > 30) _hops.removeAt(0);
    notifyListeners();
  }

  void pop(PortalHop hop) {
    final i = _hops.lastIndexOf(hop);
    if (i >= 0) {
      _hops.removeAt(i);
      notifyListeners();
    }
  }

  /// The hop before [hop], if there was one.
  PortalHop? before(PortalHop hop) {
    final i = _hops.lastIndexOf(hop);
    return i > 0 ? _hops[i - 1] : null;
  }
}

/// Goes through portal [code]: asks before joining a group, says when an
/// event starts, then opens what it leads to with the portal bar on top.
/// [fromKind]/[fromId] say where you were (kept in your history).
Future<void> goThroughPortal(
  BuildContext context,
  String code, {
  String? linkKey,
  String? journey,
  String? fromKind,
  String? fromId,
}) async {
  final api = context.read<FliqApi>();
  final messenger = ScaffoldMessenger.of(context);
  final nav = Navigator.of(context);
  try {
    var opened = await api.openPortal(
      code,
      key: linkKey,
      journey: journey,
      fromKind: fromKind,
      fromId: fromId,
    );
    final target = opened.target;
    if (target == null) return;
    if (opened.action == 'join') {
      if (!context.mounted) return;
      final yes = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text('Join ${target.title}?'),
          content: Text(
            target.kind == 'community'
                ? "You'll see its posts in your Inbox. You can leave any time."
                : "You'll join this group chat. Everyone in it will see you joined.",
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Not now'),
            ),
            TextButton(
              key: const Key('portal_join'),
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Join'),
            ),
          ],
        ),
      );
      if (yes != true) return;
      opened = await api.openPortal(
        code,
        key: linkKey,
        journey: journey,
        join: true,
      );
    }
    if (opened.action == 'wait') {
      final when = target.startsAt;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            when != null
                ? '${target.title} starts ${portalWhen(when)}.'
                : "${target.title} hasn't started yet.",
          ),
        ),
      );
      return;
    }
    final screen = portalTargetScreen(opened.target!);
    if (screen == null) return;
    final hop = PortalHop(
      code: code,
      title: target.title,
      kind: target.kind,
      journey: opened.journey,
    );
    PortalTrail.instance.push(hop);
    await nav.push(
      MaterialPageRoute<void>(
        builder: (_) => PortalFrame(hop: hop, linkKey: linkKey, child: screen),
      ),
    );
    PortalTrail.instance.pop(hop);
  } on ApiException catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(e.message)));
  }
}

/// The app's own screen for what a portal leads to.
Widget? portalTargetScreen(PortalTarget t) {
  final o = t.open;
  switch (t.kind) {
    case 'video':
      final id = o['videoId'] as String?;
      return id == null ? null : _PortalVideo(videoId: id);
    case 'interactive':
      final id = o['videoId'] as String?;
      return id == null ? null : ChoicePlayerScreen(videoId: id);
    case 'profile':
      final name = o['username'] as String?;
      return name == null ? null : ProfileScreen(username: name);
    case 'chat':
    case 'community':
      final id = o['conversationId'] as String?;
      return id == null
          ? null
          : ChatScreen(
              conversationId: id,
              title: (o['name'] as String?)?.isNotEmpty == true
                  ? o['name'] as String
                  : t.title,
              isGroup: true,
            );
    case 'live':
    case 'event':
      final room = o['room'];
      return room is Map
          ? LiveRoomScreen(
              room: LiveRoom.fromJson(room.cast<String, dynamic>()),
              isHost: false,
            )
          : null;
    case 'capsule':
      final id = o['capsuleId'] as String?;
      return id == null ? null : CapsuleScreen(capsuleId: id);
    case 'world':
      final code = o['realmCode'] as String?;
      return code == null ? null : RealmPlayScreen(code: code);
  }
  return null;
}

/// A single video opened through a portal.
class _PortalVideo extends StatefulWidget {
  const _PortalVideo({required this.videoId});
  final String videoId;

  @override
  State<_PortalVideo> createState() => _PortalVideoState();
}

class _PortalVideoState extends State<_PortalVideo> {
  late final _video = context.read<FliqApi>().video(widget.videoId);

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    body: FutureBuilder(
      future: _video,
      builder: (context, snap) {
        if (snap.hasError) {
          return Center(
            child: Text(
              snap.error is ApiException
                  ? (snap.error! as ApiException).message
                  : "This video couldn't load.",
              style: const TextStyle(color: FliqColors.muted),
            ),
          );
        }
        final v = snap.data;
        if (v == null) {
          return const Center(child: CircularProgressIndicator());
        }
        return VideoPage(video: v, isActive: true);
      },
    ),
  );
}

/// What you opened through a portal, with a slim bar above it: where you
/// came from, the journey step you're on, and the way to the next one.
/// The opened screen keeps its own top bar underneath.
class PortalFrame extends StatelessWidget {
  const PortalFrame({
    super.key,
    required this.hop,
    required this.child,
    this.linkKey,
  });

  final PortalHop hop;
  final Widget child;
  final String? linkKey;

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    final from = PortalTrail.instance.before(hop);
    final j = hop.journey;
    final kind = PortalKind.of(hop.kind);
    return Material(
      color: FliqColors.background,
      child: Column(
        children: [
          Container(
            key: const Key('portal_bar'),
            padding: EdgeInsets.fromLTRB(4, top + 2, 8, 4),
            decoration: const BoxDecoration(
              color: FliqColors.surface2,
              border: Border(bottom: BorderSide(color: FliqColors.border)),
            ),
            child: Row(
              children: [
                IconButton(
                  key: const Key('portal_back'),
                  tooltip: from != null ? 'Back to ${from.title}' : 'Back',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.arrow_back_rounded, size: 20),
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
                Icon(kind.icon, size: 16, color: kind.color),
                const SizedBox(width: 6),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        j != null
                            ? 'Step ${j.step + 1} of ${j.total} · ${j.title}'
                            : from != null
                            ? 'From ${from.title}'
                            : 'Opened through a portal',
                        key: const Key('portal_context'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: FliqColors.muted,
                          fontSize: 11,
                        ),
                      ),
                      Text(
                        hop.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  key: const Key('portal_history'),
                  tooltip: 'Where I went',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.history_rounded, size: 20),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const PortalHistoryScreen(),
                    ),
                  ),
                ),
                if (j?.nextCode != null)
                  FilledButton.tonal(
                    key: const Key('portal_next'),
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                    onPressed: () => goThroughPortal(
                      context,
                      j!.nextCode!,
                      journey: j.code,
                      linkKey: linkKey,
                      fromKind: 'portal',
                      fromId: hop.code,
                    ),
                    child: const Text('Next'),
                  ),
              ],
            ),
          ),
          Expanded(
            child: MediaQuery.removePadding(
              context: context,
              removeTop: true,
              child: child,
            ),
          ),
        ],
      ),
    );
  }
}
