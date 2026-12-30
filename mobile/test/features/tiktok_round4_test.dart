import 'dart:convert';

import 'package:fliq_mobile/core/auth/auth_repository.dart';
import 'package:fliq_mobile/core/auth/auth_state.dart';
import 'package:fliq_mobile/core/auth/supabase_session.dart';
import 'package:fliq_mobile/core/auth/two_step.dart';
import 'package:fliq_mobile/core/data/fliq_api.dart';
import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/core/ui/fliq_theme.dart';
import 'package:fliq_mobile/core/ui/pip.dart';
import 'package:fliq_mobile/features/auth/login_screen.dart';
import 'package:fliq_mobile/features/feed/video_page.dart';
import 'package:fliq_mobile/features/settings/two_step_screen.dart';
import 'package:fliq_mobile/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fake_server.dart';
import '../helpers/fake_video_player.dart';
import '../helpers/in_memory_token_storage.dart';

// 2-step verification, editing a post, and picture-in-picture.

const _pip = MethodChannel('fliq/pip');

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

ApiClient _client(FakeFliqServer server, InMemoryTokenStorage storage) =>
    ApiClient(
      baseUrl: 'http://test/api',
      tokenStorage: storage,
      client: server.client,
    );

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(Key(key)));
  await tester.tap(find.byKey(Key(key)));
  await _settle(tester);
}

Map<String, dynamic> _body(FakeFliqServer s, String method, String path) =>
    jsonDecode(s.hits(method, path).last.body) as Map<String, dynamic>;

Future<AuthState> _signIn(WidgetTester tester, FakeFliqServer server) async {
  _phone(tester);
  final storage = InMemoryTokenStorage();
  final auth = AuthState(
    repository: AuthRepository(
      apiClient: _client(server, storage),
      tokenStorage: storage,
    ),
  );
  await tester.pumpWidget(
    ChangeNotifierProvider<AuthState>.value(
      value: auth,
      child: MaterialApp(theme: FliqTheme.dark(), home: const LoginScreen()),
    ),
  );
  await tester.enterText(find.byKey(const Key('login_email_field')), 'alice');
  await tester.enterText(
    find.byKey(const Key('login_password_field')),
    'Password123!',
  );
  await _tap(tester, 'login_submit_button');
  return auth;
}

Future<void> _openTwoStep(
  WidgetTester tester,
  FakeFliqServer server,
  InMemoryTokenStorage storage,
) async {
  _phone(tester);
  await tester.pumpWidget(
    Provider<FliqApi>(
      create: (_) => FliqApi(_client(server, storage)),
      child: MaterialApp(theme: FliqTheme.dark(), home: const TwoStepScreen()),
    ),
  );
  await _settle(tester);
}

Future<void> _password(WidgetTester tester, String password) async {
  await tester.enterText(find.byKey(const Key('two_step_password')), password);
  await _tap(tester, 'two_step_continue');
}

