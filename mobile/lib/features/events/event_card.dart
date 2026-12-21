import 'package:flutter/material.dart';

import '../../core/models/event.dart';
import '../../core/ui/fliq_theme.dart';
import '../portals/portal_card.dart' show portalWhen;

/// "Sat 19 Dec, 7:30 PM"
String eventWhen(DateTime d) {
  const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  return '${days[d.weekday - 1]} ${portalWhen(d)}';
}

String eventPrice(int coins) => coins > 0 ? '$coins coins' : 'Free';

/// The small coloured label for an event's state.
class EventStatusChip extends StatelessWidget {
  const EventStatusChip({super.key, required this.status});

  final String status;

  @override
  Widget build(BuildContext context) {
    final (text, color) = switch (status) {
      'live' => ('LIVE', FliqColors.danger),
      'ended' => ('Ended', FliqColors.muted2),
      'cancelled' => ('Cancelled', FliqColors.muted2),
      _ => ('Upcoming', FliqColors.purple),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(FliqSizes.pill),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: color,
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

/// An event in a list.
class EventListCard extends StatelessWidget {
  const EventListCard({super.key, required this.event, required this.onTap});

  final EventCard event;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final e = event;
    return Card(
      key: Key('event_card_${e.code}'),
      color: FliqColors.surface2,
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(FliqSizes.radiusLg),
        side: const BorderSide(color: FliqColors.border),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(FliqSizes.radiusLg),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              _DateTile(date: e.startsAt),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        EventStatusChip(status: e.status),
                        const SizedBox(width: 8),
                        Text(
                          e.category,
                          style: const TextStyle(
                            color: FliqColors.muted,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      e.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      [
                        if (e.owner != null) '@${e.owner!.username}',
                        eventWhen(e.startsAt),
                      ].join(' · '),
                      style: const TextStyle(
                        color: FliqColors.muted,
                        fontSize: 12,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      [
                        eventPrice(e.ticketCoins),
                        '${e.rooms} ${e.rooms == 1 ? 'room' : 'rooms'}',
                        '${e.registered} going',
                      ].join(' · '),
                      style: const TextStyle(
                        color: FliqColors.muted2,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DateTile extends StatelessWidget {
  const _DateTile({required this.date});
  final DateTime date;

  @override
  Widget build(BuildContext context) {
    const months = [
      'JAN',
      'FEB',
      'MAR',
      'APR',
      'MAY',
      'JUN',
      'JUL',
      'AUG',
      'SEP',
      'OCT',
      'NOV',
      'DEC',
    ];
    return Container(
      width: 56,
      height: 62,
      decoration: BoxDecoration(
        gradient: FliqColors.brandDiagonal,
        borderRadius: BorderRadius.circular(FliqSizes.radius),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            months[date.month - 1],
            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
          ),
          Text(
            '${date.day}',
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
          ),
        ],
      ),
    );
  }
}
