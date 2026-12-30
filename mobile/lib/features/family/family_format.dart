import 'package:flutter/material.dart';

/// "45 min", "2 h", "1 h 30 min".
String minutesText(int minutes) {
  final h = minutes ~/ 60, m = minutes % 60;
  if (h == 0) return '$m min';
  return m == 0 ? '$h h' : '$h h $m min';
}

/// A minute of the day the way this phone shows times.
String clockTime(BuildContext context, int minuteOfDay) => TimeOfDay(
  hour: minuteOfDay ~/ 60,
  minute: minuteOfDay % 60,
).format(context);

String messagesText(String from) => switch (from) {
  'none' => 'Nobody but you',
  'followers' => 'Followers',
  _ => 'Everyone',
};
