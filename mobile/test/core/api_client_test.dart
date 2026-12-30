import 'dart:convert';

import 'package:fliq_mobile/core/networking/api_client.dart';
import 'package:fliq_mobile/core/networking/api_exception.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../helpers/in_memory_token_storage.dart';

void main() {
  group('ApiClient', () {
    test('identifies itself as the mobile app and sends JSON', () async {
      final client = MockClient((r) async {
        expect(r.headers['x-fliq-client'], 'mobile');
        expect(r.headers['Content-Type'], startsWith('application/json'));
        expect(jsonDecode(r.body), {'identifier': 'alice', 'password': 'x'});
        expect(r.headers.containsKey('Authorization'), isFalse);
        return http.Response(jsonEncode({'ok': true}), 200);
      });
      final api = ApiClient(
        baseUrl: 'http://test/api',
        tokenStorage: InMemoryTokenStorage(),
        client: client,
      );
      expect(
        (await api.post(
          '/auth/login',
          body: {'identifier': 'alice', 'password': 'x'},
        ))['ok'],
        isTrue,
      );
    });

    test('attaches the stored session token', () async {
      final client = MockClient((r) async {
        expect(r.url.toString(), 'http://test/api/videos/feed?tab=foryou');
        expect(r.headers['Authorization'], 'Bearer abc');
        return http.Response(jsonEncode({'videos': []}), 200);
      });
      final api = ApiClient(
        baseUrl: 'http://test/api',
        tokenStorage: InMemoryTokenStorage('abc'),
        client: client,
      );
      await api.get('/videos/feed', query: {'tab': 'foryou'});
    });

    test("error responses carry the server's message", () async {
      final client = MockClient(
        (_) async => http.Response(
          jsonEncode({'error': 'Invalid email/username or password'}),
          401,
        ),
      );
      final api = ApiClient(
        baseUrl: 'http://test',
        tokenStorage: InMemoryTokenStorage(),
        client: client,
      );
      await expectLater(
        api.post('/auth/login'),
        throwsA(
          isA<ApiException>().having(
            (e) => e.message,
            'message',
            'Invalid email/username or password',
          ),
        ),
      );
    });

    test('a rejected session calls onUnauthorized', () async {
      var called = false;
      final client = MockClient(
        (_) async => http.Response(jsonEncode({'error': 'Not signed in'}), 401),
      );
      final api = ApiClient(
        baseUrl: 'http://test',
        tokenStorage: InMemoryTokenStorage('old'),
        client: client,
      )..onUnauthorized = () => called = true;
      await expectLater(
        api.get('/notifications'),
        throwsA(isA<ApiException>()),
      );
      expect(called, isTrue);
    });

    test('no connection becomes a friendly error', () async {
      final client = MockClient(
        (_) async => throw http.ClientException('offline'),
      );
      final api = ApiClient(
        baseUrl: 'http://test',
        tokenStorage: InMemoryTokenStorage(),
        client: client,
      );
      await expectLater(
        api.get('/x'),
        throwsA(
          isA<ApiException>().having((e) => e.statusCode, 'statusCode', 0),
        ),
      );
    });
  });
}
