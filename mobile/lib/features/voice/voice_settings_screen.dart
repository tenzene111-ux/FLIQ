import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/fliq_api.dart';
import '../../core/data/voice_api.dart';
import '../../core/models/voice.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';

/// Settings → Translation (FLIQ VOICE BRIDGE): your languages and the
/// translated AI voice, used in calls and chats.
class VoiceSettingsScreen extends StatefulWidget {
  const VoiceSettingsScreen({super.key});

  @override
  State<VoiceSettingsScreen> createState() => _VoiceSettingsScreenState();
}

class _VoiceSettingsScreenState extends State<VoiceSettingsScreen> {
  VoiceHome? _home;
  String? _error;

  FliqApi get _api => context.read<FliqApi>();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final h = await _api.voiceHome();
      if (mounted) setState(() => _home = h);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _set(Map<String, Object?> changes) async {
    try {
      await _api.voiceUpdate(changes);
      await _load();
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final h = _home;
    return Scaffold(
      appBar: AppBar(title: const Text('Translation')),
      body: h == null
          ? Center(
              child: _error == null
                  ? const CircularProgressIndicator()
                  : Text(_error!),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                const Text(
                  'FLIQ VOICE BRIDGE translates calls and messages with AI. '
                  'In a call, tap Translate to turn on subtitles. In a chat, '
                  'press and hold a message and tap Translate.',
                  style: TextStyle(color: FliqColors.muted, height: 1.35),
                ),
                const SizedBox(height: 16),
                _picker(
                  'vs_speak',
                  'I speak',
                  h.settings.speak,
                  h.languages,
                  (v) => _set({'speak': v}),
                ),
                _picker(
                  'vs_hear',
                  'Translate into',
                  h.settings.hear,
                  h.languages,
                  (v) => _set({'hear': v}),
                ),
                SwitchListTile(
                  key: const Key('vs_audio'),
                  contentPadding: EdgeInsets.zero,
                  value: h.settings.audio,
                  onChanged: (v) => _set({'audio': v}),
                  title: const Text('Play a translated AI voice in calls'),
                  subtitle: const Text(
                    'Reads subtitles aloud. Always marked as AI.',
                    style: TextStyle(fontSize: 12, color: FliqColors.muted),
                  ),
                ),
                Row(
                  children: [
                    const Expanded(child: Text('AI voice')),
                    DropdownButton<String>(
                      key: const Key('vs_voice'),
                      value: h.voices.contains(h.settings.voice)
                          ? h.settings.voice
                          : null,
                      items: [
                        for (final v in h.voices)
                          DropdownMenuItem(
                            value: v,
                            child: Text(v[0].toUpperCase() + v.substring(1)),
                          ),
                      ],
                      onChanged: (v) => v == null ? null : _set({'voice': v}),
                    ),
                  ],
                ),
                const Divider(height: 32),
                Text(
                  'Today: ${h.freeCallsLeft} of ${h.freeCallsPerDay} free translated calls '
                  'and ${h.freeMessagesLeft} of ${h.freeMessagesPerDay} free message translations left. '
                  'After that, each costs ${h.coinPrice} coin. One call can have up to '
                  '${h.maxMinutesPerCall} minutes of translation.',
                  key: const Key('vs_allowance'),
                  style: const TextStyle(color: FliqColors.muted, height: 1.35),
                ),
                const SizedBox(height: 12),
                const Text(
                  "Privacy: your voice is only sent for translation while you've "
                  'turned on "Translate my voice" in a call. FLIQ never keeps the '
                  'sound, and call subtitles are deleted when the call ends.',
                  style: TextStyle(color: FliqColors.muted, height: 1.35),
                ),
                if (!h.aiOn)
                  const Padding(
                    padding: EdgeInsets.only(top: 12),
                    child: Text(
                      "Translation isn't available right now.",
                      style: TextStyle(color: FliqColors.danger),
                    ),
                  ),
              ],
            ),
    );
  }

  Widget _picker(
    String key,
    String label,
    String value,
    List<VoiceLanguage> langs,
    ValueChanged<String> onChanged,
  ) => Row(
    children: [
      Expanded(child: Text(label)),
      DropdownButton<String>(
        key: Key(key),
        value: langs.any((l) => l.code == value) ? value : null,
        items: [
          for (final l in langs)
            DropdownMenuItem(value: l.code, child: Text(l.name)),
        ],
        onChanged: (v) => v == null ? null : onChanged(v),
      ),
    ],
  );
}
