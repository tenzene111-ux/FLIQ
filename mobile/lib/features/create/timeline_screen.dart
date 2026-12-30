import 'package:flutter/material.dart';

import '../../core/ui/fliq_theme.dart';
import 'edit_draft.dart';

/// The timeline: when each text and sticker shows in the finished video.
/// Each layer has a bar you drag at both ends; layers can be copied (to show
/// the same thing again later) or removed. Changes are made in place.
class TimelineScreen extends StatefulWidget {
  const TimelineScreen({super.key, required this.draft, this.newId});

  final EditDraft draft;

  /// Makes ids for copied layers.
  final String Function()? newId;

  @override
  State<TimelineScreen> createState() => _TimelineScreenState();
}

class _TimelineScreenState extends State<TimelineScreen> {
  EditDraft get d => widget.draft;
  int _n = 0;

  String _id() => widget.newId?.call() ?? 'tl${_n++}';

  static String _fmt(double s) => '${s.toStringAsFixed(1)}s';

  @override
  Widget build(BuildContext context) {
    final total = d.seconds;
    final layers = <Object>[...d.texts, ...d.stickers];
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        title: const Text('Timeline'),
        actions: [
          TextButton(
            key: const Key('timeline_done'),
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Done'),
          ),
        ],
      ),
      body: layers.isEmpty
          ? const Center(
              child: Text(
                'Add text or stickers first.',
                style: TextStyle(color: FliqColors.muted),
              ),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
                  child: Text(
                    'Drag the ends of each bar to choose when it shows. '
                    'The video is ${_fmt(total)} long.',
                    style: const TextStyle(color: Colors.white70),
                  ),
                ),
                for (final l in layers) _row(l, total),
              ],
            ),
    );
  }

  Widget _row(Object layer, double total) {
    final isText = layer is TextLayer;
    final id = isText ? layer.id : (layer as StickerLayer).id;
    final start = isText ? layer.start : (layer as StickerLayer).start;
    final end = isText ? layer.end : (layer as StickerLayer).end;
    final s = start.clamp(0.0, total);
    final e = (end ?? total).clamp(s, total);
    final label = isText ? layer.text : (layer as StickerLayer).emoji;
    return Container(
      key: Key('timeline_row_$id'),
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 4),
      decoration: BoxDecoration(
        color: FliqColors.surface,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isText ? Icons.text_fields : Icons.emoji_emotions_outlined,
                size: 18,
                color: Colors.white70,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Text(
                '${_fmt(s)} – ${_fmt(e)}',
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
              IconButton(
                key: Key('timeline_copy_$id'),
                tooltip: 'Show again later',
                icon: const Icon(Icons.copy, size: 18, color: Colors.white70),
                onPressed: () => setState(() => _copy(layer, e, total)),
              ),
              IconButton(
                key: Key('timeline_delete_$id'),
                tooltip: 'Remove',
                icon: const Icon(
                  Icons.delete_outline,
                  size: 20,
                  color: Colors.white70,
                ),
                onPressed: () => setState(() {
                  d.texts.remove(layer);
                  d.stickers.remove(layer);
                }),
              ),
            ],
          ),
          RangeSlider(
            key: Key('timeline_range_$id'),
            values: RangeValues(s, e),
            min: 0,
            max: total,
            divisions: (total * 10).round().clamp(1, 6000),
            labels: RangeLabels(_fmt(s), _fmt(e)),
            onChanged: (v) => setState(() {
              final newEnd = v.end >= total - 0.05 ? null : v.end;
              if (layer is TextLayer) {
                layer
                  ..start = v.start
                  ..end = newEnd;
              } else if (layer is StickerLayer) {
                layer
                  ..start = v.start
                  ..end = newEnd;
              }
            }),
          ),
        ],
      ),
    );
  }

  /// A copy that starts where [layer] ends (or the last second).
  void _copy(Object layer, double endsAt, double total) {
    final start = endsAt >= total - 0.5
        ? (total - 1).clamp(0.0, total)
        : endsAt;
    if (layer is TextLayer) {
      d.texts.add(
        TextLayer(
          id: _id(),
          text: layer.text,
          x: layer.x,
          y: layer.y,
          color: layer.color,
          background: layer.background,
          scale: layer.scale,
          start: start,
        ),
      );
    } else if (layer is StickerLayer) {
      d.stickers.add(
        StickerLayer(
          id: _id(),
          emoji: layer.emoji,
          x: layer.x,
          y: layer.y,
          scale: layer.scale,
          start: start,
        ),
      );
    }
  }
}
