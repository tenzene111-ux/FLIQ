# FLIQ VOICE BRIDGE

Translated voice and video calls, and translated chat messages. Built on the
existing calls (Agora, `src/lib/calls.ts`) and chats; nothing about how a call
connects changed.

## In a call

- **Translate** (new call button) opens a sheet: *I speak*, *Subtitles in*,
  *Show <name> in subtitles*, *Also play a translated AI voice*, *Translate my
  voice for <name>*.
- Nothing is translated unless **both** agree: the listener turns subtitles on
  and the speaker turns on "Translate my voice". When the other person asks,
  the speaker sees a banner with **Allow**; while their voice is being sent a
  banner says so.
- The phone listens to its own microphone through Agora's audio frame observer
  (16 kHz mono PCM, `CallEngine.listenToMic`). `SpeechChunker` cuts speech at a
  pause (0.6 s) or at 6 s; silence and short blips are never sent. Each piece
  goes to `POST /api/voice/calls/:id/speech` as a WAV.
- The server writes it out (`gpt-4o-mini-transcribe`, `VOICE_STT_MODEL`, with
  the speaker's language), translates it into the listener's language
  (`gpt-4o-mini`, `VOICE_TRANSLATE_MODEL`) and saves one `CallCaption`. A
  database trigger sends it to both phones at once (`call_caption`); the phone
  also checks every 4 s as a backup.
- Subtitles show the translation large and "AI translation · from Spanish ·
  "original"" under it. Your own lines show as "You: …".
- The translated AI voice (`gpt-4o-mini-tts`, `VOICE_TTS_MODEL`; built-in
  voices only, never a copy of anyone's voice) is fetched by the listener only
  (`POST /api/voice/captions/:id/audio`). While it plays, the other person's
  voice is turned down and a banner says "AI voice · translated from …".

## In a chat

Press and hold a message → **Translate** (text) or **Write out and translate**
(voice message). The translation shows under the message, labelled "AI
translation". Voice messages are only fetched from FLIQ's own storage
(`R2_PUBLIC_URL`). Each message/language is translated once and kept
(`MessageTranslation`), so opening it again is free.

## Settings

Settings → Translation (VOICE BRIDGE): languages, the AI voice on/off and which
voice, what's left free today.

## Cost and limits

- 3 translated calls a day free (turning subtitles on in a call), then 1 coin
  per call (ledger kind `ai_translation`). Off and on again in the same call is
  free. Sharing your voice is always free.
- Up to 30 minutes of translated speech per listener per call.
- 3 message translations a day free, then 1 coin each.
- All AI spending counts toward `AI_MONTHLY_CAP_USD` (default $50, shared with
  FLIQ AGENT). With no key or past the cap, translation says it isn't
  available. Nothing is faked.

## Privacy

- Call audio is sent to OpenAI to be written out and is never stored.
- Call subtitles are deleted when the call ends (on every read, and by the AWS
  API's one-minute timer).
- Only the two people in the call can read its subtitles; only people in a chat
  can translate its messages.

## API (`/api/voice`, owned by the AWS API; same handlers on the website)

| Method | Path | |
|---|---|---|
| GET | `/voice` | languages, settings, free uses left |
| PATCH | `/voice` | `{speak?, hear?, audio?, voice?}` |
| GET/PATCH | `/voice/calls/:callId` | my and the other person's choices |
| POST | `/voice/calls/:callId/speech` | `{audio}` base64 WAV → one subtitle |
| GET | `/voice/calls/:callId/captions` | subtitles so far |
| POST | `/voice/captions/:id/audio` | the listener's AI voice (MP3) |
| POST | `/voice/messages/:id/translate` | `{to?}` |

Checks: `scripts/test/voice-check.mjs` (CI runs it on the website without AI
and on the API with the fake OpenAI). App tests:
`mobile/test/features/voice/voice_bridge_test.dart`.

Also fixed: phones now subscribe to the `call` live signal, so a ringing call
shows straight away while the app is open (before, it only arrived by push or
the 3-second check).
