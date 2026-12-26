import 'package:flutter/material.dart';

/// A post can go out from 15 minutes to 30 days from now, like TikTok.
const kScheduleSoonest = Duration(minutes: 15);
const kScheduleLatest = Duration(days: 30);

/// "Sat, Dec 27, 3:00 PM", in the phone's own style (12 or 24 hours).
String scheduleLabel(BuildContext context, DateTime at) {
  final l = MaterialLocalizations.of(context);
  final local = at.toLocal();
  final time = l.formatTimeOfDay(
    TimeOfDay.fromDateTime(local),
    alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
  );
  return '${l.formatMediumDate(local)}, $time';
}

/// Why [at] can't be used, or null if it's fine.
String? scheduleProblem(DateTime at, DateTime now) {
  if (at.isBefore(now.add(kScheduleSoonest - const Duration(minutes: 1)))) {
    return 'Pick a time at least 15 minutes from now.';
  }
  if (at.isAfter(now.add(kScheduleLatest))) {
    return 'Pick a time in the next 30 days.';
  }
  return null;
}

/// Asks for a day, then a time. Null if cancelled or the time can't be used
/// (the person is told why).
Future<DateTime?> pickScheduleTime(
  BuildContext context, {
  DateTime? initial,
}) async {
  final now = DateTime.now();
  final last = now.add(kScheduleLatest);
  var start = initial?.toLocal() ?? now.add(const Duration(hours: 1));
  if (start.isBefore(now)) start = now.add(const Duration(hours: 1));
  if (start.isAfter(last)) start = last;
  final day = await showDatePicker(
    context: context,
    initialDate: start,
    firstDate: now,
    lastDate: last,
    helpText: 'Post on',
  );
  if (day == null || !context.mounted) return null;
  final time = await showTimePicker(
    context: context,
    initialTime: TimeOfDay.fromDateTime(start),
    helpText: 'Post at',
  );
  if (time == null || !context.mounted) return null;
  final at = DateTime(day.year, day.month, day.day, time.hour, time.minute);
  final problem = scheduleProblem(at, DateTime.now());
  if (problem != null) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(problem)));
    return null;
  }
  return at;
}
