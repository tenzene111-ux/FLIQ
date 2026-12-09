import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/fliq_api.dart';
import '../../core/models/live.dart';
import '../../core/networking/api_exception.dart';
import '../feed/format.dart';
import 'live_room_screen.dart';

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

  Future<void> _open(LiveRoom room, {bool asHost = false}) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => LiveRoomScreen(room: room, isHost: asHost),
      ),
    );
    _load();
  }

  Future<void> _goLive() async {
    final title = await showDialog<String>(
      context: context,
      builder: (_) => const _GoLiveDialog(),
    );
    if (title == null || !mounted) return;
    try {
      final room = await context.read<FliqApi>().startLive(title: title);
      if (mounted) await _open(room, asHost: true);
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final rooms = _rooms;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        title: const Text('LIVE'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton.icon(
              key: const Key('go_live_button'),
              onPressed: _goLive,
              icon: const Icon(Icons.videocam),
              label: const Text('Go LIVE'),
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
            ? const Center(child: CircularProgressIndicator())
            : rooms.isEmpty
            ? ListView(
                children: const [
                  SizedBox(height: 120),
                  Center(child: Text('Nobody is LIVE right now.')),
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
            colors: [Color(0xFFFE2C55), Color(0xFF7C3AED)],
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
                room.playsInApp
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

class _GoLiveDialog extends StatefulWidget {
  const _GoLiveDialog();

  @override
  State<_GoLiveDialog> createState() => _GoLiveDialogState();
}

class _GoLiveDialogState extends State<_GoLiveDialog> {
  final _title = TextEditingController();

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Go LIVE'),
      content: TextField(
        key: const Key('live_title_field'),
        controller: _title,
        autofocus: true,
        maxLength: 100,
        decoration: const InputDecoration(hintText: 'What is your LIVE about?'),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('start_live_button'),
          onPressed: () {
            final t = _title.text.trim();
            if (t.isNotEmpty) Navigator.pop(context, t);
          },
          child: const Text('Start'),
        ),
      ],
    );
  }
}
