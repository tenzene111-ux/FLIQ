import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/fliq_api.dart';
import '../../core/data/voice_api.dart';
import '../../core/models/voice.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import 'call_translator.dart';

/// Language codes to names, for the few lines shown during a call.
const _names = {
  'en': 'English',
  'hi': 'Hindi',
  'ne': 'Nepali',
  'bn': 'Bengali',
  'ur': 'Urdu',
  'ta': 'Tamil',
  'te': 'Telugu',
  'mr': 'Marathi',
  'gu': 'Gujarati',
  'pa': 'Punjabi',
  'es': 'Spanish',
  'fr': 'French',
  'de': 'German',
  'it': 'Italian',
  'pt': 'Portuguese',
  'ru': 'Russian',
  'ar': 'Arabic',
  'tr': 'Turkish',
  'id': 'Indonesian',
  'zh': 'Chinese',
  'ja': 'Japanese',
  'ko': 'Korean',
};
String languageName(String code) => _names[code] ?? code;

/// Explains a translation error (no coins, AI unavailable) in a dialog.
Future<void> showTranslateProblem(BuildContext context, ApiException e) =>
    showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        key: const Key('vb_problem'),
        title: Text(
          e.statusCode == 402 ? 'Out of free translations' : 'Translation',
        ),
        content: Text(
          e.statusCode == 402
              ? '${e.message}\n\nGet coins in your wallet to keep translating.'
              : e.message,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('OK'),
          ),
        ],
      ),
    );

/// The Translate sheet in a call: languages, subtitles, sharing your voice,
/// and the translated AI voice.
Future<void> showCallTranslateSheet(
  BuildContext context, {
  required CallTranslator translator,
  required String peerName,
}) async {
  VoiceHome? home;
  try {
    home = await context.read<FliqApi>().voiceHome();
  } catch (_) {}
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF12121E),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => ChangeNotifierProvider.value(
      value: translator,
      child: _TranslateSheet(home: home, peerName: peerName),
    ),
  );
}

class _TranslateSheet extends StatefulWidget {
  const _TranslateSheet({required this.home, required this.peerName});
  final VoiceHome? home;
  final String peerName;

  @override
  State<_TranslateSheet> createState() => _TranslateSheetState();
}

class _TranslateSheetState extends State<_TranslateSheet> {
  bool _busy = false;

