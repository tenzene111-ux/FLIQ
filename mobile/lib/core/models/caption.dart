/// One timed line of auto captions (seconds from the start of the video).
class CaptionSegment {
  CaptionSegment({required this.start, required this.end, required this.text});

  final double start;
  final double end;
  String text;

  static CaptionSegment? tryParse(Object? j) {
    if (j is! Map) return null;
    final start = (j['start'] as num?)?.toDouble();
    final end = (j['end'] as num?)?.toDouble();
    final text = (j['text'] as String?)?.trim() ?? '';
    if (start == null || end == null || end <= start || text.isEmpty) {
      return null;
    }
    return CaptionSegment(start: start, end: end, text: text);
  }

  static List<CaptionSegment> listFrom(Object? j) => j is List
      ? j.map(tryParse).whereType<CaptionSegment>().toList()
      : const [];

  Map<String, Object> toJson() => {
    'start': double.parse(start.toStringAsFixed(2)),
    'end': double.parse(end.toStringAsFixed(2)),
    'text': text,
  };

  CaptionSegment shifted(double by) =>
      CaptionSegment(start: start + by, end: end + by, text: text);
}

/// The line showing at [seconds], if any.
String? captionAt(List<CaptionSegment> captions, double seconds) {
  for (final c in captions) {
    if (seconds >= c.start && seconds <= c.end) return c.text;
  }
  return null;
}