void main() {
  late FakeVideoPlayer player;
  late List<Map<String, dynamic>> ready;
  // The real font, so text takes the room it does on a phone.
  setUpAll(() async {
    final font = FontLoader('Outfit');
    for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      font.addFont(rootBundle.load('assets/fonts/Outfit-$w.ttf'));
    }
    await font.load();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    player = FakeVideoPlayer.install();
    ready = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_pip, (call) async {
          ready.add((call.arguments as Map).cast<String, dynamic>());
          return true;
        });
  });

  Future<void> window(
    WidgetTester tester, {
    required bool active,
    bool closed = false,
  }) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      _pip.name,
      _pip.codec.encodeMethodCall(
        MethodCall('changed', {'active': active, 'closed': closed}),
      ),
      (_) {},
    );
    await _settle(tester);
  }

  Future<void> openApp(WidgetTester tester, FakeFliqServer server) async {
    _phone(tester);
    final storage = InMemoryTokenStorage('tok-1');
    await tester.pumpWidget(
      FliqApp(tokenStorage: storage, apiClient: _client(server, storage)),
    );
    await _settle(tester);
  }

  Future<void> openMenu(WidgetTester tester) async {
    await tester.longPressAt(
      tester.getCenter(find.byType(VideoPage).hitTestable().first),
    );
    await _settle(tester);
  }

  group('signing in with 2-step on', () {
    FakeFliqServer server() => FakeFliqServer()
      ..twoStep = {
        'on': true,
        'methods': ['app', 'email'],
      };

    testWidgets('the password is not enough; the code signs in', (
      tester,
    ) async {
      final s = server();
      final auth = await _signIn(tester, s);
      expect(_body(s, 'POST', '/auth/login')['twoStep'], true);
      expect(auth.status, isNot(AuthStatus.authenticated));
      expect(find.text('2-step verification'), findsOneWidget);

      await tester.enterText(find.byKey(const Key('two_step_code')), '000000');
      await _tap(tester, 'two_step_submit');
      expect(find.text('That code is wrong or has run out'), findsOneWidget);
      expect(auth.status, isNot(AuthStatus.authenticated));

      await tester.enterText(find.byKey(const Key('two_step_code')), '123456');
      await _tap(tester, 'two_step_submit');
      expect(auth.status, AuthStatus.authenticated);
      expect(auth.twoStep, isNull);
    });

    testWidgets('an emailed code, a backup code, and back', (tester) async {
      final s = server();
      final auth = await _signIn(tester, s);
      await _tap(tester, 'two_step_use_email');
      expect(_body(s, 'POST', '/auth/two-step/login'), {
        'ticket': 'ticket-1',
        'method': 'email',
      });
      expect(
        find.text('We sent a 6-digit code to a***@example.com.'),
        findsOneWidget,
      );
      await _tap(tester, 'two_step_use_backup');
      await tester.enterText(find.byKey(const Key('two_step_code')), 'x');
      await _tap(tester, 'two_step_submit');
      expect(_body(s, 'POST', '/auth/two-step/login')['method'], 'backup');
      await _tap(tester, 'two_step_back');
      expect(find.byKey(const Key('login_submit_button')), findsOneWidget);
      expect(auth.twoStep, isNull);
    });

    testWidgets('a ticket that ran out goes back to the password', (
      tester,
    ) async {
      final auth = await _signIn(tester, server());
      auth.twoStep = const TwoStepAsk(
        ticket: 'old',
        methods: [TwoStepMethod.app],
        email: '',
      );
      await tester.enterText(find.byKey(const Key('two_step_code')), '123456');
      await _tap(tester, 'two_step_submit');
      expect(find.byKey(const Key('login_submit_button')), findsOneWidget);
      expect(find.text('Expired'), findsOneWidget);
    });
  });

  group('2-step settings', () {
    testWidgets('turn the authenticator app on, then off', (tester) async {
      final server = FakeFliqServer();
      final storage = InMemoryTokenStorage(
        'tok-1',
        const SupabaseSession(
          accessToken: 'tok-1',
          refreshToken: 'r',
          expiresAt: 4102444800,
        ),
      );
      await _openTwoStep(tester, server, storage);

      await _tap(tester, 'two_step_app');
      await _password(tester, 'wrong');
      expect(find.text('Password is incorrect'), findsOneWidget);

      await _tap(tester, 'two_step_app');
      await _password(tester, 'Password123!');
      expect(find.text('ABCDEFGH'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('two_step_first_code')),
        '123456',
      );
      await _tap(tester, 'two_step_turn_on');
      // The server only takes the FLIQ token from now on.
      expect(storage.supabase, isNull);
      expect(find.text('aaaa-bbbb\ncccc-dddd'), findsOneWidget);
      await _tap(tester, 'backup_codes_saved');
      expect(find.text('8 left'), findsOneWidget);

      await _tap(tester, 'two_step_app');
      await _password(tester, 'Password123!');
      expect(server.twoStep['on'], false);
      expect(find.byKey(const Key('new_backup_codes')), findsNothing);
    });

    testWidgets('Google and Apple accounts are sent there', (tester) async {
      final server = FakeFliqServer();
      server.twoStep = {...server.twoStep, 'hasPassword': false};
      await _openTwoStep(tester, server, InMemoryTokenStorage('tok-1'));
      expect(find.byKey(const Key('two_step_app')), findsNothing);
      expect(find.textContaining('Google or Apple'), findsOneWidget);
    });
  });

  group('edit a post', () {
    testWidgets('caption and who can watch', (tester) async {
      final server = FakeFliqServer()..feedAuthor = 'alice';
      await openApp(tester, server);
      await openMenu(tester);
      await _tap(tester, 'more_edit_post');
      await tester.enterText(
        find.byKey(const Key('edit_caption')),
        'A better caption',
      );
      await _tap(tester, 'edit_privacy');
      await tester.tap(find.text('Only me').last);
      await _settle(tester);
      await _tap(tester, 'edit_comments');
      await _tap(tester, 'edit_save');
      final sent = _body(server, 'PATCH', '/videos/v1');
      expect(sent['caption'], 'A better caption');
      expect(sent['privacy'], 'onlyMe');
      expect(sent['allowComments'], false);
      expect(find.text('Post updated'), findsOneWidget);
      expect(find.textContaining('A better caption'), findsOneWidget);
    });

    testWidgets("isn't offered on other people's videos", (tester) async {
      await openApp(tester, FakeFliqServer());
      await openMenu(tester);
      expect(find.byKey(const Key('more_edit_post')), findsNothing);
    });
  });

  group('picture-in-picture', () {
    testWidgets('ready while a video plays, and only the video shows', (
      tester,
    ) async {
      await openApp(tester, FakeFliqServer());
      expect(player.calls.any((c) => c.startsWith('play ')), isTrue);
      expect(ready.last['on'], true);
      expect(find.byKey(const Key('pip_video')), findsNothing);

      await window(tester, active: true);
      expect(find.byKey(const Key('pip_video')), findsOneWidget);
      await window(tester, active: false);
      expect(find.byKey(const Key('pip_video')), findsNothing);

      // A menu on top: leaving the app then just leaves.
      await openMenu(tester);
      expect(ready.last['on'], false);
      await tester.binding.handlePopRoute(); // the phone's Back button
      await _settle(tester);
      expect(ready.last['on'], true);
      await tester.pumpWidget(const SizedBox());
      expect(ready.last['on'], false);
    });

    testWidgets('can be switched off', (tester) async {
      await openApp(tester, FakeFliqServer());
      await Pip.instance.setEnabled(false);
      expect(ready.last['on'], false);
      await Pip.instance.setEnabled(true);
      expect(ready.last['on'], true);
    });
  });
}