  Future<void> _set(Map<String, Object?> changes) async {
    setState(() => _busy = true);
    try {
      await context.read<CallTranslator>().update(changes);
    } on ApiException catch (e) {
      if (mounted) await showTranslateProblem(context, e);
    } catch (_) {
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.watch<CallTranslator>();
    final s = t.state;
    final home = widget.home;
    final speak =
        s?.mine?.speak ?? s?.settings.speak ?? home?.settings.speak ?? 'en';
    final hear =
        s?.mine?.hear ?? s?.settings.hear ?? home?.settings.hear ?? 'en';
    final langs =
        home?.languages ??
        [for (final e in _names.entries) VoiceLanguage(e.key, e.value)];
    final aiOn = s?.aiOn ?? home?.aiOn ?? true;

    Widget picker(String key, String label, String value, String field) => Row(
      children: [
        Expanded(child: Text(label, style: const TextStyle(fontSize: 15))),
        DropdownButton<String>(
          key: Key(key),
          value: langs.any((l) => l.code == value) ? value : null,
          dropdownColor: const Color(0xFF1E1E2E),
          underline: const SizedBox.shrink(),
          items: [
            for (final l in langs)
              DropdownMenuItem(value: l.code, child: Text(l.name)),
          ],
          onChanged: _busy ? null : (v) => v == null ? null : _set({field: v}),
        ),
      ],
    );

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.translate_rounded, color: FliqColors.cyan),
                SizedBox(width: 10),
                Text(
                  'Translate this call',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                ),
              ],
            ),
            const SizedBox(height: 4),
            const Text(
              'Translations are made by AI and may have mistakes.',
              style: TextStyle(fontSize: 12, color: Colors.white60),
            ),
            if (!aiOn)
              const Padding(
                padding: EdgeInsets.only(top: 10),
                child: Text(
                  "Translation isn't available right now.",
                  key: Key('vb_ai_off'),
                  style: TextStyle(color: FliqColors.danger),
                ),
              ),
            const SizedBox(height: 10),
            picker('vb_speak', 'I speak', speak, 'speak'),
            picker('vb_hear', 'Subtitles in', hear, 'hear'),
            const Divider(color: Colors.white12),
            SwitchListTile(
              key: const Key('vb_subtitles'),
              contentPadding: EdgeInsets.zero,
              value: s?.subtitlesOn ?? false,
              onChanged: _busy
                  ? null
                  : (v) => _set({'subtitles': v, 'hear': hear}),
              title: Text('Show ${widget.peerName} in subtitles'),
              subtitle: Text(
                (s?.subtitlesOn ?? false)
                    ? (s!.theyShare
                          ? 'On'
                          : 'Waiting for ${widget.peerName} to allow their voice to be translated')
                    : home == null
                    ? 'Uses a free translated call'
                    : home.freeCallsLeft > 0
                    ? '${home.freeCallsLeft} of ${home.freeCallsPerDay} free translated calls left today'
                    : 'Costs ${home.coinPrice} coin for this call',
                style: const TextStyle(fontSize: 12, color: Colors.white60),
              ),
            ),
            SwitchListTile(
              key: const Key('vb_audio'),
              contentPadding: EdgeInsets.zero,
              value: s?.mine?.audio ?? false,
              onChanged: _busy ? null : (v) => _set({'audio': v}),
              title: const Text('Also play a translated AI voice'),
              subtitle: const Text(
                "An AI voice reads the subtitles aloud and is always marked as AI. It doesn't copy anyone's voice.",
                style: TextStyle(fontSize: 12, color: Colors.white60),
              ),
            ),
            SwitchListTile(
              key: const Key('vb_share'),
              contentPadding: EdgeInsets.zero,
              value: s?.sharingVoice ?? false,
              onChanged: _busy
                  ? null
                  : (v) => _set({'shareVoice': v, 'speak': speak}),
              title: Text('Translate my voice for ${widget.peerName}'),
              subtitle: const Text(
                "While on, what you say is sent to FLIQ's AI to be written out and translated. The sound isn't kept, and subtitles are deleted when the call ends.",
                style: TextStyle(fontSize: 12, color: Colors.white60),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Subtitles, the "AI voice" label and the privacy banners, over the call.
class CallSubtitles extends StatelessWidget {
  const CallSubtitles({
    super.key,
    required this.myId,
    required this.peerName,
    required this.onAllow,
  });
  final String myId;
  final String peerName;
  final VoidCallback onAllow;

  @override
  Widget build(BuildContext context) {
    final t = context.watch<CallTranslator>();
    final lines = t.captions.reversed.take(3).toList().reversed.toList();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (t.theyAsk)
          _Banner(
            key: const Key('vb_they_ask'),
            icon: Icons.closed_caption_rounded,
            text:
                '$peerName turned on translated subtitles. Translate your voice for them?',
            action: TextButton(
              key: const Key('vb_allow'),
              onPressed: onAllow,
              child: const Text('Allow'),
            ),
          ),
        if (t.micOn)
          const _Banner(
            key: Key('vb_sharing'),
            icon: Icons.graphic_eq_rounded,
            text: 'Your voice is being translated by AI',
          ),
        if (t.problem != null)
          _Banner(
            key: const Key('vb_trouble'),
            icon: Icons.info_outline_rounded,
            text: t.problem!,
          ),
        if (t.playing != null)
          _Banner(
            key: const Key('vb_ai_voice_label'),
            icon: Icons.record_voice_over_rounded,
            text: t.playing!,
            color: FliqColors.cyan,
          ),
        for (final c in lines)
          if (c.listenerId == myId ? t.subtitlesOn : true)
            Padding(
              key: Key('vb_caption_${c.id}'),
              padding: const EdgeInsets.only(top: 6),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.62),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 9),
                  child: c.speakerId == myId
                      ? Text(
                          'You: ${c.text}',
                          style: const TextStyle(
                            fontSize: 13,
                            color: Colors.white70,
                          ),
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              c.translated,
                              style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w600,
                                height: 1.25,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              c.fromLang == c.toLang
                                  ? 'AI subtitles'
                                  : 'AI translation · from ${languageName(c.fromLang)} · "${c.text}"',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11,
                                color: Colors.white60,
                              ),
                            ),
                          ],
                        ),
                ),
              ),
            ),
      ],
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({
    super.key,
    required this.icon,
    required this.text,
    this.action,
    this.color,
  });
  final IconData icon;
  final String text;
  final Widget? action;
  final Color? color;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: (color ?? Colors.white).withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Row(
          children: [
            Icon(icon, size: 18, color: color ?? Colors.white),
            const SizedBox(width: 8),
            Expanded(child: Text(text, style: const TextStyle(fontSize: 13))),
            ?action,
          ],
        ),
      ),
    ),
  );
}
