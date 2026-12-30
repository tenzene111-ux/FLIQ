import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:fliq_mobile/core/auth/auth_repository.dart';
import 'package:fliq_mobile/core/auth/auth_state.dart';
import 'package:fliq_mobile/core/auth/fliq_user.dart';
import 'package:fliq_mobile/core/data/fliq_api.dart';
import 'package:fliq_mobile/core/models/inbox.dart';
import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/core/realtime/live_updates.dart';
import 'package:fliq_mobile/features/calls/call_screen.dart';
import 'package:fliq_mobile/features/inbox/chat_screen.dart';
import 'package:fliq_mobile/features/voice/call_translator.dart';
import 'package:fliq_mobile/features/voice/speech_chunker.dart';
import 'package:fliq_mobile/features/voice/voice_player.dart';
import 'package:fliq_mobile/features/voice/voice_settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../helpers/fake_server.dart';
import '../../helpers/in_memory_token_storage.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

class _FakeEngine implements CallEngine {
  final _remote = StreamController<bool>.broadcast();
  void Function(Uint8List pcm)? mic;
  final micCalls = <bool>[];
  final ducks = <bool>[];

  void otherJoins() => _remote.add(true);

  @override
  Stream<bool> get remote => _remote.stream;
  @override
  Future<bool> join(CallPass pass, {required bool video}) async => true;
  @override
  Future<void> leave() async {}
  @override
  Future<void> setMuted(bool muted) async {}
  @override
  Future<void> renew(String token) async {}
  @override
  Future<void> setSpeaker(bool on) async {}
  @override
  Future<void> setCamera(bool on) async {}
  @override
  Future<void> switchCamera() async {}
  @override
  Widget? localView() => null;
  @override
  Widget? remoteView() => null;
  @override
  Future<void> listenToMic(void Function(Uint8List pcm)? onPcm) async {
    mic = onPcm;
    micCalls.add(onPcm != null);
  }

  @override
  Future<void> duckOther(bool duck) async => ducks.add(duck);
}

class _FakePlayer implements VoicePlayer {
  final played = <Uint8List>[];
  Completer<void>? hold;
  @override
  Future<void> play(Uint8List mp3) async {
    played.add(mp3);
    await hold?.future;
  }

  @override
  Future<void> stop() async {}
}

/// 100 ms of sound at a fixed loudness (16 kHz mono 16-bit).
Uint8List _frame(int amplitude) {
  final b = ByteData(3200);
  for (var i = 0; i < 1600; i++) {
    b.setInt16(i * 2, i.isEven ? amplitude : -amplitude, Endian.little);
  }
  return b.buffer.asUint8List();
}

Map<String, dynamic> _caption(String id, {String speaker = 'id-bob'}) => {
  'id': id,
  'callId': 'c1',
  'speakerId': speaker,
  'listenerId': speaker == 'u1' ? 'id-bob' : 'u1',
  'fromLang': speaker == 'u1' ? 'en' : 'es',
  'toLang': speaker == 'u1' ? 'es' : 'en',
  'text': speaker == 'u1' ? 'see you soon' : 'hola amiga',
  'translated': speaker == 'u1' ? 'hasta pronto' : 'hello friend',
  'createdAt': DateTime.now().toUtc().toIso8601String(),
};

FliqApi _api(FakeFliqServer server) => FliqApi(
  ApiClient(
    baseUrl: 'http://test/api',
    tokenStorage: InMemoryTokenStorage('tok-1'),
    client: server.client,
  ),
);

Widget _wrap(
  FakeFliqServer server,
  Widget home, {
  CallEngine? engine,
  VoicePlayer? player,
}) {
  final storage = InMemoryTokenStorage('tok-1');
  final client = ApiClient(
    baseUrl: 'http://test/api',
    tokenStorage: storage,
    client: server.client,
  );
  final auth = AuthState(
    repository: AuthRepository(apiClient: client, tokenStorage: storage),
  )..user = FliqUser(id: 'u1', username: 'alice', displayName: 'Alice');
  return MultiProvider(
    providers: [
      Provider<FliqApi>.value(value: FliqApi(client)),
      ChangeNotifierProvider<AuthState>.value(value: auth),
      if (engine != null)
        Provider<CallEngine Function()>.value(value: () => engine),
      if (player != null) Provider<VoicePlayer>.value(value: player),
    ],
    child: MaterialApp(home: home),
  );
}

