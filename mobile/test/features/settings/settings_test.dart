import 'dart:convert';

import 'package:fliq_mobile/core/auth/auth_repository.dart';
import 'package:fliq_mobile/core/auth/auth_state.dart';
import 'package:fliq_mobile/core/data/fliq_api.dart';
import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/features/settings/edit_profile_screen.dart';
import 'package:fliq_mobile/features/settings/settings_pages.dart';
import 'package:fliq_mobile/features/sounds/sound_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

import '../../helpers/in_memory_token_storage.dart';

class _Server {
  final requests = <String>[];
  final bodies = <String, dynamic>{};
  Map<String, dynamic> settings = {
    'privateAccount': false,
    'allowComments': true,
    'allowMessagesFrom': 'everyone',
    'pushLikes': true,
  };

  late final client = MockClient((r) async {
    final key = '${r.method} ${r.url.path}';
    requests.add(key);
    if (r.body.isNotEmpty) {
      try {
        bodies[key] = jsonDecode(r.body);
      } catch (_) {}
    }
    Map<String, dynamic> me() => {
      'id': 'u1',
      'username': 'alice',
      'displayName': 'Alice',
      'bio': 'Hi',
      'website': '',
      'location': 'Thimphu',
      'gender': '',
      'genderVisible': false,
      'email': 'a@test.bt',
      'emailVerified': false,
    };
    switch (key) {
      case 'GET /api/auth/me':
        return http.Response(jsonEncode({'user': me()}), 200);
      case 'GET /api/auth/check-username':
        return http.Response(
          jsonEncode({
            'available': r.url.queryParameters['username'] != 'taken',
          }),
          200,
        );
      case 'PATCH /api/users/me':
        return http.Response(
          jsonEncode({
            'user': {...me(), ...(bodies[key] as Map)},
          }),
          200,
        );
      case 'GET /api/settings':
        return http.Response(jsonEncode({'settings': settings}), 200);
      case 'PATCH /api/settings':
        settings = {...settings, ...(bodies[key] as Map)};
        return http.Response(jsonEncode({'settings': settings}), 200);
      case 'GET /api/sounds/s1':
        return http.Response(
          jsonEncode({
            'sound': {
              'id': 's1',
              'title': 'Dragon Beat',
              'artist': 'Pema',
              'audioUrl': 'https://cdn.test/s1.mp3',
              'videoCount': 0,
            },
            'videos': [],
          }),
          200,
        );
    }
    return http.Response('{}', 200);
  });

  late final api = ApiClient(
    baseUrl: 'http://test/api',
    tokenStorage: InMemoryTokenStorage('tok'),
    client: client,
  );
}

Future<AuthState> _pump(
  WidgetTester tester,
  _Server server,
  Widget page,
) async {
  final auth = AuthState(
    repository: AuthRepository(
      apiClient: server.api,
      tokenStorage: InMemoryTokenStorage('tok'),
    ),
  );
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        Provider<FliqApi>.value(value: FliqApi(server.api)),
        ChangeNotifierProvider<AuthState>.value(value: auth),
      ],
      child: MaterialApp(home: page),
    ),
  );
  await tester.pumpAndSettle();
  return auth;
}

void main() {
  testWidgets('edit profile checks the username and saves', (tester) async {
    final server = _Server();
    final auth = await _pump(tester, server, const EditProfileScreen());
    expect(find.text('alice'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('edit_username')), 'taken');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(find.text('This username is taken'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('edit_username')), 'alice_bt');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(find.text('Username is available'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('edit_bio')), 'Kuzu zangpo');
    await tester.tap(find.byKey(const Key('edit_profile_save')));
    await tester.pumpAndSettle();

    final sent = server.bodies['PATCH /api/users/me'] as Map;
    expect(sent['username'], 'alice_bt');
    expect(sent['bio'], 'Kuzu zangpo');
    expect(auth.user?.username, 'alice_bt');
  });

  testWidgets('privacy switches save straight away', (tester) async {
    final server = _Server();
    await _pump(tester, server, const PrivacySettingsScreen());
    await tester.tap(find.byKey(const Key('setting_privateAccount')));
    await tester.pumpAndSettle();
    expect(server.bodies['PATCH /api/settings'], {'privateAccount': true});
    await tester.tap(find.text('Followers'));
    await tester.pumpAndSettle();
    expect(server.settings['allowMessagesFrom'], 'followers');
  });

  testWidgets('a sound page offers "Use this sound"', (tester) async {
    final server = _Server();
    await _pump(tester, server, const SoundScreen(soundId: 's1'));
    expect(find.text('Dragon Beat'), findsOneWidget);
    expect(find.text('No videos with this sound yet'), findsOneWidget);
    await tester.tap(find.byKey(const Key('use_this_sound')));
    await tester.pumpAndSettle();
    expect(
      find.text('Dragon Beat · Pema'),
      findsOneWidget,
    ); // camera's sound pill
  });
}
