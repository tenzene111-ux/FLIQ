import 'dart:convert';

import 'package:crypto/crypto.dart';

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
  'user': userJson(
    id: author == 'alice' ? 'u1' : 'id-$author',
    username: author,
  ),
  'counts': {'likes': likes, 'comments': 2, 'shares': 1, 'views': 1200},
  'viewer': {'isLiked': liked, 'isFollowingAuthor': false},
  'sound': {'title': 'Original sound', 'artist': author},
};

/// A tiny stand-in for the FLIQ server's /api routes, recording every request.
class FakeFliqServer {
  final requests = <http.Request>[];
  int unreadNotifications = 2;

  /// Caption and place on the feed's videos (null = defaults).
  String? feedCaption;
  String? feedLocation;

  /// Replies under a comment id, for "View replies".
  Map<String, List<Map<String, dynamic>>> replies = {};

  /// FLIQ FUTURE capsules on the server, and whether Activity shows one
  /// that just opened.
  final capsules = <Map<String, dynamic>>[];
  bool capsuleNotification = false;
  bool realtimeEnabled = false;
  bool creatorJoined = false;

  /// Family Pairing: this account's parent, and the teens it looks after.
  Map<String, dynamic> family = {'parent': null, 'teens': []};

  /// The LIVE goal, top gifters and Fan Club in the room's regular update,
  /// the gift ranking, and Bob's Fan Club page.
  Map<String, dynamic> liveExtras = {};
  Map<String, dynamic> giftRanking = {'top': [], 'me': {}};
  Map<String, dynamic>? fanClubPage;

  /// What the host set for their LIVE, and who helps them.
  Map<String, dynamic> liveSettings = {
    'commentsOn': true,
    'giftsEnabled': true,
    'guestsEnabled': true,
    'slowModeSeconds': 0,
    'blockedKeywords': <String>[],
  };
  final liveModerators = <String>[];

  /// Chat, joins and gifts in a LIVE, and what its host received.
  final liveEvents = <Map<String, dynamic>>[];
  Map<String, dynamic> liveGiftSummary = {
    'coins': 0,
    'diamonds': 0,
    'giftCount': 0,
    'topGifters': [],
    'gifts': [],
  };
  final chat = <Map<String, dynamic>>[
    {
      'id': 'm1',
      'conversationId': 'conv1',
      'type': 'text',
      'text': 'Hey Alice!',
      'isDeleted': false,
      'createdAt': '2026-12-12T10:00:00Z',
      'sender': userJson(id: 'id-bob', username: 'bob'),
    },
  ];
  String? validToken = 'tok-1';

  /// Extra signed-in accounts: session token -> user.
  final otherAccounts = <String, Map<String, dynamic>>{};

  /// Who posted the feed's videos (alice = the signed-in person).
  String feedAuthor = 'bob';

  /// Comments every video returns.
  List<Map<String, dynamic>> comments = [];

  /// A poll added to every feed video (null = none).
  Map<String, dynamic>? poll;

  /// Playlists on alice's profile: id -> {name, videos in order}.
  final playlists = <String, ({String name, List<String> videos})>{};

  /// Ids of alice's posts waiting to go out -> their time.
  final scheduledPosts = <String, String>{};

  /// 2-step verification (GET /auth/two-step).
  Map<String, dynamic> twoStep = {
    'on': false,
    'methods': <String>[],
    'backupCodesLeft': 0,
    'hasPassword': true,
    'emailAvailable': true,
    'email': 'a***@example.com',
  };

  /// Favorite folders: id -> {name, videos}.
  final folders = <String, ({String name, Set<String> videos})>{};

  /// Account settings (GET/PATCH /settings).
  Map<String, dynamic> settings = {'commentFilters': '[]'};

  /// Chat details for conv1 (GET /conversations/conv1).
  Map<String, dynamic> chatDetails = {
    'id': 'conv1',
    'isGroup': false,
    'online': false,
    'lastSeenAt': null,
    'myMuted': false,
    'isRequest': false,
  };

  /// Whether the other person is typing in conv1.
  bool otherTyping = false;

  /// More chats in the list (archived ones show only in Archived).
  final extraChats = <Map<String, dynamic>>[];

  /// Bodies of POST /conversations/group.
  final groupsCreated = <Map<String, dynamic>>[];

  /// The current call (calls/c1), its status changed by answer/decline/end.
  Map<String, dynamic> call = {
    'id': 'c1',
    'conversationId': 'conv1',
    'callerId': 'id-bob',
    'type': 'voice',
    'status': 'ringing',
  };

  /// Scheduled messages in conv1.
  final scheduled = <Map<String, dynamic>>[];

  /// Channels GET /channels returns.
  final channels = <Map<String, dynamic>>[];

  /// FLIQ VOICE BRIDGE: my and the other person's choices for call c1, the
  /// subtitles said so far, and what a translation request answers.
  Map<String, dynamic>? voiceMine;
  Map<String, dynamic>? voiceTheirs;
  final voiceCaptions = <Map<String, dynamic>>[];
  int voiceFreeCallsLeft = 3;

  /// Message id -> what "translate" answers (else a stock reply).
  final voiceTranslations = <String, String>{};

  /// When set, turning subtitles on answers this error (402 / 503).
  int? voiceSubtitlesError;
  Map<String, dynamic> voicePrefs = {
    'speak': 'en',
    'hear': 'en',
    'audio': false,
    'voice': 'nova',
  };

