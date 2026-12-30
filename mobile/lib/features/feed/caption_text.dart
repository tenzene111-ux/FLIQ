import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// A post's description with tappable #hashtags and @mentions. Long ones
/// show two lines with "more"; tap "less" to fold them again.
class CaptionText extends StatefulWidget {
  const CaptionText(
    this.text, {
    super.key,
    required this.onHashtag,
    required this.onMention,
    this.style,
    this.collapsedLines = 2,
  });

  final String text;
  final void Function(String tag) onHashtag;
  final void Function(String username) onMention;
  final TextStyle? style;
  final int collapsedLines;

  @override
  State<CaptionText> createState() => _CaptionTextState();
}

final _token = RegExp(r'([#@])([\p{L}\p{N}_.]+)', unicode: true);

class _CaptionTextState extends State<CaptionText> {
  bool _open = false;
  final _recognizers = <TapGestureRecognizer>[];

  void _clearRecognizers() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  @override
  void dispose() {
    _clearRecognizers();
    super.dispose();
  }

  List<InlineSpan> _spans() {
    _clearRecognizers();
    final out = <InlineSpan>[];
    var at = 0;
    for (final m in _token.allMatches(widget.text)) {
      if (m.start > at)
        out.add(TextSpan(text: widget.text.substring(at, m.start)));
      // Trailing dots are punctuation, not part of the name.
      var word = m.group(2)!;
      var end = m.end;
      while (word.endsWith('.')) {
        word = word.substring(0, word.length - 1);
        end--;
      }
      final isTag = m.group(1) == '#';
      final r = TapGestureRecognizer()
        ..onTap = () => isTag ? widget.onHashtag(word) : widget.onMention(word);
      _recognizers.add(r);
      out.add(
        TextSpan(
          text: widget.text.substring(m.start, end),
          style: const TextStyle(fontWeight: FontWeight.w500),
          recognizer: r,
        ),
      );
      at = end;
    }
    if (at < widget.text.length)
      out.add(TextSpan(text: widget.text.substring(at)));
    return out;
  }

  @override
  Widget build(BuildContext context) {
    // The same font and size as what's shown, or it measures wrongly.
    final style = DefaultTextStyle.of(context).style.merge(widget.style);
    return LayoutBuilder(
      builder: (context, box) {
        final spans = _spans();
        final probe = TextPainter(
          text: TextSpan(style: style, children: spans),
          maxLines: widget.collapsedLines,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout(maxWidth: box.maxWidth);
        final long = probe.didExceedMaxLines;
        probe.dispose();
        final text = Text.rich(
          TextSpan(style: style, children: spans),
          key: const Key('caption_text'),
          maxLines: _open || !long ? null : widget.collapsedLines,
          overflow: _open || !long ? null : TextOverflow.ellipsis,
        );
        if (!long) return text;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            text,
            GestureDetector(
              key: const Key('caption_more'),
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => _open = !_open),
              child: Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  _open ? 'less' : 'more',
                  style: style.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