const _activeCall = CallInfo(
  id: 'c1',
  conversationId: 'conv1',
  callerId: 'u1',
  type: 'video',
  status: 'ringing',
);
const _pass = CallPass(appId: 'a', channel: 'c1', uid: 1, token: 't');

void main() {
  group('speech chunker', () {
    test('silence is never sent', () {
      final out = <Uint8List>[];
      final c = SpeechChunker(onSpeech: out.add);
      for (var i = 0; i < 50; i++) {
        c.add(_frame(10));
      }
      c.flush();
      expect(out, isEmpty);
    });

    test('speech then a pause becomes one WAV', () {
      final out = <Uint8List>[];
      final c = SpeechChunker(onSpeech: out.add);
      for (var i = 0; i < 10; i++) {
        c.add(_frame(3000)); // 1 s of talking
      }
      for (var i = 0; i < 7; i++) {
        c.add(_frame(0)); // a pause
      }
      expect(out, hasLength(1));
      final wav = out.single;
      expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
      expect(String.fromCharCodes(wav.sublist(8, 12)), 'WAVE');
      final h = ByteData.sublistView(wav);
      expect(h.getUint32(24, Endian.little), 16000);
      expect(h.getUint16(34, Endian.little), 16);
      expect(wav.length, greaterThan(44 + 32000));
    });

    test('long talk is cut so subtitles keep up; a short blip is dropped', () {
      final out = <Uint8List>[];
      final c = SpeechChunker(onSpeech: out.add, maxSeconds: 2);
      for (var i = 0; i < 45; i++) {
        c.add(_frame(3000));
      }
      expect(out, hasLength(2));

      out.clear();
      c.reset();
      c.add(_frame(3000)); // 0.1 s cough
      for (var i = 0; i < 7; i++) {
        c.add(_frame(0));
      }
      expect(out, isEmpty);
    });
  });

  group('call translator', () {
    test(
      'the microphone is only used when both agree, live and unmuted',
      () async {
        final server = FakeFliqServer();
        final engine = _FakeEngine();
        final t = CallTranslator(
          api: _api(server),
          callId: 'c1',
          myId: 'u1',
          player: _FakePlayer(),
        );
        await t.load();
        t.attach(engine, live: true, muted: false);
        expect(engine.mic, isNull, reason: 'nobody turned anything on');

        await t.update({'shareVoice': true});
        expect(engine.mic, isNull, reason: 'Bob does not want subtitles yet');

        server.voiceTheirs = {'subtitles': true, 'shareVoice': false};
        await t.load();
        expect(engine.mic, isNotNull, reason: 'both agreed');
        expect(t.micOn, isTrue);

        t.attach(engine, live: true, muted: true);
        expect(engine.mic, isNull, reason: 'muted: nothing is sent');
        t.attach(engine, live: true, muted: false);
        expect(engine.mic, isNotNull);

        await t.update({'shareVoice': false});
        expect(engine.mic, isNull, reason: 'stopped sharing');
        t.dispose();
      },
    );

    test(
      'speech goes to the server; subtitles arrive live, once each',
      () async {
        final server = FakeFliqServer()
          ..voiceMine = {'shareVoice': true, 'subtitles': true, 'audio': false}
          ..voiceTheirs = {'subtitles': true, 'shareVoice': true};
        final engine = _FakeEngine();
        final signals = StreamController<LiveSignal>.broadcast();
        final t = CallTranslator(
          api: _api(server),
          callId: 'c1',
          myId: 'u1',
          player: _FakePlayer(),
          signals: signals.stream,
        );
        await t.load();
        t.attach(engine, live: true, muted: false);
        for (var i = 0; i < 8; i++) {
          engine.mic!(_frame(3000));
        }
        for (var i = 0; i < 7; i++) {
          engine.mic!(_frame(0));
        }
        await Future<void>.delayed(Duration.zero);
        final sent = server.hits('POST', '/voice/calls/c1/speech').single;
        final audio = base64Decode(jsonDecode(sent.body)['audio'] as String);
        expect(String.fromCharCodes(audio.sublist(0, 4)), 'RIFF');

        signals.add(LiveSignal('call_caption', _caption('k1')));
        signals.add(LiveSignal('call_caption', _caption('k1')));
        signals.add(
          LiveSignal('call_caption', {..._caption('k2'), 'callId': 'other'}),
        );
        await Future<void>.delayed(Duration.zero);
        expect(t.captions.map((c) => c.id), ['k1']);
        expect(t.captions.single.translated, 'hello friend');
        t.dispose();
        await signals.close();
      },
    );

    test('the translated AI voice plays for the listener, labelled', () async {
      final server = FakeFliqServer()
        ..voiceMine = {'shareVoice': false, 'subtitles': true, 'audio': true}
        ..voiceTheirs = {'subtitles': false, 'shareVoice': true};
      final engine = _FakeEngine();
      final player = _FakePlayer()..hold = Completer<void>();
      final signals = StreamController<LiveSignal>.broadcast();
      final t = CallTranslator(
        api: _api(server),
        callId: 'c1',
        myId: 'u1',
        player: player,
        signals: signals.stream,
      );
      await t.load();
      t.attach(engine, live: true, muted: false);

      signals.add(LiveSignal('call_caption', _caption('k1')));
      // My own line is never read back to me.
      signals.add(LiveSignal('call_caption', _caption('k2', speaker: 'u1')));
      for (var i = 0; i < 5; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(player.played, hasLength(1));
      expect(t.playing, 'AI voice · translated from Spanish');
      expect(engine.ducks, [true], reason: "Bob's own voice is turned down");

      player.hold!.complete();
      for (var i = 0; i < 5; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(t.playing, isNull);
      expect(engine.ducks, [true, false]);
      expect(server.hits('POST', '/voice/captions/k2/audio'), isEmpty);
      t.dispose();
      await signals.close();
    });
  });

  group('call screen', () {
    testWidgets('Translate turns subtitles on and shows them labelled AI', (
      tester,
    ) async {
      final server = FakeFliqServer()
        ..voiceTheirs = {'subtitles': false, 'shareVoice': true};
      final engine = _FakeEngine();
      await tester.pumpWidget(
        _wrap(
          server,
          const CallScreen(call: _activeCall, peerName: 'Bob', pass: _pass),
          engine: engine,
          player: _FakePlayer(),
        ),
      );
      await _settle(tester);
      engine.otherJoins();
      await _settle(tester);

      await tester.tap(find.byKey(const Key('call_translate')));
      await _settle(tester);
      expect(find.text('Translate this call'), findsOneWidget);
      expect(
        find.text('3 of 3 free translated calls left today'),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('vb_subtitles')));
      await _settle(tester);
      final patch = server.hits('PATCH', '/voice/calls/c1').single;
      expect(jsonDecode(patch.body)['subtitles'], true);
      Navigator.of(tester.element(find.text('Translate this call'))).pop();
      await _settle(tester);

      // Bob talks: the next check for subtitles finds his line.
      server.voiceCaptions.add(_caption('k1'));
      await tester.pump(const Duration(seconds: 5));
      await _settle(tester);
      expect(find.text('hello friend'), findsOneWidget);
      expect(
        find.text('AI translation · from Spanish · "hola amiga"'),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('call_end')));
      await tester.pump(const Duration(seconds: 1));
      await _settle(tester);
    });

    testWidgets('when the other person asks, you choose to allow your voice', (
      tester,
    ) async {
      final server = FakeFliqServer()
        ..voiceTheirs = {'subtitles': true, 'shareVoice': false};
      final engine = _FakeEngine();
      await tester.pumpWidget(
        _wrap(
          server,
          const CallScreen(call: _activeCall, peerName: 'Bob', pass: _pass),
          engine: engine,
          player: _FakePlayer(),
        ),
      );
      await _settle(tester);
      engine.otherJoins();
      await _settle(tester);

      expect(find.byKey(const Key('vb_they_ask')), findsOneWidget);
      expect(engine.mic, isNull, reason: 'nothing is sent before you allow');
      await tester.tap(find.byKey(const Key('vb_allow')));
      await _settle(tester);
      final patch = server.hits('PATCH', '/voice/calls/c1').single;
      expect(jsonDecode(patch.body)['shareVoice'], true);
      expect(find.byKey(const Key('vb_sharing')), findsOneWidget);
      expect(find.text('Your voice is being translated by AI'), findsOneWidget);
      expect(engine.mic, isNotNull);

      await tester.tap(find.byKey(const Key('call_end')));
      await tester.pump(const Duration(seconds: 1));
      await _settle(tester);
    });

    testWidgets('out of free translated calls explains the coin', (
      tester,
    ) async {
      final server = FakeFliqServer()
        ..voiceFreeCallsLeft = 0
        ..voiceSubtitlesError = 402;
      final engine = _FakeEngine();
      await tester.pumpWidget(
        _wrap(
          server,
          const CallScreen(call: _activeCall, peerName: 'Bob', pass: _pass),
          engine: engine,
          player: _FakePlayer(),
        ),
      );
      await _settle(tester);
      engine.otherJoins();
      await _settle(tester);
      await tester.tap(find.byKey(const Key('call_translate')));
      await _settle(tester);
      expect(find.text('Costs 1 coin for this call'), findsOneWidget);
      await tester.tap(find.byKey(const Key('vb_subtitles')));
      await _settle(tester);
      expect(find.byKey(const Key('vb_problem')), findsOneWidget);
      expect(find.text('Out of free translations'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await _settle(tester);
    });
  });

  group('chat', () {
    testWidgets('a message translates, labelled AI', (tester) async {
      final server = FakeFliqServer();
      await tester.pumpWidget(
        _wrap(
          server,
          const ChatScreen(
            conversationId: 'conv1',
            title: 'Bob',
            username: 'bob',
          ),
        ),
      );
      await _settle(tester);
      await tester.longPress(find.text('Hey Alice!'));
      await _settle(tester);
      expect(find.text('Translate'), findsOneWidget);
      await tester.tap(find.byKey(const Key('msg_translate')));
      await _settle(tester);
      expect(server.hits('POST', '/voice/messages/m1/translate'), hasLength(1));
      expect(find.byKey(const Key('msg_translation_m1')), findsOneWidget);
      expect(find.text('Hello Alice! (translated)'), findsOneWidget);
      expect(find.text('AI translation · from Spanish'), findsOneWidget);
    });

    testWidgets('a voice message is written out and translated', (
      tester,
    ) async {
      final server = FakeFliqServer();
      server.chat.add({
        'id': 'm9',
        'conversationId': 'conv1',
        'type': 'audio',
        'mediaUrl': 'https://r2.test/chat/voice.m4a',
        'isDeleted': false,
        'createdAt': '2026-12-12T10:01:00Z',
        'sender': userJson(id: 'id-bob', username: 'bob'),
      });
      await tester.pumpWidget(
        _wrap(
          server,
          const ChatScreen(
            conversationId: 'conv1',
            title: 'Bob',
            username: 'bob',
          ),
        ),
      );
      await _settle(tester);
      await tester.longPress(find.byKey(const Key('bubble_m9')));
      await _settle(tester);
      expect(find.text('Write out and translate'), findsOneWidget);
      await tester.tap(find.byKey(const Key('msg_translate')));
      await _settle(tester);
      expect(find.text('“hola, nos vemos mañana”'), findsOneWidget);
      expect(find.text('hi, see you tomorrow'), findsOneWidget);
    });
  });

  testWidgets('Settings → Translation sets languages and the AI voice', (
    tester,
  ) async {
    final server = FakeFliqServer();
    await tester.pumpWidget(_wrap(server, const VoiceSettingsScreen()));
    await _settle(tester);
    expect(find.byKey(const Key('vs_allowance')), findsOneWidget);
    expect(find.textContaining('3 of 3 free translated calls'), findsOneWidget);
    await tester.tap(find.byKey(const Key('vs_audio')));
    await _settle(tester);
    final patch = server.hits('PATCH', '/voice').single;
    expect(jsonDecode(patch.body), {'audio': true});
    expect(server.voicePrefs['audio'], true);
  });
}
