import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/dream_api.dart';
import '../../core/data/fliq_api.dart';
import '../../core/models/dream.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';

/// Describe a story idea; the AWS server writes (and draws) it in the
/// background. Pops with the new dream's code.
class NewDreamScreen extends StatefulWidget {
  const NewDreamScreen({super.key});

  @override
  State<NewDreamScreen> createState() => _NewDreamScreenState();
}

class _NewDreamScreenState extends State<NewDreamScreen> {
  final _prompt = TextEditingController();
  String _style = 'cinematic';
  bool _pictures = true;
  bool _busy = false;
  String? _error;
  DreamPrices? _prices;

  static const _ideas = [
    'A shy robot who wants to join a street dance crew in Thimphu',
    'Two friends find a door in the mountains that opens to a different year',
    'A cat detective solves the mystery of the missing momos',
  ];

  @override
  void initState() {
    super.initState();
    context.read<FliqApi>().myDreams().then((r) {
      if (!mounted) return;
      setState(() {
        _prices = r.prices;
        if (!r.prices.imagesOn) _pictures = false;
      });
    }, onError: (_) {});
  }

  @override
  void dispose() {
    _prompt.dispose();
    super.dispose();
  }

  String get _cost {
    final p = _prices;
    if (p == null) return '';
    if (_pictures) {
      return p.freeIllustratedLeft > 0
          ? 'Free: your illustrated story for today.'
          : 'Costs ${p.imageCoins} coins. If no picture can be made, you get them back.';
    }
    return p.freeStoriesLeft > 0
        ? 'Free: ${p.freeStoriesLeft} of today\'s free stories left.'
        : "You've used today's free stories. Add pictures, or come back tomorrow.";
  }

  Future<void> _go() async {
    final text = _prompt.text.trim();
    if (text.length < 10) {
      setState(() => _error = 'Write at least a sentence about your idea.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final d = await context.read<FliqApi>().createDream(
        prompt: text,
        style: _style,
        media: _pictures ? 'images' : 'text',
      );
      if (mounted) Navigator.of(context).pop(d.code);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final imagesOn = _prices?.imagesOn ?? true;
    return Scaffold(
      backgroundColor: FliqColors.background,
      appBar: AppBar(
        backgroundColor: FliqColors.background,
        title: const Text('New dream'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Your story idea',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          const Text(
            'AI turns it into a short story of 4 to 7 scenes, where whoever plays it picks what happens next.',
            style: TextStyle(color: FliqColors.muted, fontSize: 13),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('dream_prompt'),
            controller: _prompt,
            maxLength: 600,
            minLines: 3,
            maxLines: 6,
            decoration: const InputDecoration(
              hintText: 'A girl finds a talking yak who knows the way to a hidden city…',
            ),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final idea in _ideas)
                ActionChip(
                  label: Text(idea, overflow: TextOverflow.ellipsis),
                  onPressed: () => setState(() => _prompt.text = idea),
                ),
            ],
          ),
          const SizedBox(height: 20),
          const Text(
            'Look',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final s in dreamStyles.entries)
                ChoiceChip(
                  key: Key('dream_style_${s.key}'),
                  label: Text(s.value),
                  selected: _style == s.key,
                  onSelected: (_) => setState(() => _style = s.key),
                ),
            ],
          ),
          const SizedBox(height: 12),
          SwitchListTile(
            key: const Key('dream_pictures'),
            contentPadding: EdgeInsets.zero,
            value: _pictures && imagesOn,
            onChanged: imagesOn ? (v) => setState(() => _pictures = v) : null,
            title: const Text('Draw a picture for every scene'),
            subtitle: Text(
              imagesOn
                  ? 'Made by AI after the story is written'
                  : "Pictures aren't switched on yet",
            ),
          ),
          const SizedBox(height: 4),
          Text(
            _cost,
            key: const Key('dream_cost'),
            style: const TextStyle(color: FliqColors.muted, fontSize: 13),
          ),
          const SizedBox(height: 8),
          const Text(
            'Everything is made by AI and marked as AI. Stories about real people, famous characters or other people\'s work are refused.',
            style: TextStyle(color: FliqColors.muted2, fontSize: 12),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(
              _error!,
              key: const Key('dream_error'),
              style: const TextStyle(color: FliqColors.danger),
            ),
          ],
          const SizedBox(height: 20),
          GradientButton(
            key: const Key('dream_go'),
            label: 'Dream it',
            icon: Icons.auto_awesome,
            loading: _busy,
            onPressed: _busy ? null : _go,
          ),
        ],
      ),
    );
  }
}
