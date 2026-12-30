import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/fliq_api.dart';
import '../../core/models/live.dart';
import '../../core/networking/api_exception.dart';
import '../feed/format.dart';
import 'go_live_screen.dart';
import 'live_room_screen.dart';
import '../events/events_screen.dart';
import '../../core/ui/fliq_widgets.dart';
import '../../core/ui/fliq_theme.dart';

/// Who's LIVE right now, and the button to go LIVE yourself.
class LiveListScreen extends StatefulWidget {
  const LiveListScreen({super.key, required this.isVisible});

  /// Refreshes the list whenever the tab comes back into view.
  final bool isVisible;

  @override
  State<LiveListScreen> createState() => _LiveListScreenState();
}

class _LiveListScreenState extends State<LiveListScreen> {
  List<LiveRoom>? _rooms;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.isVisible) _load();
  }

  @override
  void didUpdateWidget(LiveListScreen old) {
    super.didUpdateWidget(old);
    if (widget.isVisible && !old.isVisible) _load();
  }

  Future<void> _load() async {
    try {
      final rooms = await context.read<FliqApi>().liveRooms();
      if (!mounted) return;
      setState(() {
        _rooms = rooms;
        _error = null;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _open(LiveRoom room) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => LiveRoomScreen(room: room, isHost: false),
      ),
    );
    _load();
  }

  void _goLive() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => GoLiveScreen(
          onEnded: () {
            if (mounted) _load();
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rooms = _rooms;
    return Scaffold(
      backgroundColor: FliqColors.background,
      appBar: AppBar(
        backgroundColor: FliqColors.background,
        titleSpacing: 4,
        title: const Row(
          children: [
            Icon(Icons.sensors, color: FliqColors.danger, size: 28),
            SizedBox(width: 8),
            Text(
              'Live',
              style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700),
            ),
          ],
        ),
        actions: [
          IconButton(
            key: const Key('live_events_button'),
            tooltip: 'Events',
            icon: const Icon(Icons.event_available_rounded),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const EventsScreen()),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: IntrinsicWidth(
              child: GradientButton(
                key: const Key('go_live_button'),
                label: 'Go Live',
                height: 40,
                onPressed: _goLive,
              ),
            ),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: _error != null && rooms == null
            ? ListView(
                children: [
                  const SizedBox(height: 120),
                  Center(child: Text(_error!)),
                ],
              )
            : rooms == null
            ? GridView.builder(
                physics: const NeverScrollableScrollPhysics(),
                padding: const EdgeInsets.all(8),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                  childAspectRatio: 0.75,
                ),
                itemCount: 6,
                itemBuilder: (_, _) => const Skeleton(radius: FliqSizes.radius),
              )
            : rooms.isEmpty
            ? ListView(
                children: [
                  const SizedBox(height: 80),
                  EmptyState(
                    icon: Icons.videocam_outlined,
                    title: 'No one is live right now',
                    message: 'Be the first to go live and connect with your audience.',
                    actionLabel: 'Go Live',
                    onAction: _goLive,
                  ),
                ],
              )
            : GridView.builder(
                padding: const EdgeInsets.all(8),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                  childAspectRatio: 0.75,
                ),
                itemCount: rooms.length,
                itemBuilder: (_, i) =>
                    _RoomCard(room: rooms[i], onTap: () => _open(rooms[i])),
              ),
      ),
    );
  }
}

class _RoomCard extends StatelessWidget {
  const _RoomCard({required this.room, required this.onTap});
  final LiveRoom room;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Ink(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          gradient: const LinearGradient(
            colors: [FliqColors.fill, Color(0xFF262B30)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.red,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: const Text(
                      'LIVE',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const Spacer(),
                  const Icon(Icons.visibility, size: 14),
                  const SizedBox(width: 4),
                  Text(formatCount(room.viewerCount)),
                ],
              ),
              const Spacer(),
              Center(
                child: Avatar(
                  url: room.host.avatarUrl,
                  name: room.host.displayName,
                  size: 64,
                ),
              ),
              const Spacer(),
              Text(
                room.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              Text(
                room.isAudio
                    ? '@${room.host.username} · audio room'
                    : room.playsInApp
                    ? '@${room.host.username}'
                    : '@${room.host.username} · on the website',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: Colors.white70),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
