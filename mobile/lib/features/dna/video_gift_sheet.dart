import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/dna_api.dart';
import '../../core/data/fliq_api.dart';
import '../../core/models/live.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/coin.dart';

/// Send a gift to a video. Its diamonds are split by the video's agreed
/// shares (creator, credited people, the original's creator).
Future<void> showVideoGiftSheet(
  BuildContext context,
  String videoId, {
  VoidCallback? onSent,
}) => showModalBottomSheet<void>(
  context: context,
  builder: (_) => _VideoGiftSheet(
    videoId: videoId,
    api: context.read<FliqApi>(),
    onSent: onSent,
  ),
);

class _VideoGiftSheet extends StatefulWidget {
  const _VideoGiftSheet({
    required this.videoId,
    required this.api,
    this.onSent,
  });
  final String videoId;
  final FliqApi api;
  final VoidCallback? onSent;

  @override
  State<_VideoGiftSheet> createState() => _VideoGiftSheetState();
}

class _VideoGiftSheetState extends State<_VideoGiftSheet> {
  List<GiftItem>? _gifts;
  int? _coins;
  String? _error;
  String? _sending;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final gifts = await widget.api.gifts();
      final wallet = await widget.api.wallet();
      if (mounted) setState(() => (_gifts = gifts, _coins = wallet.coins));
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _send(GiftItem gift) async {
    if (_sending != null) return;
    setState(() => (_sending = gift.id, _error = null));
    final requestId = FliqApi.newRequestId();
    try {
      await widget.api.giftVideo(widget.videoId, gift.id, 1, requestId);
      if (!mounted) return;
      setState(() => _coins = (_coins ?? 0) - gift.coinCost);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Sent ${gift.emoji} ${gift.name}')),
      );
      widget.onSent?.call();
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _sending = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final gifts = _gifts;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Send a gift',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (_coins != null)
                  CoinText(
                    '$_coins',
                    key: const Key('gift_coins'),
                    style: const TextStyle(color: FliqColors.warning),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            const Text(
              "Shared by the video's agreed credits.",
              style: TextStyle(color: FliqColors.muted, fontSize: 12),
            ),
            const SizedBox(height: 12),
            if (_error != null)
              Text(
                _error!,
                style: const TextStyle(color: FliqColors.danger, fontSize: 13),
              ),
            if (gifts == null && _error == null)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (gifts != null)
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (final g in gifts)
                    InkWell(
                      key: Key('video_gift_${g.id}'),
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => _send(g),
                      child: Container(
                        width: 76,
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        decoration: BoxDecoration(
                          color: FliqColors.surface2,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: _sending == g.id
                                ? FliqColors.magenta
                                : FliqColors.border,
                          ),
                        ),
                        child: Column(
                          children: [
                            Text(g.emoji, style: const TextStyle(fontSize: 26)),
                            Text(
                              g.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                              ),
                            ),
                            Text(
                              '${g.coinCost}',
                              style: const TextStyle(
                                color: FliqColors.warning,
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
