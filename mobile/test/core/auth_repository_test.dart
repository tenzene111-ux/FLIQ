import 'package:fliq_mobile/core/auth/auth_repository.dart';
import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/core/networking/api_exception.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_server.dart';
import '../helpers/in_memory_token_storage.dart';

void main() {
  late FakeFliqServer server;
  late InMemoryTokenStorage storage;
  late AuthRepository repo;

  setUp(() {
    server = FakeFliqServer();
    storage = InMemoryTokenStorage();
    repo = AuthRepository(
      apiClient: ApiClient(
        baseUrl: 'http://test/api',
        tokenStorage: storage,
        client: server.client,
      ),
      tokenStorage: storage,
    );
  });

  test('login with email or username saves the session token', () async {
    final user = await repo.login(
      identifier: 'alice',
      password: 'Password123!',
    );
    expect(user.username, 'alice');
    expect(await storage.readToken(), 'tok-1');
  });

  test('wrong password throws the server message and saves nothing', () async {
    await expectLater(
      repo.login(identifier: 'alice', password: 'nope'),
      throwsA(
        isA<ApiException>().having(
          (e) => e.message,
          'message',
          contains('Invalid'),
        ),
      ),
    );
    expect(await storage.readToken(), isNull);
  });

  test('fetchCurrentUser skips the network when signed out', () async {
    expect(await repo.fetchCurrentUser(), isNull);
    expect(server.requests, isEmpty);
  });

  test('fetchCurrentUser returns the signed-in user', () async {
    await storage.saveToken('tok-1');
    expect((await repo.fetchCurrentUser())?.username, 'alice');
  });

  test('an expired session is cleared', () async {
    await storage.saveToken('expired');
    expect(await repo.fetchCurrentUser(), isNull);
    expect(await storage.readToken(), isNull);
  });

  test('logout clears the token', () async {
    await storage.saveToken('tok-1');
    await repo.logout();
    expect(await storage.readToken(), isNull);
  });
}
