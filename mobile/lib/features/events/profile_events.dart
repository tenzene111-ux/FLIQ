import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/eventverse_api.dart';
import '../../core/data/fliq_api.dart';
import '../../core/models/event.dart';
import '../../core/networking/api_exception.dart';
import 'event_card.dart';
import 'event_screen.dart';

/// A creator's upcoming and live events on their profile (only the ones this
/// viewer may see). Hidden when there are none.
class ProfileEvents extends StatefulWidget {
  const ProfileEvents({super.key, required this.username});
  final String username;

  @override
  State<ProfileEvents> createState() => _ProfileEventsState();
}

class _ProfileEventsState extends State<ProfileEvents> {
  List<EventCard> _events = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await context.read<FliqApi>().eventsOf(widget.username);
      if (mounted) setState(() => _events = r);
    } on ApiException {
      // Not worth an error on someone's profile: just leave it out.
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_events.isEmpty) return const SizedBox.shrink();
    return Padding(
      key: const Key('profile_events'),
      padding: const EdgeInsets.only(top: 14),
      child: SizedBox(
        height: 40,
        child: ListView(
          scrollDirection: Axis.horizontal,
          children: [
            for (final e in _events)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ActionChip(
                  key: Key('profile_event_${e.code}'),
                  avatar: const Icon(Icons.event_available_rounded, size: 18),
                  label: Text('${e.title} · ${eventWhen(e.startsAt)}'),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => EventScreen(code: e.code),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
