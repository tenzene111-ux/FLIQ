import 'package:flutter/material.dart';

import '../../core/models/family.dart';
import '../../core/ui/fliq_theme.dart';
import 'family_format.dart';

/// Time on FLIQ over the last 7 days, today on the right.
class FamilyWeek extends StatelessWidget {
  const FamilyWeek({super.key, required this.days, this.today});

  final List<ScreenDay> days;
  final DateTime? today;

  static const _names = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  @override
  Widget build(BuildContext context) {
    final now = today ?? DateTime.now();
    final week = [
      for (var back = 6; back >= 0; back--)
        DateTime(now.year, now.month, now.day - back),
    ];
    final minutes = [for (final d in week) secondsOnDay(days, dayKey(d)) ~/ 60];
    final most = minutes.reduce((a, b) => a > b ? a : b);
    final average = minutes.reduce((a, b) => a + b) ~/ week.length;
    return Container(
      key: const Key('family_week'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: FliqColors.surface2,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${minutesText(minutes.last)} today',
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
          ),
          Text(
            '${minutesText(average)} a day on average, last 7 days',
            style: const TextStyle(color: FliqColors.muted, fontSize: 13),
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (final (i, d) in week.indexed)
                Expanded(
                  child: Semantics(
                    label:
                        '${_names[d.weekday - 1]}, ${minutesText(minutes[i])}',
                    excludeSemantics: true,
                    child: Column(
                      children: [
                        Text(
                          minutes[i] == 0 ? '' : '${minutes[i]}',
                          style: const TextStyle(
                            fontSize: 11,
                            color: FliqColors.muted,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Container(
                          width: 18,
                          height: most == 0 ? 3 : 3 + 57 * minutes[i] / most,
                          decoration: BoxDecoration(
                            color: i == 6
                                ? FliqColors.magenta
                                : FliqColors.purple.withValues(alpha: 0.6),
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _names[d.weekday - 1],
                          style: const TextStyle(fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
