import 'dart:convert';
import 'dart:typed_data';

import '../models/voice.dart';
import 'fliq_api.dart';

/// FLIQ VOICE BRIDGE calls (/api/voice).
extension VoiceApi on FliqApi {
  Future<VoiceHome> voiceHome() async =>
      VoiceHome.fromJson(await client.get('/voice'));

  Future<VoicePrefs> voiceUpdate(Map<String, Object?> changes) async =>
      VoicePrefs.fromJson(
        ((await client.patch('/voice', body: changes))['settings'] as Map?)
            ?.cast(),
      );

  Future<CallTranslationState> callTranslation(String callId) async =>
      CallTranslationState.fromJson(await client.get('/voice/calls/$callId'));

  Future<CallTranslationState> callTranslationUpdate(
    String callId,
    Map<String, Object?> changes, {
    CallTranslationState? before,
  }) async => CallTranslationState.fromJson(
    await client.patch('/voice/calls/$callId', body: changes),
    before: before,
  );

  /// Sends a piece of this phone's speech (16-bit WAV); returns the
  /// translated line, or null if nothing was said.
  Future<CallCaption?> callSpeech(String callId, Uint8List wav) async {
    final j = await client.post(
      '/voice/calls/$callId/speech',
      body: {'audio': base64Encode(wav)},
    );
    final c = j['caption'];
    return c is Map ? CallCaption.fromJson(c.cast()) : null;
  }

  Future<List<CallCaption>> callCaptions(String callId) async {
    final j = await client.get('/voice/calls/$callId/captions');
    return [
      for (final c in (j['captions'] as List?) ?? const [])
        CallCaption.fromJson((c as Map).cast()),
    ];
  }

  /// The translated AI voice for one line (MP3) and its label.
  Future<(Uint8List, String)> captionVoice(String captionId) async {
    final j = await client.post('/voice/captions/$captionId/audio');
    return (
      base64Decode(j['audio'] as String),
      (j['label'] as String?) ?? 'AI voice',
    );
  }

  Future<MessageTranslation> translateMessage(
    String messageId, {
    String? to,
  }) async {
    final j = await client.post(
      '/voice/messages/$messageId/translate',
      body: {if (to != null) 'to': to},
    );
    return MessageTranslation.fromJson(
      (j['translation'] as Map).cast<String, dynamic>(),
    );
  }
}
