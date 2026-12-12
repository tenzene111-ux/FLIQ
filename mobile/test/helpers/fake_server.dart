import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Map<String, dynamic> userJson({String id = 'u1', String username = 'alice'}) =>
    {
      'id': id,
      'username': username,
      'displayName': username[0].toUpperCase() + username.substring(1),
      'email': '$username@example.com',
      'avatarUrl': null,
      'bio': 'Hello',
      'isVerified': false,
    };

Map<String, dynamic> videoJson(
  String id, {
  String author = 'bob',
  bool liked = false,
  int likes = 5,
}) => {
  'id': id,
  'caption': 'Caption $id',
  'postType': 'video',
  'videoUrl': '/videos/$id.mp4',
  'hlsUrl': null,
  'thumbnailUrl': '/thumbs/$id.jpg',
  'photos': [],
  'duration': 10,
  'allowComments': true,
  'user': userJson(id: 'id-$author', username: author),
  'counts': {'likes': likes, 'comments': 2, 'shares': 1, 'views': 1200},
  'viewer': {'isLiked': liked, 'isFollowingAuthor': false},
  'sound': {'title': 'Original sound', 'artist': author},
};

/// A tiny stand-in for the FLIQ server's /api routes, recording every request.
class FakeFliqServer {
  final requests = <http.Request>[];
  String? validToken = 'tok-1';

  late final client = MockClient((r) async {
    requests.add(r);
    final path = r.url.path.replaceFirst('/api', '');
    final authed = r.headers['Authorization'] == 'Bearer $validToken';
    http.Response json(Object body, [int status = 200]) =>
        http.Response(jsonEncode(body), status);

    if (path == '/auth/login') {
      final body = jsonDecode(r.body) as Map;
      if (body['password'] != 'Password123!')
        return json({'error': 'Invalid email/username or password'}, 401);
      return json({
        'user': userJson(),
        if (r.headers['x-fliq-client'] == 'mobile') 'token': validToken,
      });
    }
    if (path == '/auth/me')
      return authed ? json({'user': userJson()}) : json({'user': null});
    if (!authed) return json({'error': 'Not signed in'}, 401);
    if (path == '/videos/feed') {
      final offset = int.parse(r.url.queryParameters['offset'] ?? '0');
      if (offset > 0) return json({'videos': [], 'nextOffset': null});
      return json({
        'videos': [videoJson('v1'), videoJson('v2'), videoJson('v3')],
        'nextOffset': 3,
      });
    }
    if (RegExp(r'^/videos/\w+/(like|view|share)$').hasMatch(path))
      return json({'ok': true});
    if (RegExp(r'^/videos/\w+/comments$').hasMatch(path)) {
      if (r.method == 'POST') {
        return json({
          'comment': {
            'id': 'c9',
            'text': (jsonDecode(r.body) as Map)['text'],
            'user': userJson(),
            'createdAt': DateTime.now().toIso8601String(),
            'likeCount': 0,
          },
        });
      }
      return json({'comments': []});
    }
    final profile = RegExp(r'^/users/(\w+)$').firstMatch(path);
    if (profile != null) {
      final name = profile.group(1)!;
      return json({
        'user': {...userJson(username: name), 'isOwn': name == 'alice'},
        'stats': {'followers': 10, 'following': 3, 'likes': 99},
        'followStatus': 'none',
      });
    }
    if (RegExp(r'^/users/\w+/videos$').hasMatch(path))
      return json({
        'videos': [videoJson('p1'), videoJson('p2')],
      });
    if (RegExp(r'^/users/\w+/follow$').hasMatch(path))
      return json({'status': r.method == 'POST' ? 'accepted' : 'none'});
    if (path == '/live' && r.method == 'GET') {
      return json({
        'streams': [
          {
            'id': 'live1',
            'title': 'Morning chat',
            'category': 'Chat',
            'viewerCount': 1500,
            'giftsEnabled': true,
            'commentsOn': true,
            'videoProvider': 'agora',
            'user': userJson(id: 'id-bob', username: 'bob'),
          },
        ],
      });
    }
    if (path == '/gifts') {
      return json({
        'gifts': [
          {'id': 'g1', 'name': 'Rose', 'emoji': '🌹', 'coinCost': 10},
        ],
      });
    }
    if (RegExp(r'^/live/\w+/gifts$').hasMatch(path)) {
      return json({
        'transaction': {'id': 't1'},
      }, 201);
    }
    return json({'error': 'Not found'}, 404);
  });

  Iterable<http.Request> hits(String method, Pattern path) =>
      requests.where((r) => r.method == method && r.url.path.contains(path));
}