  late final client = MockClient((r) async {
    requests.add(r);
    if (r.url.host == 'r2.test') return http.Response('', 200);
    final path = r.url.path.replaceFirst('/api', '');
    final bearer = r.headers['Authorization']?.replaceFirst('Bearer ', '');
    final authed = bearer == validToken || otherAccounts.containsKey(bearer);
    http.Response json(Object body, [int status = 200]) => http.Response.bytes(
      utf8.encode(jsonEncode(body)),
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

    if (path == '/auth/login') {
      final body = jsonDecode(r.body) as Map;
      if (body['password'] != 'Password123!')
        return json({'error': 'Invalid email/username or password'}, 401);
      if (twoStep['on'] == true) {
        return json({
          'twoStep': {
            'ticket': 'ticket-1',
            'methods': twoStep['methods'],
            'email': 'a***@example.com',
          },
        });
      }
      return json({
        'user': userJson(),
        if (r.headers['x-fliq-client'] == 'mobile') 'token': validToken,
      });
    }
    if (path == '/auth/two-step/login') {
      final body = jsonDecode(r.body) as Map;
      if (body['ticket'] != 'ticket-1') return json({'error': 'Expired'}, 410);
      if (body['code'] == null) return json({'sent': true, 'devCode': null});
      if (body['code'] != '123456')
        return json({'error': 'That code is wrong or has run out'}, 400);
      return json({'user': userJson(), 'token': validToken});
    }
    if (path == '/auth/mobile-exchange') {
      // The fake sign-in page answers fliq://auth?code=code-<challenge>.
      final body = jsonDecode(r.body) as Map;
      final challenge = base64Url
          .encode(sha256.convert(utf8.encode(body['verifier'] as String)).bytes)
          .replaceAll('=', '');
      if (body['code'] != 'code-$challenge')
        return json({'error': 'That sign-in expired. Please try again.'}, 400);
      return json({'user': userJson(), 'token': validToken, 'isNew': false});
    }
    if (path == '/auth/me')
      return authed
          ? json({'user': otherAccounts[bearer] ?? userJson()})
          : json({'user': null});
    if (!authed) return json({'error': 'Not signed in'}, 401);
    if (path == '/family' || path.startsWith('/family/')) {
      final body = r.body.isEmpty ? const {} : jsonDecode(r.body) as Map;
      final parent = family['parent'] as Map?;
      switch (path) {
        case '/family/code':
          return json({'code': 'ABCD2345'});
        case '/family/code/ABCD2345':
          return json({'parent': userJson(id: 'id-mum', username: 'mum')});
        case '/family/join':
          family = {
            'parent': {
              'user': userJson(id: 'id-mum', username: 'mum'),
              'rules': <String, dynamic>{},
              'days': [],
            },
            'teens': [],
          };
        case '/family/usage':
          final days = parent!['days'] as List;
          final day = days.where((d) => d['day'] == body['day']).firstOrNull;
          if (day == null) {
            days.insert(0, {'day': body['day'], 'seconds': body['seconds']});
          } else {
            day['seconds'] += body['seconds'];
          }
        case '/family/ask':
          return json({'asked': true});
        case '/family/leave':
          (parent!['rules'] as Map)['endsAt'] = r.method == 'DELETE'
              ? null
              : DateTime.now().add(const Duration(hours: 48)).toIso8601String();
        case _ when path.startsWith('/family/code/'):
          return json({'error': 'That code is wrong or has run out'}, 404);
        case _ when path.startsWith('/family/teens/'):
          final teens = family['teens'] as List;
          if (r.method == 'DELETE') {
            teens.clear();
            return json(family);
          }
          final rules = (teens.first as Map)['rules'] as Map;
          if (r.method == 'PATCH') rules.addAll(body);
          return json({'rules': rules});
      }
      return json(family);
    }
    if (path.startsWith('/auth/two-step')) {
      final body = r.body.isEmpty ? const {} : jsonDecode(r.body) as Map;
      if (body.containsKey('password') && body['password'] != 'Password123!')
        return json({'error': 'Password is incorrect'}, 400);
      final methods = twoStep['methods'] as List;
      switch (path.split('/').last) {
        case 'setup':
          return json(
            body['method'] == 'app'
                ? {'secret': 'ABCDEFGH', 'link': 'otpauth://totp/FLIQ:alice'}
                : {'devCode': null},
          );
        case 'enable':
          if (body['code'] != '123456')
            return json({'error': 'That code is wrong or has run out'}, 400);
          final first = twoStep['on'] != true;
          twoStep = {
            ...twoStep,
            'on': true,
            'methods': [...methods, body['method']],
            'backupCodesLeft': 8,
          };
          return json({
            'backupCodes': first ? ['aaaa-bbbb', 'cccc-dddd'] : null,
          });
        case 'disable':
          final left = [...methods]..remove(body['method']);
          twoStep = {...twoStep, 'on': left.isNotEmpty, 'methods': left};
      }
      return json(twoStep);
    }
    final edited = RegExp(r'^/videos/(v\d+)$').firstMatch(path);
    if (edited != null && r.method == 'PATCH') {
      return json({
        'video': {
          ...videoJson(edited.group(1)!, author: feedAuthor),
          ...jsonDecode(r.body) as Map<String, dynamic>,
        },
      });
    }
    if (path == '/videos/feed') {
      final offset = int.parse(r.url.queryParameters['offset'] ?? '0');
      if (offset > 0 || r.url.queryParameters['tab'] == 'friends') {
        return json({'videos': [], 'nextOffset': null, 'empty': true});
      }
      return json({
        'videos': [
          for (final id in ['v1', 'v2', 'v3'])
            {
              ...videoJson(id, author: feedAuthor),
              'poll': ?poll,
              'caption': ?feedCaption,
              'location': ?feedLocation,
            },
        ],
        'nextOffset': 3,
      });
    }
    final oneVideo = RegExp(r'^/videos/(v\d+)$').firstMatch(path);
    if (oneVideo != null && r.method == 'GET') {
      return json({'video': videoJson(oneVideo.group(1)!)});
    }
    if (RegExp(r'^/comments/\w+/like$').hasMatch(path))
      return json({'liked': r.method == 'POST'});
    if (RegExp(r'^/comments/\w+/pin$').hasMatch(path))
      return json({'pinned': true});
    final pollVote = RegExp(r'^/videos/(v\d+)/poll$').firstMatch(path);
    if (pollVote != null && poll != null) {
      final option = (jsonDecode(r.body) as Map)['option'] as int;
      final counts = [...(poll!['counts'] as List).cast<int>()];
      counts[option] += 1;
      poll = {...poll!, 'counts': counts, 'myVote': option};
      return json({'counts': counts, 'myVote': option});
    }
    if (path == '/collections' && r.method == 'GET') {
      return json({
        'collections': [
          for (final e in folders.entries)
            {'id': e.key, 'name': e.value.name, 'count': e.value.videos.length},
        ],
      });
    }
    if (path == '/collections' && r.method == 'POST') {
      final name = (jsonDecode(r.body) as Map)['name'] as String;
      final id = 'f${folders.length + 1}';
      folders[id] = (name: name, videos: <String>{});
      return json({
        'collection': {'id': id, 'name': name, 'count': 0},
      }, 201);
    }
    final folderItems = RegExp(r'^/collections/(\w+)/items$').firstMatch(path);
    if (folderItems != null) {
      final f = folders[folderItems.group(1)]!;
      final videoId = (jsonDecode(r.body) as Map)['videoId'] as String;
      r.method == 'POST' ? f.videos.add(videoId) : f.videos.remove(videoId);
      return json({'ok': true});
    }
    final folder = RegExp(r'^/collections/(\w+)$').firstMatch(path);
    if (folder != null) {
      if (r.method == 'DELETE') {
        folders.remove(folder.group(1));
        return json({'ok': true});
      }
      final f = folders[folder.group(1)]!;
      return json({
        'collection': {'id': folder.group(1), 'name': f.name},
        'videos': [for (final v in f.videos) videoJson(v)],
      });
    }
    final inFolders = RegExp(r'^/videos/(v\d+)/collections$').firstMatch(path);
    if (inFolders != null) {
      return json({
        'collectionIds': [
          for (final e in folders.entries)
            if (e.value.videos.contains(inFolders.group(1))) e.key,
        ],
      });
    }
    if (path == '/settings') {
      if (r.method == 'PATCH') {
        final patch = (jsonDecode(r.body) as Map).cast<String, dynamic>();
        settings = {
          ...settings,
          for (final e in patch.entries)
            e.key: e.value is List ? jsonEncode(e.value) : e.value,
        };
      }
      return json({'settings': settings});
    }
    if (path == '/users/suggested') {
      return json({
        'users': [
          {...userJson(id: 'id-carol', username: 'carol'), 'followerCount': 42},
        ],
      });
    }
    if (path == '/messages/share') {
      final to = (jsonDecode(r.body) as Map)['toUsernames'] as List;
      return json({'sentCount': to.length});
    }
    if (RegExp(r'^/videos/\w+/(like|view|share)$').hasMatch(path))
      return json({'ok': true});
    Map<String, dynamic> playlistJson(String id) => {
      'id': id,
      'name': playlists[id]!.name,
      'videoCount': playlists[id]!.videos.length,
      'coverUrl': null,
    };
    if (path.startsWith('/playlists')) {
      final body = r.body.isEmpty ? const {} : jsonDecode(r.body) as Map;
      final videos = (body['videoIds'] as List?)?.cast<String>();
      if (path.startsWith('/playlists/u/')) {
        return json({
          'playlists': [for (final id in playlists.keys) playlistJson(id)],
        });
      }
      if (path.startsWith('/playlists/video/')) {
        final video = path.split('/').last;
        for (final p in playlists.values) {
          p.videos.remove(video);
        }
        playlists[body['playlistId']]?.videos.add(video);
        return json({'ok': true});
      }
      if (path == '/playlists') {
        final id = 'pl${playlists.length + 1}';
        playlists[id] = (name: body['name'] as String, videos: [...?videos]);
        return json({'playlist': playlistJson(id)}, 201);
      }
      final id = path.split('/').last;
      final p = playlists[id];
      if (p == null) return json({'error': 'Not found'}, 404);
      if (r.method == 'DELETE') {
        playlists.remove(id);
        return json({'ok': true});
      }
      if (r.method == 'PATCH') {
        playlists[id] = (
          name: (body['name'] as String?) ?? p.name,
          videos: videos ?? p.videos,
        );
      }
      return json({
        'playlist': {
          ...playlistJson(id),
          'user': userJson(),
          'isOwn': feedAuthor == 'alice',
        },
        'videos': [
          for (final v in playlists[id]!.videos) videoJson(v, author: 'alice'),
        ],
      });
    }
    if (path == '/scheduled-posts') {
      return json({
        'videos': [
          for (final e in scheduledPosts.entries)
            {
              ...videoJson(e.key, author: 'alice'),
              'status': 'scheduled',
              'scheduledFor': e.value,
            },
        ],
      });
    }
    if (path.startsWith('/scheduled-posts/')) {
      final id = path.split('/')[2];
      if (r.method == 'POST') {
        scheduledPosts.remove(id);
      } else {
        scheduledPosts[id] =
            (jsonDecode(r.body) as Map)['scheduledFor'] as String;
      }
      return json({'ok': true});
    }
    if (RegExp(r'^/videos/\w+$').hasMatch(path) && r.method == 'DELETE') {
      scheduledPosts.remove(path.split('/').last);
      return json({'ok': true});
    }
    if (RegExp(r'^/videos/\w+/pin$').hasMatch(path)) {
      return json({'isPinned': true});
    }
    if (path == '/uploads/direct' &&
        (jsonDecode(r.body) as Map)['kind'] == 'comment') {
      return json({
        'uploadUrl': 'https://r2.test/put/comment',
        'publicUrl': 'https://media.test/comments/u1/1.jpg',
      });
    }
    if (RegExp(r'^/videos/\w+/comments$').hasMatch(path)) {
      if (r.method == 'POST') {
        final body = jsonDecode(r.body) as Map;
        return json({
          'comment': {
            'id': body['parentId'] == null ? 'c9' : 'r9',
            'text': body['text'],
            'parentId': body['parentId'],
            'photoUrl': body['photoUrl'],
            'sticker': body['sticker'],
            'user': userJson(),
            'createdAt': DateTime.now().toIso8601String(),
            'likeCount': 0,
          },
        });
      }
      final parent = r.url.queryParameters['parentId'];
      if (parent != null) return json({'comments': replies[parent] ?? []});
      return json({'comments': comments});
    }
    if (RegExp(r'^/comments/\w+$').hasMatch(path) && r.method == 'DELETE') {
      return json({'ok': true});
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
    if (RegExp(r'^/users/\w+/videos$').hasMatch(path)) {
      final tab = r.url.queryParameters['tab'] ?? 'videos';
      return json({
        'videos': tab == 'videos'
            ? [videoJson('p1'), videoJson('p2')]
            : tab == 'saved'
            ? [videoJson('s1')]
            : [],
      });
    }
    if (path == '/discover') {
      return json({
        'hashtags': [
          {
            'tag': 'fliq',
            'viewCount': 22000000,
            'videoCount': 4,
            'thumbnails': [],
          },
        ],
        'creators': [
          {...userJson(id: 'id-bob', username: 'bob'), 'followerCount': 645},
        ],
        'categories': [
          {'slug': 'music', 'label': 'Music', 'color': '#f43f5e'},
        ],
        'sounds': [],
      });
    }
    if (path == '/search') {
      final q = r.url.queryParameters['q'] ?? '';
      return json({
        'users': q.contains('bob')
            ? [
                {
                  ...userJson(id: 'id-bob', username: 'bob'),
                  'followerCount': 10,
                },
              ]
            : [],
        'videos': q.contains('bob') ? [videoJson('v1')] : [],
        'photos': [],
        'hashtags': [],
        'sounds': q.contains('song')
            ? [
                {
                  'id': 's9',
                  'title': 'Summer song',
                  'artist': 'Bob',
                  'coverUrl': '',
                  'audioUrl': '',
                  'duration': 30,
                  'isOriginal': false,
                  'videoCount': 12,
                },
              ]
            : [],
        'live': [],
      });
    }
    if (RegExp(r'^/videos/\w+/original-sound$').hasMatch(path)) {
      return json({'soundId': 'orig-1'});
    }
    if (path == '/locations')
      return json({
        'videos': [videoJson('loc1')],
      });
    if (RegExp(r'^/hashtags/\w+$').hasMatch(path))
      return json({
        'hashtag': {'tag': 'fliq'},
        'videos': [videoJson('h1')],
      });
    if (RegExp(r'^/videos/\w+/(save|repost)$').hasMatch(path))
      return json({'ok': true});
    if (RegExp(r'^/users/\w+/follow$').hasMatch(path))
      return json({'status': r.method == 'POST' ? 'accepted' : 'none'});
    if (path == '/push/devices') return json({'ok': true});
    if (path == '/unread-counts')
      return json({'notifications': unreadNotifications, 'messages': 1});
    if (path == '/realtime/session')
      return json(
        realtimeEnabled
            ? {
                'enabled': true,
                'url': 'https://x.supabase.co',
                'key': 'pk',
                'topic': 'user:abc',
              }
            : {'enabled': false},
      );
    if (path == '/conversations') {
      final tab = r.url.queryParameters['tab'];
      if (tab == 'requests') return json({'conversations': []});
      if (tab == 'archived') {
        return json({
          'conversations': [
            for (final c in extraChats)
              if (c['archived'] == true) c,
          ],
        });
      }
      return json({
        'conversations': [
          {
            'id': 'conv1',
            'isGroup': false,
            'user': userJson(id: 'id-bob', username: 'bob'),
            'online': false,
            'lastMessage': {
              'text': chat.last['text'],
              'type': 'text',
              'createdAt': chat.last['createdAt'],
              'senderId': (chat.last['sender'] as Map)['id'],
            },
            'unreadCount': 1,
            'pinned': chatDetails['pinned'] ?? false,
          },
          for (final c in extraChats)
            if (c['archived'] != true) c,
        ],
      });
    }
    if (path == '/conversations/conv1/pin') {
      chatDetails['pinned'] = (jsonDecode(r.body) as Map)['pinned'];
      return json({'pinned': chatDetails['pinned']});
    }
    if (path.endsWith('/archive')) {
      final id = path.split('/')[2];
      final archived = (jsonDecode(r.body) as Map)['archived'];
      for (final c in extraChats) {
        if (c['id'] == id) c['archived'] = archived;
      }
      return json({'archived': archived});
    }
    if (path == '/conversations/conv1/pinned-message') {
      final id = (jsonDecode(r.body) as Map)['messageId'];
      chatDetails['pinnedMessage'] = id == null
          ? null
          : chat.firstWhere((m) => m['id'] == id);
      return json({'pinnedMessageId': id});
    }
    if (path == '/conversations/conv1/calls') {
      call = {
        'id': 'c1',
        'conversationId': 'conv1',
        'callerId': 'u1',
        'type': (jsonDecode(r.body) as Map)['type'],
        'status': 'ringing',
      };
      return json({'call': call, 'pass': _pass}, 201);
    }
    if (path == '/voice' && r.method == 'GET') {
      return json({
        'languages': [
          {'code': 'en', 'name': 'English'},
          {'code': 'es', 'name': 'Spanish'},
          {'code': 'ne', 'name': 'Nepali'},
        ],
        'voices': ['nova', 'alloy'],
        'settings': voicePrefs,
        'aiOn': true,
        'freeCallsPerDay': 3,
        'freeMessagesPerDay': 3,
        'coinPrice': 1,
        'maxMinutesPerCall': 30,
        'freeCallsLeft': voiceFreeCallsLeft,
        'freeMessagesLeft': 2,
      });
    }
    if (path == '/voice' && r.method == 'PATCH') {
      voicePrefs = {...voicePrefs, ...(jsonDecode(r.body) as Map).cast()};
      return json({'settings': voicePrefs});
    }
    if (path == '/voice/calls/c1') {
      if (r.method == 'PATCH') {
        final b = (jsonDecode(r.body) as Map).cast<String, dynamic>();
        if (b['subtitles'] == true && voiceSubtitlesError != null) {
          return json({
            'error': voiceSubtitlesError == 402
                ? "You've used your 3 free translated calls today. Each one now costs 1 coin."
                : "Translation isn't available right now. Try again later.",
          }, voiceSubtitlesError!);
        }
        voiceMine = {
          'shareVoice': false,
          'subtitles': false,
          'audio': false,
          'speak': voicePrefs['speak'],
          'hear': voicePrefs['hear'],
          ...?voiceMine,
          ...b,
        };
        if (b['subtitles'] == true) voiceFreeCallsLeft--;
      }
      return json({
        'callId': 'c1',
        'status': 'active',
        'aiOn': true,
        'settings': voicePrefs,
        'mine': voiceMine,
        'theirs': voiceTheirs,
        'freeCallsLeft': voiceFreeCallsLeft,
      });
    }
    if (path == '/voice/calls/c1/captions') {
      return json({'captions': voiceCaptions});
    }
    if (path == '/voice/calls/c1/speech') {
      return json({'caption': null});
    }
    if (path.startsWith('/voice/captions/') && path.endsWith('/audio')) {
      return json({
        'audio': base64Encode(utf8.encode('ID3 fake')),
        'format': 'mp3',
        'label': 'AI voice · translated from Spanish',
      });
    }
    if (path.startsWith('/voice/messages/') && path.endsWith('/translate')) {
      final id = path.split('/')[3];
      final m = chat.where((x) => x['id'] == id).firstOrNull;
      final voice = m?['type'] == 'audio';
      return json({
        'translation': {
          'messageId': id,
          'lang': 'en',
          'fromLang': 'es',
          'transcript': voice ? 'hola, nos vemos mañana' : null,
          'text':
              voiceTranslations[id] ??
              (voice ? 'hi, see you tomorrow' : 'Hello Alice! (translated)'),
          'label': 'AI translation',
        },
        'freeMessagesLeft': 2,
      });
    }
    if (path == '/calls/c1') return json({'call': call});
    if (path == '/calls/c1/answer') {
      call = {...call, 'status': 'active'};
      return json({'call': call, 'pass': _pass});
    }
    if (path == '/calls/c1/decline') {
      call = {...call, 'status': 'declined'};
      return json({'call': call});
    }
    if (path == '/calls/c1/end') {
      call = {
        ...call,
        'status': call['status'] == 'ringing' ? 'missed' : 'ended',
      };
      return json({'call': call});
    }
    if (path == '/conversations/conv1/auto-delete') {
      chatDetails['autoDeleteSeconds'] = (jsonDecode(r.body) as Map)['seconds'];
      return json({'seconds': chatDetails['autoDeleteSeconds']});
    }
    if (path == '/conversations/conv1/scheduled') {
      if (r.method == 'POST') {
        final body = jsonDecode(r.body) as Map;
        final item = {
          'id': 's${scheduled.length + 1}',
          'text': body['text'],
          'sendAt': body['sendAt'],
        };
        scheduled.add(item);
        return json({'scheduled': item}, 201);
      }
      return json({'scheduled': scheduled});
    }
    if (path.startsWith('/scheduled/')) {
      scheduled.removeWhere((x) => x['id'] == path.split('/').last);
      return json({'ok': true});
    }
    if (path == '/conversations/channel')
      return json({'conversationId': 'chan1'}, 201);
    if (path == '/channels') return json({'channels': channels});
    if (path.startsWith('/channels/') && path.endsWith('/join'))
      return json({'conversationId': path.split('/')[2]});
    if (path == '/conversations/saved')
      return json({'conversationId': 'saved1'});
    if (path == '/conversations/group') {
      groupsCreated.add((jsonDecode(r.body) as Map).cast<String, dynamic>());
      return json({'conversationId': 'group1'}, 201);
    }
    if (path == '/messages/search') {
      final q = (r.url.queryParameters['q'] ?? '').toLowerCase();
      return json({
        'results': [
          for (final m in chat)
            if (((m['text'] as String?) ?? '').toLowerCase().contains(q))
              {
                'messageId': m['id'],
                'conversationId': 'conv1',
                'text': m['text'],
                'createdAt': m['createdAt'],
                'sender': m['sender'],
                'chatName': 'Bob',
              },
        ],
      });
    }
    if (path.startsWith('/messages/') && path.endsWith('/forward')) {
      final ids = (jsonDecode(r.body) as Map)['conversationIds'] as List;
      return json({'forwarded': ids.length});
    }
    if (path == '/conversations/with/bob')
      return json({'conversationId': 'conv1'});
    if (path == '/conversations/conv1/messages') {
      if (r.method == 'POST') {
        final m = {
          'id': 'm${chat.length + 1}',
          'conversationId': 'conv1',
          'type': (jsonDecode(r.body) as Map)['type'] ?? 'text',
          'text': (jsonDecode(r.body) as Map)['text'],
          'mediaUrl': (jsonDecode(r.body) as Map)['mediaUrl'],
          'replyToId': (jsonDecode(r.body) as Map)['replyToId'],
          'isDeleted': false,
          'createdAt': DateTime.now().toUtc().toIso8601String(),
          'sender': userJson(),
        };
        chat.add(m);
        return json({'message': m}, 201);
      }
      return json({'messages': chat});
    }
    if (path == '/conversations/conv1/read') return json({'ok': true});
    if (path == '/conversations/conv1' && r.method == 'GET')
      return json({'conversation': chatDetails});
    if (path == '/conversations/conv1/typing')
      return json({'typing': otherTyping, 'ok': true});
    if (path == '/conversations/conv1/mute') {
      chatDetails['myMuted'] = (jsonDecode(r.body) as Map)['muted'];
      return json({'muted': chatDetails['myMuted']});
    }
    if (path == '/conversations/conv1/accept') {
      chatDetails['isRequest'] = false;
      return json({'ok': true});
    }
    if (path.startsWith('/messages/')) {
      final parts = path.split('/');
      final m = chat.firstWhere((x) => x['id'] == parts[2]);
      if (parts.length == 4 && parts[3] == 'react') {
        final emoji = (jsonDecode(r.body) as Map)['emoji'];
        final list = [...(m['reactions'] as List? ?? const [])];
        final mine = list.indexWhere(
          (x) => (x as Map)['emoji'] == emoji && x['userId'] == 'u1',
        );
        if (mine >= 0) {
          list.removeAt(mine);
        } else {
          list.add({'emoji': emoji, 'userId': 'u1', 'user': userJson()});
        }
        m['reactions'] = list;
        return json({'message': m});
      }
      if (r.method == 'PATCH') {
        m['text'] = (jsonDecode(r.body) as Map)['text'];
        m['editedAt'] = DateTime.now().toUtc().toIso8601String();
        return json({'message': m});
      }
      if (r.method == 'DELETE') {
        m['isDeleted'] = true;
        m['text'] = null;
        return json({'ok': true});
      }
    }
    if (path == '/uploads/direct' &&
        (jsonDecode(r.body) as Map)['kind'] == 'capsule') {
      final type = (jsonDecode(r.body) as Map)['contentType'] as String;
      final n = hits('POST', '/uploads/direct').length;
      return json({
        'uploadUrl': 'https://r2.test/put/capsule',
        'publicUrl': 'https://media.test/capsules/u1/$n',
        'mediaType': type.startsWith('video')
            ? 'video'
            : type.startsWith('audio')
            ? 'audio'
            : 'image',
      });
    }
    Map<String, dynamic> capsuleItem(Map item, String id) => {
      'id': id,
      'kind': item['kind'],
      'text': item['text'],
      'url': item['url'],
      'addedBy': userJson(),
      'mine': true,
    };
    if (path == '/capsules' && r.method == 'POST') {
      final b = jsonDecode(r.body) as Map<String, dynamic>;
      final people = (b['people'] as List).cast<Map>();
      final items = (b['items'] as List).cast<Map>();
      final c = <String, dynamic>{
        'id': 'cap${capsules.length + 1}',
        'title': b['title'],
        'occasion': b['occasion'],
        'audience': b['audience'],
        'unlockAt': b['unlockAt'],
        'createdAt': DateTime.now().toUtc().toIso8601String(),
        'locked': true,
        'isMine': true,
        'myRole': 'owner',
        'canAdd': true,
        'itemCount': items.length,
        'items': [
          for (var i = 0; i < items.length; i++) capsuleItem(items[i], 'i$i'),
        ],
        'people': [
          for (final p in people)
            {
              'user': userJson(
                id: 'id-${p['username']}',
                username: p['username'],
              ),
              'role': p['role'],
            },
        ],
        'owner': userJson(),
      };
      capsules.add(c);
      return json({'capsule': c}, 201);
    }
    if (path == '/capsules') {
      final box = r.url.queryParameters['box'];
      final user = r.url.queryParameters['user'];
      return json({
        'capsules': [
          for (final c in capsules)
            if (switch (box) {
              'mine' => c['isMine'] == true,
              'shared' => c['myRole'] == 'contributor',
              'received' => c['isMine'] != true && c['myRole'] != 'contributor',
              _ =>
                c['audience'] == 'public' &&
                    (user == null || (c['owner'] as Map)['username'] == user),
            })
              c,
        ],
      });
    }
    if (path.startsWith('/capsules/')) {
      final parts = path.split('/');
      final id = parts[2];
      final c = capsules.where((c) => c['id'] == id).firstOrNull;
      if (c == null) return json({'error': 'Capsule not found'}, 404);
      final items = (c['items'] as List?) ?? [];
      if (parts.length == 4 && parts[3] == 'leave') {
        capsules.remove(c);
        return json({'ok': true});
      }
      if (parts.length >= 4 && parts[3] == 'items') {
        if (r.method == 'POST') {
          final item = jsonDecode(r.body) as Map;
          items.add(capsuleItem(item, 'i${items.length + 10}'));
        } else {
          items.removeWhere((i) => (i as Map)['id'] == parts[4]);
        }
        c['items'] = items;
        c['itemCount'] = items.length;
        return json({'capsule': c}, r.method == 'POST' ? 201 : 200);
      }
      if (r.method == 'PATCH') {
        final b = jsonDecode(r.body) as Map<String, dynamic>;
        if (b['unlockAt'] != null) c['unlockAt'] = b['unlockAt'];
        if (b['audience'] != null) c['audience'] = b['audience'];
        final people = ((c['people'] as List?) ?? []).cast<Map>().toList();
        for (final p in ((b['addPeople'] as List?) ?? []).cast<Map>()) {
          people.add({
            'user': userJson(
              id: 'id-${p['username']}',
              username: p['username'],
            ),
            'role': p['role'],
          });
        }
        final removed = ((b['removePeople'] as List?) ?? []).cast<String>();
        people.removeWhere(
          (p) => removed.contains((p['user'] as Map)['username']),
        );
        for (final s in ((b['setRoles'] as List?) ?? []).cast<Map>()) {
          for (final p in people) {
            if ((p['user'] as Map)['username'] == s['username']) {
              p['role'] = s['role'];
            }
          }
        }
        c['people'] = people;
        return json({'capsule': c});
      }
      if (r.method == 'DELETE') {
        capsules.remove(c);
        return json({'ok': true, 'cancelled': c['locked'] == true});
      }
      return json({'capsule': c});
    }
    if (path == '/uploads/direct' &&
        (jsonDecode(r.body) as Map)['kind'] == 'chat') {
      final type = (jsonDecode(r.body) as Map)['contentType'] as String;
      return json({
        'uploadUrl': 'https://r2.test/put/chat',
        'publicUrl': 'https://media.test/chat/1',
        'mediaType': type.startsWith('audio')
            ? 'audio'
            : type.startsWith('video')
            ? 'video'
            : 'image',
      });
    }

    if (path == '/notifications') {
      return json({
        'notifications': [
          if (capsuleNotification)
            {
              'id': 'n-cap',
              'type': 'capsule',
              'isRead': false,
              'createdAt': '2026-12-12T09:30:00Z',
              'commentText': 'For 2030',
              'actor': userJson(id: 'id-bob', username: 'bob'),
              'secondActor': null,
              'othersCount': 0,
              'video': null,
              'liveStream': null,
              'capsuleId': 'cap-open',
            },
          {
            'id': 'n1',
            'type': 'follow',
            'isRead': unreadNotifications == 0,
            'createdAt': '2026-12-12T09:00:00Z',
            'commentText': null,
            'actor': userJson(id: 'id-bob', username: 'bob'),
            'secondActor': null,
            'othersCount': 0,
            'video': null,
            'liveStream': null,
          },
        ],
      });
    }
    if (path == '/notifications/read-all') {
      unreadNotifications = 0;
      return json({'ok': true});
    }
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
    if (RegExp(r'^/live/\w+/stage$').hasMatch(path) && liveExtras.isNotEmpty) {
      return json({'status': 'live', 'hostUid': 1, ...liveExtras});
    }
    if (path == '/live' && r.method == 'POST') {
      final body = jsonDecode(r.body) as Map<String, dynamic>;
      return json({
        'stream': {
          ...body,
          'id': 'live9',
          'user': userJson(id: 'u1', username: 'alice'),
        },
      });
    }
    if (RegExp(r'^/live/\w+/rtc$').hasMatch(path)) {
      return json({
        'appId': 'app',
        'channel': 'live9',
        'uid': 1,
        'token': 't',
        'role': 'publisher',
        'hostUid': 1,
      });
    }
    if (RegExp(r'^/live/\w+/settings$').hasMatch(path)) {
      if (r.method == 'PATCH') {
        liveSettings = {
          ...liveSettings,
          ...(jsonDecode(r.body) as Map<String, dynamic>),
        };
      }
      return json({'settings': liveSettings});
    }
    if (RegExp(r'^/live/\w+/moderators').hasMatch(path)) {
      if (r.method == 'POST') {
        liveModerators.add((jsonDecode(r.body) as Map)['username'] as String);
      }
      return json({
        'moderators': [
          for (final m in liveModerators)
            {'user': userJson(id: 'id-$m', username: m)},
        ],
      });
    }
    if (RegExp(r'^/live/\w+/(pin|chat/.+)$').hasMatch(path)) {
      return json({'ok': true});
    }
    if (RegExp(r'^/live/\w+/end$').hasMatch(path)) {
      return json({
        'summary': {
          'durationSec': 3725,
          'peakViewerCount': 40,
          'totalViewers': 130,
          'uniqueViewers': 120,
          'chatCount': 64,
          'reactionCount': 900,
          'newFollowers': 7,
          'coinsEarned': 2500,
        },
      });
    }
    if (RegExp(r'^/live/\w+/ranking$').hasMatch(path)) {
      return json(giftRanking);
    }
    if (RegExp(r'^/live/\w+/goal$').hasMatch(path)) {
      return json({'goal': null});
    }
    if (path == '/fan-club/mine') {
      final page = fanClubPage;
      return json({
        'clubs': [
          if (page?['me'] != null)
            {
              'name': (page!['club'] as Map)['name'],
              'host': (page['club'] as Map)['host'],
              'me': page['me'],
            },
        ],
      });
    }
    if (path == '/fan-club') return json({'club': {}});
    if (path.startsWith('/fan-club/')) {
      return r.method == 'GET' ? json(fanClubPage!) : json({'ok': true});
    }
    if (path == '/gifts') {
      return json({
        'gifts': [
          {'id': 'g1', 'name': 'Rose', 'emoji': '🌹', 'coinCost': 10},
        ],
      });
    }
    if (RegExp(r'^/live/\w+/chat$').hasMatch(path) && r.method == 'GET') {
      final since = r.url.queryParameters['since'];
      final from = liveEvents.indexWhere((e) => e['id'] == since) + 1;
      return json({'events': liveEvents.sublist(from)});
    }
    if (RegExp(r'^/live/\w+/gifts$').hasMatch(path) && r.method == 'GET') {
      return json(liveGiftSummary);
    }
    if (RegExp(r'^/live/\w+/gifts$').hasMatch(path)) {
      return json({
        'transaction': {'id': 't1'},
      }, 201);
    }
    if (path == '/users/me' && r.method == 'DELETE') {
      validToken = null;
      return json({'ok': true});
    }
    if (path == '/wallet') {
      return json({
        'balance': 480,
        'diamonds': 50,
        'totalEarned': 50,
        'totalSpent': 20,
      });
    }
    if (path == '/wallet/transactions') {
      return json({
        'transactions': [
          {
            'id': 'tx1',
            'kind': 'gift',
            'direction': 'received',
            'otherUser': userJson(id: 'id-bob', username: 'bob'),
            'gift': {'name': 'Rose', 'emoji': '🌹'},
            'quantity': 1,
            'coinAmount': 100,
            'diamondAmount': 50,
            'liveStream': null,
            'createdAt': '2026-12-12T10:00:00Z',
          },
        ],
        'nextOffset': null,
      });
    }
    if (path == '/creator/monetization') {
      return json({
        'joined': creatorJoined,
        'eligibility': {
          'eligible': true,
          'checks': [
            {
              'id': 'followers',
              'label': '100+ followers',
              'have': 120,
              'need': 100,
              'met': true,
            },
          ],
        },
        'creatorSharePercent': 80,
        'earnings': {
          'cashableDiamonds': 50,
          'cashableCents': 5000,
          'last30DaysDiamonds': 50,
          'lifetimeDiamonds': 50,
          'lifetimeCents': 5000,
        },
        'payouts': {
          'available': true,
          'connected': false,
          'enabled': false,
          'minCents': 100000,
          'breakdown': {
            'grossCents': 5000,
            'bankFeeCents': 3500,
            'taxCents': 0,
            'netCents': 1500,
          },
          'history': [],
        },
      });
    }
    if (path == '/creator/monetization/join') {
      creatorJoined = true;
      return json({'ok': true});
    }
    if (path == '/analytics/overview') {
      final days = int.parse(r.url.queryParameters['range'] ?? '7');
      return json({
        'totals': {
          'views': 900,
          'watchTime': 0,
          'followers': 120,
          'likes': 77,
          'comments': 9,
          'shares': 3,
          'saves': 1,
        },
        'series': {
          'views': [
            for (var i = 0; i < days; i++)
              {'date': '2026-12-${(i % 28) + 1}', 'value': i},
          ],
          'followers': [
            {'date': '2026-12-01', 'value': 115},
            {'date': '2026-12-07', 'value': 120},
          ],
          'engagement': [],
          'retention': [],
        },
        'videos': [],
      });
    }
    return json({'error': 'Not found'}, 404);
  });

  Iterable<http.Request> hits(String method, Pattern path) =>
      requests.where((r) => r.method == method && r.url.path.contains(path));
}

const _pass = {'appId': 'app', 'channel': 'c1', 'uid': 7, 'token': 'tok'};
