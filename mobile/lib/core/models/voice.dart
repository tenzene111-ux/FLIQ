// FLIQ VOICE BRIDGE: translated subtitles (and an optional AI voice) in calls,
// and translated chat messages.

class VoiceLanguage {
  const VoiceLanguage(this.code, this.name);
  factory VoiceLanguage.fromJson(Map<String, dynamic> j) =>
      VoiceLanguage(j['code'] as String, (j['name'] as String?) ?? '');
  final String code;
  final String name;
}

/// The person's own languages.
class VoicePrefs {
  const VoicePrefs({
    this.speak = 'en',
    this.hear = 'en',
    this.audio = false,
    this.voice = 'nova',
  });
  factory VoicePrefs.fromJson(Map<String, dynamic>? j) => VoicePrefs(
    speak: (j?['speak'] as String?) ?? 'en',
    hear: (j?['hear'] as String?) ?? 'en',
    audio: j?['audio'] == true,
    voice: (j?['voice'] as String?) ?? 'nova',
  );
  final String speak;
  final String hear;
  final bool audio;
  final String voice;
}

/// GET /voice: languages, settings and what's left free today.
class VoiceHome {
  const VoiceHome({
    required this.languages,
    required this.voices,
    required this.settings,
    required this.aiOn,
    required this.freeCallsLeft,
    required this.freeMessagesLeft,
    this.freeCallsPerDay = 3,
    this.freeMessagesPerDay = 3,
    this.coinPrice = 1,
    this.maxMinutesPerCall = 30,
  });
  factory VoiceHome.fromJson(Map<String, dynamic> j) => VoiceHome(
    languages: [
      for (final l in (j['languages'] as List?) ?? const [])
        VoiceLanguage.fromJson((l as Map).cast<String, dynamic>()),
    ],
    voices: [for (final v in (j['voices'] as List?) ?? const []) '$v'],
    settings: VoicePrefs.fromJson((j['settings'] as Map?)?.cast()),
    aiOn: j['aiOn'] == true,
    freeCallsLeft: (j['freeCallsLeft'] as num?)?.toInt() ?? 0,
    freeMessagesLeft: (j['freeMessagesLeft'] as num?)?.toInt() ?? 0,
    freeCallsPerDay: (j['freeCallsPerDay'] as num?)?.toInt() ?? 3,
    freeMessagesPerDay: (j['freeMessagesPerDay'] as num?)?.toInt() ?? 3,
    coinPrice: (j['coinPrice'] as num?)?.toInt() ?? 1,
    maxMinutesPerCall: (j['maxMinutesPerCall'] as num?)?.toInt() ?? 30,
  );
  final List<VoiceLanguage> languages;
  final List<String> voices;
  final VoicePrefs settings;
  final bool aiOn;
  final int freeCallsLeft;
  final int freeMessagesLeft;
  final int freeCallsPerDay;
  final int freeMessagesPerDay;
  final int coinPrice;
  final int maxMinutesPerCall;

  String nameOf(String code) =>
      languages.where((l) => l.code == code).firstOrNull?.name ?? code;
}

/// One person's choices for one call.
class CallTranslationChoice {
  const CallTranslationChoice({
    this.shareVoice = false,
    this.subtitles = false,
    this.audio = false,
    this.speak = 'en',
    this.hear = 'en',
    this.secondsLeft,
  });
  factory CallTranslationChoice.fromJson(Map<String, dynamic> j) =>
      CallTranslationChoice(
        shareVoice: j['shareVoice'] == true,
        subtitles: j['subtitles'] == true,
        audio: j['audio'] == true,
        speak: (j['speak'] as String?) ?? 'en',
        hear: (j['hear'] as String?) ?? 'en',
        secondsLeft: (j['secondsLeft'] as num?)?.toInt(),
      );
  final bool shareVoice;
  final bool subtitles;
  final bool audio;
  final String speak;
  final String hear;
  final int? secondsLeft;
}

/// GET/PATCH /voice/calls/:id.
class CallTranslationState {
  const CallTranslationState({
    this.mine,
    this.theirs,
    this.aiOn = true,
    this.settings = const VoicePrefs(),
    this.freeCallsLeft = 0,
  });
  factory CallTranslationState.fromJson(
    Map<String, dynamic> j, {
    CallTranslationState? before,
  }) => CallTranslationState(
    mine: j['mine'] is Map
        ? CallTranslationChoice.fromJson((j['mine'] as Map).cast())
        : null,
    theirs: j['theirs'] is Map
        ? CallTranslationChoice.fromJson((j['theirs'] as Map).cast())
        : null,
    aiOn: j.containsKey('aiOn') ? j['aiOn'] == true : (before?.aiOn ?? true),
    settings: j['settings'] is Map
        ? VoicePrefs.fromJson((j['settings'] as Map).cast())
        : (before?.settings ?? const VoicePrefs()),
    freeCallsLeft: (j['freeCallsLeft'] as num?)?.toInt() ?? 0,
  );
  final CallTranslationChoice? mine;
  final CallTranslationChoice? theirs;
  final bool aiOn;
  final VoicePrefs settings;
  final int freeCallsLeft;

  bool get subtitlesOn => mine?.subtitles ?? false;
  bool get sharingVoice => mine?.shareVoice ?? false;
  bool get theyWantSubtitles => theirs?.subtitles ?? false;
  bool get theyShare => theirs?.shareVoice ?? false;

  /// This phone sends its speech only when both people agreed.
  bool get shouldSendSpeech => sharingVoice && theyWantSubtitles;
}

/// One translated line said in a call.
class CallCaption {
  const CallCaption({
    required this.id,
    required this.speakerId,
    required this.listenerId,
    required this.fromLang,
    required this.toLang,
    required this.text,
    required this.translated,
    required this.createdAt,
  });
  factory CallCaption.fromJson(Map<String, dynamic> j) => CallCaption(
    id: j['id'] as String,
    speakerId: (j['speakerId'] as String?) ?? '',
    listenerId: (j['listenerId'] as String?) ?? '',
    fromLang: (j['fromLang'] as String?) ?? '',
    toLang: (j['toLang'] as String?) ?? '',
    text: (j['text'] as String?) ?? '',
    translated: (j['translated'] as String?) ?? '',
    createdAt:
        DateTime.tryParse('${j['createdAt']}')?.toLocal() ?? DateTime.now(),
  );
  final String id;
  final String speakerId;
  final String listenerId;
  final String fromLang;
  final String toLang;
  final String text;
  final String translated;
  final DateTime createdAt;
}

/// A chat message translated by AI.
class MessageTranslation {
  const MessageTranslation({
    required this.messageId,
    required this.lang,
    required this.text,
    this.fromLang,
    this.transcript,
  });
  factory MessageTranslation.fromJson(Map<String, dynamic> j) =>
      MessageTranslation(
        messageId: j['messageId'] as String,
        lang: (j['lang'] as String?) ?? '',
        text: (j['text'] as String?) ?? '',
        fromLang: j['fromLang'] as String?,
        transcript: j['transcript'] as String?,
      );
  final String messageId;
  final String lang;
  final String text;
  final String? fromLang;

  /// What a voice message says, written out.
  final String? transcript;
}
