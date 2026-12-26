import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/eventverse_api.dart';
import '../../core/data/fliq_api.dart';
import '../../core/models/event.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import 'event_card.dart';
import 'event_editor_screen.dart';
import 'event_screen.dart';

/// FLIQ EVENTVERSE: events to go to, the ones I'm going to, and the ones I run.
class EventsScreen extends StatefulWidget {
  const EventsScreen({super.key, this.initialTab = 0});

  final int initialTab;

  @override
  State<EventsScreen> createState() => _EventsScreenState();
}

class _EventsScreenState extends State<EventsScreen> {
  static const _tabs = [
    ('upcoming', 'Upcoming'),
    ('live', 'Live now'),
    ('going', 'Going'),
    ('hosting', 'Hosting'),
  ];
  final Map<String, List<EventCard>?> _lists = {};
  final Map<String, String?> _errors = {};

  Future<void> _load(String tab) async {
    try {
      final list = await context.read<FliqApi>().events(tab: tab);
      if (mounted) setState(() => _lists[tab] = list);
    } on ApiException catch (e) {
      if (mounted) setState(() => _errors[tab] = e.message);
    } catch (_) {
      if (mounted) setState(() => _errors[tab] = "Couldn't load events.");
    }
  }

  Future<void> _open(String code) async {
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => EventScreen(code: code)));
    for (final t in _tabs) {
      if (_lists.containsKey(t.$1)) _load(t.$1);
    }
  }

  Future<void> _create() async {
    final code = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const EventEditorScreen()),
    );
    if (code != null && mounted) await _open(code);
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: _tabs.length,
      initialIndex: widget.initialTab,
      child: Scaffold(
        backgroundColor: FliqColors.background,
        appBar: AppBar(
          backgroundColor: FliqColors.background,
          title: const Text('Events'),
          bottom: TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [for (final t in _tabs) Tab(text: t.$2)],
          ),
        ),
        floatingActionButton: FloatingActionButton.extended(
          key: const Key('events_new'),
          onPressed: _create,
          icon: const Icon(Icons.add),
          label: const Text('Host an event'),
        ),
        body: TabBarView(
          children: [
            for (final t in _tabs)
              _EventList(
                key: Key('events_tab_${t.$1}'),
                tab: t.$1,
                events: _lists[t.$1],
                error: _errors[t.$1],
                load: () => _load(t.$1),
                onOpen: _open,
              ),
          ],
        ),
      ),
    );
  }
}

class _EventList extends StatefulWidget {
  const _EventList({
    super.key,
    required this.tab,
    required this.events,
    required this.error,
    required this.load,
    required this.onOpen,
  });

  final String tab;
  final List<EventCard>? events;
  final String? error;
  final Future<void> Function() load;
  final void Function(String code) onOpen;

  @override
  State<_EventList> createState() => _EventListState();
}

class _EventListState extends State<_EventList> {
  @override
  void initState() {
    super.initState();
    if (widget.events == null) widget.load();
  }

  String get _empty => switch (widget.tab) {
    'live' => 'No events are live right now.',
    'going' => "You haven't registered for any events yet.",
    'hosting' => 'Events you host or help run show here.',
    _ => 'No events coming up yet. Host the first one!',
  };

  @override
  Widget build(BuildContext context) {
    final events = widget.events;
    if (events == null && widget.error == null) {
      return const Center(child: CircularProgressIndicator());
    }
    return RefreshIndicator(
      onRefresh: widget.load,
      child: ListView(
        padding: const EdgeInsets.only(top: 8, bottom: 96),
        children: [
          if (events == null)
            Padding(
              padding: const EdgeInsets.all(32),
              child: Center(child: Text(widget.error!)),
            )
          else if (events.isEmpty)
            Padding(
              padding: const EdgeInsets.all(32),
              child: Center(
                child: Text(
                  _empty,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: FliqColors.muted),
                ),
              ),
            )
          else
            for (final e in events)
              EventListCard(event: e, onTap: () => widget.onOpen(e.code)),
        ],
      ),
    );
  }
}
