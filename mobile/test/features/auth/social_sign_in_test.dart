import 'package:fliq_mobile/core/auth/auth_repository.dart';
import 'package:fliq_mobile/core/auth/auth_state.dart';
import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/features/auth/login_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../../helpers/fake_server.dart';
import '../../helpers/in_memory_token_storage.dart';

/// A pretend Google/Apple sign-in page: remembers the address it was opened
/// with and answers like the website does.
class FakeSignInPage {
  final opened = <Uri>[];
  String Function(Uri start) answer = (start) =>
      'fliq://auth?code=code-${start.queryParameters['mobile']}';

  Future<String> open(String url) async {
    final uri = Uri.parse(url);
    opened.add(uri);
    return answer(uri);
  }
}

(AuthState, InMemoryTokenStorage) _auth(FakeSignInPage page) {
  final storage = InMemoryTokenStorage();
  final server = FakeFliqServer();
  return (
    AuthState(
      repository: AuthRepository(
        apiClient: ApiClient(
          baseUrl: 'http://test/api',
          tokenStorage: storage,
          client: server.client,
        ),
        tokenStorage: storage,
        openBrowser: page.open,
      ),
    ),
    storage,
  );
}

Widget _wrap(AuthState auth) => ChangeNotifierProvider<AuthState>.value(
  value: auth,
  child: const MaterialApp(home: LoginScreen()),
);

void main() {
  testWidgets('Google button signs in through the website', (tester) async {
    final page = FakeSignInPage();
    final (auth, storage) = _auth(page);
    await tester.pumpWidget(_wrap(auth));
    await tester.ensureVisible(find.byKey(const Key('signin_google')));
    await tester.tap(find.byKey(const Key('signin_google')));
    await tester.pumpAndSettle();

    expect(page.opened.single.path, '/api/auth/google');
    expect(page.opened.single.queryParameters['mobile'], hasLength(43));
    expect(auth.status, AuthStatus.authenticated);
    expect(auth.user?.username, 'alice');
    expect(await storage.readToken(), 'tok-1');
  });

  testWidgets('a code meant for another sign-in is refused', (tester) async {
    final page = FakeSignInPage()
      ..answer = (_) => 'fliq://auth?code=code-somebody-elses';
    final (auth, _) = _auth(page);
    await tester.pumpWidget(_wrap(auth));
    await tester.ensureVisible(find.byKey(const Key('signin_apple')));
    await tester.tap(find.byKey(const Key('signin_apple')));
    await tester.pumpAndSettle();

    expect(page.opened.single.path, '/api/auth/apple');
    expect(auth.status, isNot(AuthStatus.authenticated));
    expect(
      find.text('That sign-in expired. Please try again.'),
      findsOneWidget,
    );
  });

  testWidgets('shows a clear message when Google is not switched on', (
    tester,
  ) async {
    final page = FakeSignInPage()
      ..answer = (_) => 'fliq://auth?error=google_not_configured';
    final (auth, _) = _auth(page);
    await tester.pumpWidget(_wrap(auth));
    await tester.ensureVisible(find.byKey(const Key('signin_google')));
    await tester.tap(find.byKey(const Key('signin_google')));
    await tester.pumpAndSettle();
    expect(find.textContaining("isn't switched on yet"), findsOneWidget);
  });

  testWidgets('closing the sign-in page changes nothing', (tester) async {
    final page = FakeSignInPage()
      ..answer = (_) => throw Exception('PlatformException(CANCELED)');
    final (auth, _) = _auth(page);
    await tester.pumpWidget(_wrap(auth));
    await tester.ensureVisible(find.byKey(const Key('signin_google')));
    await tester.tap(find.byKey(const Key('signin_google')));
    await tester.pumpAndSettle();
    expect(auth.status, isNot(AuthStatus.authenticated));
    expect(auth.error, isNull);
  });
}
