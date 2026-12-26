import 'package:fliq_mobile/core/auth/auth_repository.dart';
import 'package:fliq_mobile/core/auth/auth_state.dart';
import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/features/auth/login_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../helpers/fake_server.dart';
import '../../helpers/in_memory_token_storage.dart';

AuthState _auth() {
  final storage = InMemoryTokenStorage();
  final server = FakeFliqServer();
  return AuthState(
    repository: AuthRepository(
      apiClient: ApiClient(
        baseUrl: 'http://test/api',
        tokenStorage: storage,
        client: server.client,
      ),
      tokenStorage: storage,
    ),
  );
}

Widget _wrap(AuthState auth) => ChangeNotifierProvider<AuthState>.value(
  value: auth,
  child: const MaterialApp(home: LoginScreen()),
);

void main() {
  testWidgets('shows validation errors when submitted empty', (tester) async {
    await tester.pumpWidget(_wrap(_auth()));
    await tester.tap(find.byKey(const Key('login_submit_button')));
    await tester.pump();
    expect(find.text('Enter your email or username'), findsOneWidget);
    expect(find.text('Enter your password'), findsOneWidget);
  });

  testWidgets("a wrong password shows the server's message", (tester) async {
    final auth = _auth();
    await tester.pumpWidget(_wrap(auth));
    await tester.enterText(find.byKey(const Key('login_email_field')), 'alice');
    await tester.enterText(
      find.byKey(const Key('login_password_field')),
      'wrong',
    );
    await tester.tap(find.byKey(const Key('login_submit_button')));
    await tester.pumpAndSettle();
    expect(find.text('Invalid email/username or password'), findsOneWidget);
    expect(auth.status, isNot(AuthStatus.authenticated));
  });

  testWidgets('a correct password signs in', (tester) async {
    final auth = _auth();
    await tester.pumpWidget(_wrap(auth));
    await tester.enterText(find.byKey(const Key('login_email_field')), 'alice');
    await tester.enterText(
      find.byKey(const Key('login_password_field')),
      'Password123!',
    );
    await tester.tap(find.byKey(const Key('login_submit_button')));
    await tester.pumpAndSettle();
    expect(auth.status, AuthStatus.authenticated);
    expect(auth.user?.username, 'alice');
  });
}
