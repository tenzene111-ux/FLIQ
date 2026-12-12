import 'dart:convert';

import 'package:fliq_mobile/core/auth/auth_repository.dart';
import 'package:fliq_mobile/core/auth/supabase_session.dart';
import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../helpers/fake_server.dart';
import '../helpers/in_memory_token_storage.dart';

final now = DateTime.utc(2026, 12, 12, 10);
int secs(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;

SupabaseSession session(
  String access, {
  Duration left = const Duration(hours: 1),
}) => SupabaseSession(
  accessToken: access,
  refreshToken: 'refresh-$access',
  expiresAt: secs(now.add(left)),
);

void main() {
  group('Supabase session', () {
    test('sends the Supabase access token while it is fresh', () async {
      final api = ApiClient(
        baseUrl: 'http://test/api',
        tokenStorage: InMemoryTokenStorage('fliq', session('sb1')),
        clock: () => now,
        client: MockClient((r) async {
          expect(r.headers['Authorization'], 'Bearer sb1');
          return http.Response('{}', 200);
        }),
      );
      await api.get('/auth/me');
    });

    test(
      'renews it once when it is about to run out, for parallel calls',
      () async {
        var refreshes = 0;
        final storage = InMemoryTokenStorage(
          'fliq',
          session('old', left: const Duration(seconds: 30)),
        );
        final api = ApiClient(
          baseUrl: 'http://test/api',
          tokenStorage: storage,
          clock: () => now,
          client: MockClient((r) async {
            if (r.url.path == '/api/auth/refresh') {
              refreshes++;
              expect(jsonDecode(r.body), {'refreshToken': 'refresh-old'});
              expect(r.headers.containsKey('Authorization'), isFalse);
              return http.Response(
                jsonEncode({'supabase': session('new').toJson()}),
                200,
              );
            }
            expect(r.headers['Authorization'], 'Bearer new');
            return http.Response('{}', 200);
          }),
        );
        await Future.wait([api.get('/a'), api.get('/b'), api.get('/c')]);
        expect(refreshes, 1);
        expect(storage.supabase?.accessToken, 'new');
      },
    );

    test('falls back to the FLIQ token when the refresh is refused', () async {
      final storage = InMemoryTokenStorage(
        'fliq',
        session('old', left: Duration.zero),
      );
      final api = ApiClient(
        baseUrl: 'http://test/api',
        tokenStorage: storage,
        clock: () => now,
        client: MockClient((r) async {
          if (r.url.path == '/api/auth/refresh')
            return http.Response(jsonEncode({'error': 'Session expired'}), 401);
          expect(r.headers['Authorization'], 'Bearer fliq');
          return http.Response('{}', 200);
        }),
      );
      await api.get('/auth/me');
      expect(storage.supabase, isNull);
    });

    test('sign-in keeps the Supabase session the server returns', () async {
      final storage = InMemoryTokenStorage();
      final api = ApiClient(
        baseUrl: 'http://test/api',
        tokenStorage: storage,
        clock: () => now,
        client: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'user': userJson(),
              'token': 'fliq',
              'supabase': session('sb').toJson(),
            }),
            200,
          ),
        ),
      );
      await AuthRepository(
        apiClient: api,
        tokenStorage: storage,
      ).login(identifier: 'alice', password: 'Password123!');
      expect(await storage.readToken(), 'fliq');
      expect(storage.supabase?.accessToken, 'sb');
      await AuthRepository(apiClient: api, tokenStorage: storage).logout();
      expect(storage.supabase, isNull);
    });
  });
}
