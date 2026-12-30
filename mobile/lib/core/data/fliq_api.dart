import 'dart:convert';
import 'dart:math';

import '../models/caption.dart';
import '../models/capsule.dart';
import '../models/choice.dart';
import '../models/comment.dart';
import '../models/discover.dart';
import '../models/creator.dart';
import '../models/inbox.dart';
import '../models/live.dart';
import '../models/profile.dart';
import '../models/story.dart';
import '../models/video.dart';
import '../config/app_config.dart';
import '../../features/create/edit_draft.dart';
import '../networking/api_client.dart';
import '../networking/api_exception.dart';
import '../auth/fliq_user.dart';

typedef FeedTab = String; // 'foryou' | 'following' | 'friends'

class FeedPage {
  FeedPage(this.videos, this.nextOffset);
  final List<FliqVideo> videos;
  final int? nextOffset;
}

/// The FLIQ server endpoints the app's screens use. Same routes as the website.
class FliqApi {
  FliqApi(this.client);
  final ApiClient client;

  Future<FeedPage> feed(
    FeedTab tab, {
    int offset = 0,
    List<String> exclude = const [],
  }) async {
    final query = {'tab': tab, 'offset': '$offset'};
    // Tells the server what's already on screen so pages never repeat.
    if (tab == 'foryou' && exclude.isNotEmpty) {
      query['exclude'] = exclude
          .sublist(exclude.length > 200 ? exclude.length - 200 : 0)
          .join(',');
    }
    final data = await client.get('/videos/feed', query: query);
    final videos = ((data['videos'] as List?) ?? const [])
        .map((v) => FliqVideo.fromJson((v as Map).cast<String, dynamic>()))
        .toList();
    return FeedPage(videos, (data['nextOffset'] as num?)?.toInt());
  }

  /// Your favorites folders.
  Future<List<FavoriteFolder>> collections() async =>
      (((await client.get('/collections'))['collections'] as List?) ?? const [])
          .map(
            (c) => FavoriteFolder.fromJson((c as Map).cast<String, dynamic>()),
          )
          .toList();

  Future<FavoriteFolder> createCollection(String name) async =>
      FavoriteFolder.fromJson(
        ((await client.post('/collections', body: {'name': name}))['collection']
                as Map)
            .cast<String, dynamic>(),
      );

  Future<void> deleteCollection(String id) => client.delete('/collections/$id');

  Future<List<FliqVideo>> collectionVideos(String id) async =>
      (((await client.get('/collections/$id'))['videos'] as List?) ?? const [])
          .map((v) => FliqVideo.fromJson((v as Map).cast<String, dynamic>()))
          .toList();

  /// Which of your folders hold [videoId].
  Future<Set<String>> videoCollectionIds(String videoId) async => {
    for (final id
        in ((await client.get('/videos/$videoId/collections'))['collectionIds']
                as List?) ??
            const [])
      '$id',
  };

  Future<void> setInCollection(String id, String videoId, bool inside) => inside
      ? client.post('/collections/$id/items', body: {'videoId': videoId})
      : client.deleteWithBody('/collections/$id/items', {'videoId': videoId});

  /// Votes in a video's poll; returns the new counts and your vote.
  Future<(List<int>, int)> votePoll(String videoId, int option) async {
    final data = await client.post(
      '/videos/$videoId/poll',
      body: {'option': option},
    );
    return (
      [
        for (final c in (data['counts'] as List?) ?? const [])
          (c as num).toInt(),
      ],
      (data['myVote'] as num?)?.toInt() ?? option,
    );
  }

  /// One video, e.g. from a shared link.
  Future<FliqVideo> video(String id) async => FliqVideo.fromJson(
    ((await client.get('/videos/$id'))['video'] as Map).cast<String, dynamic>(),
  );

  // ---- FLIQ CHOICE: branching video stories ----

  /// The story [videoId] is part of (any clip in it works), or null when it
  /// isn't in one.
  Future<ChoiceStory?> choiceStory(String videoId) async {
    try {
      final data = await client.get('/videos/$videoId/choices');
      return ChoiceStory.fromJson(
        (data['story'] as Map).cast<String, dynamic>(),
      );
    } on ApiException catch (e) {
      if (e.statusCode == 404) return null;
      rethrow;
    }
  }

  /// Saves the story starting at [rootId] (an empty [choices] removes it).
  Future<ChoiceStory> saveChoiceStory(
    String rootId, {
    required List<StoryChoice> choices,
    required Iterable<StoryScene> scenes,
  }) async {
    final data = await client.put(
      '/videos/$rootId/choices',
      body: {
        'choices': [
          for (final c in choices)
            {'from': c.from, 'to': c.to, 'label': c.label},
        ],
        'scenes': [
          for (final s in scenes)
            if (!s.isEmpty) s.toJson(),
        ],
      },
    );
    return ChoiceStory.fromJson((data['story'] as Map).cast<String, dynamic>());
  }

  Future<void> deleteChoiceStory(String rootId) =>
      client.delete('/videos/$rootId/choices');

  /// Taps choice [choiceId]. Returns the clip to play next and how everyone
  /// picked at that point ({choice id: picks}).
  Future<({String next, Map<String, int> counts})> pickChoice(
    String storyVideoId,
    String choiceId,
  ) async {
    final data = await client.post(
      '/videos/$storyVideoId/choices/pick',
      body: {'choiceId': choiceId},
    );
    return (
      next: data['next'] as String,
      counts: {
        for (final c in (data['counts'] as List?) ?? const [])
          (c as Map)['id'] as String: (c['picks'] as num?)?.toInt() ?? 0,
      },
    );
  }

  /// Saves where the viewer is: start, restart, or end (at ending [videoId]).
  Future<StoryProgress?> storyProgress(
    String storyVideoId,
    String action, {
    String? videoId,
  }) async {
    final data = await client.post(
      '/videos/$storyVideoId/choices/progress',
      body: {'action': action, 'videoId': ?videoId},
    );
    return StoryProgress.fromJson(data['progress']);
  }

  Future<StoryAnalytics> storyAnalytics(String rootId) async =>
      StoryAnalytics.fromJson(
        ((await client.get('/videos/$rootId/choices/analytics'))['analytics']
                as Map)
            .cast<String, dynamic>(),
      );

  Future<void> setLiked(String videoId, bool liked) => liked
      ? client.post('/videos/$videoId/like')
      : client.delete('/videos/$videoId/like');

  /// Watch time teaches the For You feed what this person likes.
  Future<void> recordView(
    String videoId, {
    required double watchSeconds,
    required bool completed,
  }) => client.post(
    '/videos/$videoId/view',
    body: {'watchSeconds': watchSeconds, 'completed': completed},
  );

  /// Records a share; [target] is 'link' (copied) or 'external' (other apps).
  Future<void> recordShare(String videoId, {String target = 'external'}) =>
      client.post('/videos/$videoId/share', body: {'target': target});

  /// Sends a post into FLIQ chats with [usernames]; returns how many got it.
  Future<int> sendVideoToFriends(String videoId, List<String> usernames) async {
    final data = await client.post(
      '/messages/share',
      body: {'kind': 'video', 'id': videoId, 'toUsernames': usernames},
    );
    return (data['sentCount'] as num?)?.toInt() ?? 0;
  }

  Future<List<FliqComment>> comments(String videoId, {String? parentId}) async {
    final data = await client.get(
      '/videos/$videoId/comments',
      query: parentId == null ? null : {'parentId': parentId},
    );
    return ((data['comments'] as List?) ?? const [])
        .map((c) => FliqComment.fromJson((c as Map).cast<String, dynamic>()))
        .toList();
  }

  Future<FliqComment> addComment(
    String videoId,
    String text, {
    String? parentId,
    String? photoUrl,
    String? sticker,
  }) async {
    final data = await client.post(
      '/videos/$videoId/comments',
      body: {
        'text': text,
        'parentId': ?parentId,
        'photoUrl': ?photoUrl,
        'sticker': ?sticker,
      },
    );
    return FliqComment.fromJson(
      (data['comment'] as Map).cast<String, dynamic>(),
    );
  }

  /// Deletes your comment (or any comment on your own video).
  Future<void> deleteComment(String commentId) =>
      client.delete('/comments/$commentId');

  Future<void> setCommentLiked(String commentId, bool liked) => liked
      ? client.post('/comments/$commentId/like')
      : client.delete('/comments/$commentId/like');

  /// Pins (or unpins) a comment on your own video; returns whether it's pinned.
  Future<bool> toggleCommentPin(String commentId) async =>
      ((await client.post('/comments/$commentId/pin'))['pinned'] as bool?) ??
      false;

  /// People to follow (not followed yet).
  Future<List<SuggestedUser>> suggestedUsers() async =>
      (((await client.get('/users/suggested'))['users'] as List?) ?? const [])
          .map(
            (u) => SuggestedUser.fromJson((u as Map).cast<String, dynamic>()),
          )
          .toList();

  Future<FliqProfile> profile(String username) async =>
      FliqProfile.fromJson(await client.get('/users/$username'));

  /// A profile's posts. [tab] is videos, reposts, liked, saved or drafts
  /// (the last three only for your own profile).
  Future<List<FliqVideo>> profileVideos(
    String username, {
    String tab = 'videos',
  }) async {
    final data = await client.get(
      '/users/$username/videos',
      query: {'tab': tab},
    );
    return ((data['videos'] as List?) ?? const [])
        .map((v) => FliqVideo.fromJson((v as Map).cast<String, dynamic>()))
        .toList();
  }

  // ---- Account and settings (as on the website's Settings pages) ----

  /// The signed-in account with its private fields (email, interests…).
  Future<Map<String, dynamic>> me() async =>
      ((await client.get('/auth/me'))['user'] as Map?)
          ?.cast<String, dynamic>() ??
      {};

  /// Saves profile fields; returns the updated account.
  Future<Map<String, dynamic>> updateMe(Map<String, dynamic> fields) async =>
      ((await client.patch('/users/me', body: fields))['user'] as Map)
          .cast<String, dynamic>();

  /// Uploads a new profile photo; returns its address.
  Future<String> uploadAvatar(UploadFile file) async {
    final data = await client.postForm(
      '/upload/avatar',
      fields: const {},
      file: file,
    );
    return AppConfig.mediaUrl(data['url'] as String?) ?? '';
  }

  /// Whether a username is free: (available, reason).
  Future<(bool, String?)> checkUsername(String username) async {
    final data = await client.get(
      '/auth/check-username',
      query: {'username': username},
    );
    return (data['available'] == true, data['reason'] as String?);
  }

  Future<Map<String, dynamic>> settings() async =>
      ((await client.get('/settings'))['settings'] as Map?)
          ?.cast<String, dynamic>() ??
      {};

  Future<Map<String, dynamic>> updateSettings(
    Map<String, dynamic> patch,
  ) async =>
      ((await client.patch('/settings', body: patch))['settings'] as Map?)
          ?.cast<String, dynamic>() ??
      {};

  Future<void> changePassword(String current, String next) => client.post(
    '/auth/change-password',
    body: {'currentPassword': current, 'newPassword': next},
  );

  Future<void> sendVerificationEmail() =>
      client.post('/auth/send-verification');

  Future<List<FliqUser>> blockedUsers() async {
    final data = await client.get('/users/blocked');
    return ((data['users'] as List?) ?? const [])
        .map((u) => FliqUser.fromJson((u as Map).cast<String, dynamic>()))
        .toList();
  }

  Future<void> unblock(String username) =>
      client.delete('/users/$username/block');

  Future<void> block(String username) => client.post('/users/$username/block');

  /// Sends a report to the moderators. [targetType] is one of video, user,
  /// comment, message, live or live_comment.
  Future<void> report({
    required String targetType,
    required String targetId,
    required String reason,
    String? details,
  }) => client.post(
    '/reports',
    body: {
      'targetType': targetType,
      'targetId': targetId,
      'reason': reason,
      if (details != null && details.trim().isNotEmpty)
        'details': details.trim(),
    },
  );

  Future<List<FliqVideo>> watchHistory() async =>
      _videos(await client.get('/users/me/watch-history'));

  Future<void> reportProblem(String details) =>
      client.post('/support/report-problem', body: {'details': details});

  Future<void> deactivate() => client.post('/users/me/deactivate');

  Future<void> refreshFeed() => client.post('/feed/refresh');

  /// A sound's page: the sound, how many videos use it, and those videos.
  Future<(PickedSound, int, List<FliqVideo>)> sound(String id) async {
    final data = await client.get('/sounds/$id');
    final m = (data['sound'] as Map).cast<String, dynamic>();
    final sound = PickedSound.fromJson({
      ...m,
      'audioUrl': AppConfig.mediaUrl(m['audioUrl'] as String?) ?? '',
      'coverUrl': AppConfig.mediaUrl(m['coverUrl'] as String?),
    });
    final videos = ((data['videos'] as List?) ?? const [])
        .map((v) => FliqVideo.fromJson((v as Map).cast<String, dynamic>()))
        .toList();
    return (sound, (m['videoCount'] as num?)?.toInt() ?? videos.length, videos);
  }

  // ---- Stories ----

  Future<List<StoryGroup>> storyFeed() async {
    final data = await client.get('/stories/feed');
    return ((data['groups'] as List?) ?? const [])
        .map((g) => StoryGroup.fromJson((g as Map).cast<String, dynamic>()))
        .toList();
  }

  Future<void> viewStory(String id) => client.post('/stories/$id/view');

  /// Uploads a picture or short video and posts it as a story (24 hours).
  /// It goes straight to Cloudflare R2 when the server has it, otherwise
  /// through the website.
  Future<void> postStory(
    UploadFile file, {
    String? text,
    void Function(double fraction)? onProgress,
  }) async {
    final isVideo = file.contentType.startsWith('video/');
    String? url;
    try {
      final slot = await client.post(
        '/uploads/direct',
        body: {'kind': 'story', 'contentType': file.contentType},
      );
      final status = await client.putToUrl(
        slot['uploadUrl'] as String,
        file,
        onProgress: onProgress,
      );
      if (status < 200 || status >= 300) {
        throw ApiException(
          status,
          "The story upload didn't go through. Try again.",
        );
      }
      url = slot['publicUrl'] as String;
    } on ApiException catch (e) {
      // 404: direct uploads are off; 422: an older server without stories.
      if (e.statusCode != 404 && e.statusCode != 422) rethrow;
    }
    url ??=
        (await client.postForm(
              '/upload/media',
              fields: const {},
              file: file,
              onProgress: onProgress,
            ))['url']
            as String;
    await client.post(
      '/stories',
      body: {
        'mediaUrl': url,
        'mediaType': isVideo ? 'video' : 'image',
        if (text != null && text.trim().isNotEmpty) 'text': text.trim(),
      },
    );
  }

  /// The sound library (trending first), for the camera and editor.
  /// [mine] lists the sounds you uploaded instead, [saved] your Favorites.
  Future<List<PickedSound>> sounds({
    String? query,
    bool mine = false,
    bool saved = false,
  }) async {
    final data = await client.get(
      '/sounds',
      query: {
        if (query != null && query.trim().isNotEmpty) 'q': query.trim(),
        if (mine) 'mine': '1',
        if (saved && !mine) 'saved': '1',
      },
    );
    return ((data['sounds'] as List?) ?? const [])
        .map((j) => _sound((j as Map).cast<String, dynamic>()))
        .toList();
  }

  /// Adds a sound to your Favorites, or takes it off.
  Future<void> saveSound(String id, {required bool saved}) async {
    if (saved) {
      await client.post('/sounds/$id/save');
    } else {
      await client.delete('/sounds/$id/save');
    }
  }

  PickedSound _sound(Map<String, dynamic> m) => PickedSound.fromJson({
    ...m,
    'audioUrl': AppConfig.mediaUrl(m['audioUrl'] as String?) ?? '',
    'coverUrl': AppConfig.mediaUrl(m['coverUrl'] as String?),
  });

  /// Uploads your own sound (an .m4a the app made) for anyone to use. It goes
  /// straight to Cloudflare R2 when the server has it, otherwise through the
  /// website.
  Future<PickedSound> uploadSound(
    UploadFile file, {
    required String title,
    required int seconds,
    void Function(double fraction)? onProgress,
  }) async {
    Map<String, dynamic>? slot;
    try {
      slot = await client.post(
        '/uploads/direct',
        body: {'kind': 'sound', 'contentType': file.contentType},
      );
    } on ApiException catch (e) {
      // 404: direct uploads are off; 422: an older server.
      if (e.statusCode != 404 && e.statusCode != 422) rethrow;
    }
    final Map<String, dynamic> result;
    if (slot != null) {
      final status = await client.putToUrl(
        slot['uploadUrl'] as String,
        file,
        onProgress: onProgress,
      );
      if (status < 200 || status >= 300) {
        throw ApiException(
          status,
          "The sound upload didn't go through. Try again.",
        );
      }
      result = await client.post(
        '/sounds',
        body: {
          'title': title,
          'duration': seconds,
          'audioUrl': slot['publicUrl'],
        },
      );
    } else {
      result = await client.postForm(
        '/sounds',
        fields: {'title': title, 'duration': '$seconds'},
        file: file,
        onProgress: onProgress,
      );
    }
    return _sound((result['sound'] as Map).cast<String, dynamic>());
  }

  /// Auto captions: sends the video's sound and gets timed lines back.
  /// Throws an [ApiException] (503) when the server hasn't switched them on.
  Future<List<CaptionSegment>> transcribe(UploadFile sound) async {
    final data = await client.postForm(
      '/captions/transcribe',
      fields: const {},
      file: sound,
    );
    return CaptionSegment.listFrom(data['segments']);
  }

  /// Text read aloud by [voice] (see smart_tools.dart), as MP3 bytes.
  Future<List<int>> tts(String text, String voice) async {
    final data = await client.post(
      '/tts',
      body: {'text': text, 'voice': voice},
    );
    return base64Decode(data['audio'] as String);
  }

  Future<DiscoverData> discover() async =>
      DiscoverData.fromJson(await client.get('/discover'));

  Future<SearchResults> search(String q) async => SearchResults.fromJson(
    await client.get('/search', query: {'q': q, 'type': 'top'}),
  );

  Future<List<FliqVideo>> hashtagVideos(String tag) async =>
      _videos(await client.get('/hashtags/${Uri.encodeComponent(tag)}'));

  /// The id of a video's own "Original sound" (made on first use).
  Future<String> originalSound(String videoId) async =>
      (await client.post('/videos/$videoId/original-sound'))['soundId']
          as String;

  /// Public videos tagged with the same place.
  Future<List<FliqVideo>> locationVideos(String name) async =>
      _videos(await client.get('/locations', query: {'name': name}));

  Future<List<FliqVideo>> categoryVideos(String slug) async =>
      _videos(await client.get('/discover/category/$slug'));

  /// Saves (bookmarks) or un-saves a post.
  Future<void> setSaved(String videoId, bool saved) => saved
      ? client.post('/videos/$videoId/save')
      : client.delete('/videos/$videoId/save');

  /// Reposts a post to your followers, or takes the repost back.
  Future<void> setReposted(String videoId, bool reposted) => reposted
      ? client.post('/videos/$videoId/repost')
      : client.delete('/videos/$videoId/repost');

  /// Shows fewer posts like this one in For You.
  Future<void> notInterested(String videoId) =>
      client.post('/videos/$videoId/not-interested');

  List<FliqVideo> _videos(Map<String, dynamic> data) =>
      ((data['videos'] as List?) ?? const [])
          .map((v) => FliqVideo.fromJson((v as Map).cast<String, dynamic>()))
          .toList();

  /// Returns the new follow status: none | pending (private account) | accepted.
  Future<String> setFollowing(String username, bool follow) async {
    final data = follow
        ? await client.post('/users/$username/follow')
        : await client.delete('/users/$username/follow');
    return (data['status'] as String?) ?? (follow ? 'accepted' : 'none');
  }

  // ---- Inbox: messages and notifications ----

  /// [tab] is 'messages' or 'requests' (people you don't follow back yet).
  Future<List<ConversationSummary>> conversations({
    String tab = 'messages',
    String? myId,
  }) async {
    final data = await client.get('/conversations', query: {'tab': tab});
    return ((data['conversations'] as List?) ?? const [])
        .map(
          (c) => ConversationSummary.fromJson(
            (c as Map).cast<String, dynamic>(),
            myId: myId,
          ),
        )
        .toList();
  }

  /// The newest messages (oldest first), or the ones sent [before] a time.
  Future<List<ChatMessage>> messages(
    String conversationId, {
    DateTime? before,
  }) async => (await messagePage(conversationId, before: before)).$1;

  /// A page of messages and whether there are older ones.
  Future<(List<ChatMessage>, bool)> messagePage(
    String conversationId, {
    DateTime? before,
  }) async {
    final data = await client.get(
      '/conversations/$conversationId/messages',
      query: {if (before != null) 'before': before.toUtc().toIso8601String()},
    );
    return (
      ((data['messages'] as List?) ?? const [])
          .map((m) => ChatMessage.fromJson((m as Map).cast<String, dynamic>()))
          .toList(),
      (data['hasMore'] as bool?) ?? false,
    );
  }

  /// Sends a text, or a photo / video / GIF / voice message ([mediaUrl]).
  Future<ChatMessage> sendMessage(
    String conversationId,
    String text, {
    String type = 'text',
    String? mediaUrl,
    String? replyToId,
  }) async {
    final data = await client.post(
      '/conversations/$conversationId/messages',
      body: {
        'type': type,
        if (text.trim().isNotEmpty) 'text': text,
        'mediaUrl': ?mediaUrl,
        'replyToId': ?replyToId,
      },
    );
    return ChatMessage.fromJson(
      (data['message'] as Map).cast<String, dynamic>(),
    );
  }

  Future<ChatMessage> editMessage(String messageId, String text) async =>
      ChatMessage.fromJson(
        ((await client.patch(
                  '/messages/$messageId',
                  body: {'text': text},
                ))['message']
                as Map)
            .cast<String, dynamic>(),
      );

  /// Deletes your message for everyone.
  Future<void> deleteMessage(String messageId) async {
    await client.delete('/messages/$messageId');
  }

  /// Adds the emoji, or takes it away if you already reacted with it.
  Future<ChatMessage> reactToMessage(String messageId, String emoji) async =>
      ChatMessage.fromJson(
        ((await client.post(
                  '/messages/$messageId/react',
                  body: {'emoji': emoji},
                ))['message']
                as Map)
            .cast<String, dynamic>(),
      );

  Future<ChatDetails> chatDetails(String conversationId) async =>
      ChatDetails.fromJson(
        ((await client.get('/conversations/$conversationId'))['conversation']
                    as Map? ??
                const {})
            .cast<String, dynamic>(),
      );

  /// Tells the other person you're typing (lasts a few seconds).
  Future<void> sendTyping(String conversationId) async {
    await client.post('/conversations/$conversationId/typing');
  }

  Future<bool> isTyping(String conversationId) async =>
      ((await client.get('/conversations/$conversationId/typing'))['typing']
          as bool?) ??
      false;

  Future<bool> muteChat(String conversationId, bool muted) async =>
      ((await client.post(
            '/conversations/$conversationId/mute',
            body: {'muted': muted},
          ))['muted']
          as bool?) ??
      muted;

  /// Accepts a message request.
  Future<void> acceptChat(String conversationId) async {
    await client.post('/conversations/$conversationId/accept');
  }

  /// Declines a message request (the chat is deleted).
  Future<void> declineChat(String conversationId) async {
    await client.delete('/conversations/$conversationId/accept');
  }

  /// Uploads a photo, video or voice message for a chat; returns its link
  /// and message type (image, gif, video or audio).
  Future<(String, String)> uploadChatMedia(UploadFile file) async {
    final slot = await client.post(
      '/uploads/direct',
      body: {'kind': 'chat', 'contentType': file.contentType},
    );
    final status = await client.putToUrl(slot['uploadUrl'] as String, file);
    if (status < 200 || status >= 300) {
      throw ApiException(status, "That didn't send. Try again.");
    }
    return (slot['publicUrl'] as String, slot['mediaType'] as String);
  }

  // ---- FLIQ FUTURE: time capsules ----

  /// [box] is 'mine', 'shared' (you can add to it), 'received' (made for
  /// you) or 'public'; [user] narrows public capsules to one profile.
  Future<List<TimeCapsule>> capsules(String box, {String? user}) async {
    final data = await client.get(
      '/capsules',
      query: {'box': box, 'user': ?user},
    );
    return ((data['capsules'] as List?) ?? const [])
        .map((c) => TimeCapsule.fromJson((c as Map).cast<String, dynamic>()))
        .toList();
  }

  TimeCapsule _capsuleFrom(Map<String, dynamic> data) =>
      TimeCapsule.fromJson((data['capsule'] as Map).cast<String, dynamic>());

  Future<TimeCapsule> capsule(String id) async =>
      _capsuleFrom(await client.get('/capsules/$id'));

  /// Seals a capsule. [items] are notes ({kind: text, text}) and files
  /// ({kind, url} from [uploadCapsuleMedia]); [people] maps usernames to
  /// their part.
  Future<TimeCapsule> createCapsule({
    required String title,
    CapsuleOccasion? occasion,
    required List<Map<String, String>> items,
    required CapsuleAudience audience,
    required DateTime unlockAt,
    Map<String, CapsuleRole> people = const {},
  }) async {
    final data = await client.post(
      '/capsules',
      body: {
        'title': title,
        'occasion': ?occasion?.wire,
        'items': items,
        'audience': audience.wire,
        'unlockAt': unlockAt.toUtc().toIso8601String(),
        'people': [
          for (final e in people.entries)
            {'username': e.key, 'role': e.value.wire},
        ],
      },
    );
    return _capsuleFrom(data);
  }

  /// The owner changes a sealed capsule.
  Future<TimeCapsule> updateCapsule(
    String id, {
    DateTime? unlockAt,
    CapsuleAudience? audience,
    Map<String, CapsuleRole> addPeople = const {},
    List<String> removePeople = const [],
    Map<String, CapsuleRole> setRoles = const {},
  }) async {
    final data = await client.patch(
      '/capsules/$id',
      body: {
        if (unlockAt != null) 'unlockAt': unlockAt.toUtc().toIso8601String(),
        'audience': ?audience?.wire,
        if (addPeople.isNotEmpty)
          'addPeople': [
            for (final e in addPeople.entries)
              {'username': e.key, 'role': e.value.wire},
          ],
        if (removePeople.isNotEmpty) 'removePeople': removePeople,
        if (setRoles.isNotEmpty)
          'setRoles': [
            for (final e in setRoles.entries)
              {'username': e.key, 'role': e.value.wire},
          ],
      },
    );
    return _capsuleFrom(data);
  }

  /// Adds a note or file to a sealed capsule (owner or contributor).
  Future<TimeCapsule> addCapsuleItem(
    String id,
    Map<String, String> item,
  ) async => _capsuleFrom(await client.post('/capsules/$id/items', body: item));

  /// Takes something back out of a sealed capsule.
  Future<TimeCapsule> removeCapsuleItem(String id, String itemId) async =>
      _capsuleFrom(await client.delete('/capsules/$id/items/$itemId'));

  /// Cancels a sealed capsule (its people are told) or deletes an open one.
  Future<void> deleteCapsule(String id) async {
    await client.delete('/capsules/$id');
  }

  /// Takes yourself off a capsule someone invited you to.
  Future<void> leaveCapsule(String id) async {
    await client.post('/capsules/$id/leave', body: const {});
  }

  /// Uploads a capsule's photo, video or audio clip; returns its link and
  /// kind (image, video or audio).
  Future<(String, String)> uploadCapsuleMedia(UploadFile file) async {
    final slot = await client.post(
      '/uploads/direct',
      body: {'kind': 'capsule', 'contentType': file.contentType},
    );
    final status = await client.putToUrl(slot['uploadUrl'] as String, file);
    if (status < 200 || status >= 300) {
      throw ApiException(status, "The upload didn't go through. Try again.");
    }
    return (slot['publicUrl'] as String, slot['mediaType'] as String);
  }

  /// Pins or unpins a chat at the top of your inbox.
  Future<void> pinChat(String conversationId, bool pinned) async {
    await client.post(
      '/conversations/$conversationId/pin',
      body: {'pinned': pinned},
    );
  }

  /// Moves a chat to or from Archived chats.
  Future<void> archiveChat(String conversationId, bool archived) async {
    await client.post(
      '/conversations/$conversationId/archive',
      body: {'archived': archived},
    );
  }

  /// Pins [messageId] at the top of the chat for everyone (null unpins).
  Future<void> pinMessage(String conversationId, String? messageId) async {
    await client.post(
      '/conversations/$conversationId/pinned-message',
      body: {'messageId': messageId},
    );
  }

  /// Your private "Saved Messages" chat; returns its id.
  Future<String> savedMessages() async =>
      (await client.post('/conversations/saved'))['conversationId'] as String;

  /// Forwards a message to chats; returns how many it went to.
  Future<int> forwardMessage(
    String messageId,
    List<String> conversationIds,
  ) async =>
      ((await client.post(
                '/messages/$messageId/forward',
                body: {'conversationIds': conversationIds},
              ))['forwarded']
              as num?)
          ?.toInt() ??
      0;

  /// Searches message text in all chats, or one chat.
  Future<List<MessageSearchHit>> searchMessages(
    String q, {
    String? conversationId,
  }) async {
    final data = await client.get(
      '/messages/search',
      query: {'q': q, 'conversationId': ?conversationId},
    );
    return ((data['results'] as List?) ?? const [])
        .map(
          (r) => MessageSearchHit.fromJson((r as Map).cast<String, dynamic>()),
        )
        .toList();
  }

  /// Starts a group; returns its chat id.
  Future<String> createGroup(String name, List<String> usernames) async =>
      (await client.post(
            '/conversations/group',
            body: {'name': name, 'usernames': usernames},
          ))['conversationId']
          as String;

  Future<void> addGroupMembers(
    String conversationId,
    List<String> usernames,
  ) async {
    await client.post(
      '/conversations/$conversationId/members',
      body: {'usernames': usernames},
    );
  }

  Future<void> removeGroupMember(String conversationId, String userId) async {
    await client.delete('/conversations/$conversationId/members/$userId');
  }

  /// The owner makes someone an admin ('admin') or a member again.
  Future<void> setGroupRole(
    String conversationId,
    String userId,
    String role,
  ) async {
    await client.patch(
      '/conversations/$conversationId/members/$userId',
      body: {'role': role},
    );
  }

  Future<void> renameGroup(String conversationId, String name) async {
    await client.patch('/conversations/$conversationId', body: {'name': name});
  }

  Future<void> leaveGroup(String conversationId) async {
    await client.post('/conversations/$conversationId/leave');
  }

  // ---- Calls ----

  /// Rings the other person; returns the call and this phone's pass.
  Future<(CallInfo, CallPass)> startCall(
    String conversationId,
    String type,
  ) async {
    final data = await client.post(
      '/conversations/$conversationId/calls',
      body: {'type': type},
    );
    return (
      CallInfo.fromJson((data['call'] as Map).cast<String, dynamic>()),
      CallPass.fromJson((data['pass'] as Map).cast<String, dynamic>()),
    );
  }

  Future<CallInfo> call(String callId) async => CallInfo.fromJson(
    ((await client.get('/calls/$callId'))['call'] as Map)
        .cast<String, dynamic>(),
  );

  Future<(CallInfo, CallPass)> answerCall(String callId) async {
    final data = await client.post('/calls/$callId/answer');
    return (
      CallInfo.fromJson((data['call'] as Map).cast<String, dynamic>()),
      CallPass.fromJson((data['pass'] as Map).cast<String, dynamic>()),
    );
  }

  Future<void> declineCall(String callId) async {
    await client.post('/calls/$callId/decline');
  }

  Future<void> endCall(String callId) async {
    await client.post('/calls/$callId/end');
  }

  Future<CallPass> renewCallPass(String callId) async => CallPass.fromJson(
    ((await client.post('/calls/$callId/pass'))['pass'] as Map)
        .cast<String, dynamic>(),
  );

  // ---- Channels, timers and scheduled messages ----

  Future<String> createChannel(String name, {String? description}) async =>
      (await client.post(
            '/conversations/channel',
            body: {'name': name, 'description': ?description},
          ))['conversationId']
          as String;

  Future<List<ChannelCard>> channels({String q = ''}) async {
    final data = await client.get('/channels', query: {'q': q});
    return ((data['channels'] as List?) ?? const [])
        .map((c) => ChannelCard.fromJson((c as Map).cast<String, dynamic>()))
        .toList();
  }

  Future<void> joinChannel(String channelId) async {
    await client.post('/channels/$channelId/join');
  }

  /// Sets the chat's auto-delete timer (null = off).
  Future<void> setAutoDelete(String conversationId, int? seconds) async {
    await client.post(
      '/conversations/$conversationId/auto-delete',
      body: {'seconds': seconds},
    );
  }

  Future<List<ScheduledItem>> scheduledMessages(String conversationId) async {
    final data = await client.get('/conversations/$conversationId/scheduled');
    return ((data['scheduled'] as List?) ?? const [])
        .map((c) => ScheduledItem.fromJson((c as Map).cast<String, dynamic>()))
        .toList();
  }

  Future<ScheduledItem> scheduleMessage(
    String conversationId,
    String text,
    DateTime sendAt,
  ) async => ScheduledItem.fromJson(
    ((await client.post(
              '/conversations/$conversationId/scheduled',
              body: {'text': text, 'sendAt': sendAt.toUtc().toIso8601String()},
            ))['scheduled']
            as Map)
        .cast<String, dynamic>(),
  );

  Future<void> cancelScheduled(String scheduledId) async {
    await client.delete('/scheduled/$scheduledId');
  }

  Future<void> markConversationRead(String conversationId) async {
    await client.post('/conversations/$conversationId/read');
  }

  /// Opens (or creates) the one-to-one chat with [username]; returns its id.
  Future<String> conversationWith(String username) async =>
      (await client.post('/conversations/with/$username'))['conversationId']
          as String;

  Future<List<FliqNotification>> notifications() async {
    final data = await client.get('/notifications');
    return ((data['notifications'] as List?) ?? const [])
        .map(
          (n) => FliqNotification.fromJson((n as Map).cast<String, dynamic>()),
        )
        .toList();
  }

  Future<void> markAllNotificationsRead() =>
      client.post('/notifications/read-all');

  Future<UnreadCounts> unreadCounts() async {
    final data = await client.get('/unread-counts');
    return UnreadCounts(
      notifications: (data['notifications'] as num?)?.toInt() ?? 0,
      messages: (data['messages'] as num?)?.toInt() ?? 0,
    );
  }

  /// Tells the server where to send this phone's push notifications.
  Future<void> registerPushToken(String token, String platform) => client.post(
    '/push/devices',
    body: {'token': token, 'platform': platform},
  );

  Future<void> removePushToken(String token) =>
      client.deleteWithBody('/push/devices', {'token': token});

  /// Where to listen for live updates: {enabled, url, key, topic}.
  Future<Map<String, dynamic>> realtimeInfo() =>
      client.get('/realtime/session', query: {'token': 'none'});

  Future<String?> realtimeToken() async =>
      (await client.get('/realtime/session'))['accessToken'] as String?;

  // ---- LIVE ----

  Future<List<LiveRoom>> liveRooms() async {
    final data = await client.get('/live');
    return ((data['streams'] as List?) ?? const [])
        .map((s) => LiveRoom.fromJson((s as Map).cast<String, dynamic>()))
        .toList();
  }

  /// Starts a phone-app LIVE (video through Agora).
  Future<LiveRoom> startLive({
    required String title,
    String category = 'Chat',
    bool giftsEnabled = true,
    bool commentsOn = true,
    bool audioOnly = false,
    bool guestsEnabled = true,
    int maxGuests = 3,
  }) async {
    final data = await client.post(
      '/live',
      body: {
        'title': title,
        'category': category,
        'giftsEnabled': giftsEnabled,
        'commentsOn': commentsOn,
        'guestsEnabled': guestsEnabled,
        'maxGuests': maxGuests,
        'videoProvider': 'agora',
        'roomType': audioOnly ? 'audio' : 'video',
      },
    );
    final stream = (data['stream'] as Map).cast<String, dynamic>();
    // The create response has no "user"; fill it from the signed-in host.
    return LiveRoom.fromJson({
      ...stream,
      'user': stream['user'] ?? (await client.get('/auth/me'))['user'],
    });
  }

  Future<void> endLive(String id) => client.post('/live/$id/end');

  Future<StageState> stage(String id) async =>
      StageState.fromJson(await client.get('/live/$id/stage'));

  /// Ask the host to let me on stage (or take the request back).
  Future<void> requestStage(String id) =>
      client.post('/live/$id/guests/request');
  Future<void> cancelStageRequest(String id) =>
      client.delete('/live/$id/guests/request');

  /// Answer the host's invite to join the stage.
  Future<void> respondToInvite(String id, bool accept) =>
      client.post('/live/$id/guests/respond', body: {'accept': accept});

  /// Host: put someone who asked on stage.
  Future<void> acceptGuest(String id, String username) =>
      client.post('/live/$id/guests/invite', body: {'username': username});

  /// Host: decline a request or take someone off stage. Guests use it to leave.
  Future<void> removeGuest(String id, String username) =>
      client.delete('/live/$id/guests/$username');

  Future<void> setGuestMuted(String id, String username, bool muted) => muted
      ? client.post('/live/$id/guests/$username/mute')
      : client.delete('/live/$id/guests/$username/mute');

  // ---- PK battles ----

  Future<List<PkCandidate>> pkCandidates() async {
    final data = await client.get('/pk/candidates');
    return ((data['rooms'] as List?) ?? const [])
        .map((r) => PkCandidate.fromJson((r as Map).cast<String, dynamic>()))
        .toList();
  }

  Future<void> challenge(String opponentRoomId, {int durationSec = 300}) =>
      client.post(
        '/pk',
        body: {'opponentRoomId': opponentRoomId, 'durationSec': durationSec},
      );

  Future<void> respondToPk(String pkId, bool accept) =>
      client.post('/pk/$pkId/respond', body: {'accept': accept});

  Future<void> endPk(String pkId) => client.post('/pk/$pkId/end');

  /// Agora relay settings for sending my camera into the other room.
  Future<Map<String, dynamic>> pkRelay(String pkId) =>
      client.get('/pk/$pkId/relay');

  Future<RoomPass> roomPass(String id) async =>
      RoomPass.fromJson(await client.get('/live/$id/rtc'));

  /// Counts this person as watching (and announces them in chat).
  Future<int> joinLive(String id) async =>
      ((await client.post('/live/$id/join'))['viewerCount'] as num?)?.toInt() ??
      0;

  Future<void> leaveLive(String id) => client.delete('/live/$id/join');

  Future<List<LiveChatEvent>> liveChat(String id, {String? since}) async {
    final data = await client.get(
      '/live/$id/chat',
      query: since == null ? null : {'since': since},
    );
    return ((data['events'] as List?) ?? const [])
        .map((e) => LiveChatEvent.fromJson((e as Map).cast<String, dynamic>()))
        .toList();
  }

  Future<void> sendLiveChat(String id, String text) =>
      client.post('/live/$id/chat', body: {'type': 'chat', 'text': text});

  Future<void> sendLiveReaction(String id, String emoji) =>
      client.post('/live/$id/chat', body: {'type': 'reaction', 'emoji': emoji});

  /// What the host received in this LIVE (host only).
  Future<LiveGiftSummary> liveGifts(String id) async =>
      LiveGiftSummary.fromJson(await client.get('/live/$id/gifts'));

  Future<List<GiftItem>> gifts() async {
    final data = await client.get('/gifts');
    return ((data['gifts'] as List?) ?? const [])
        .map((g) => GiftItem.fromJson((g as Map).cast<String, dynamic>()))
        .toList();
  }

  /// [requestId] is made once per tap, so a retry is never charged twice.
  Future<void> sendGift(String liveId, String giftId, String requestId) =>
      client.post(
        '/live/$liveId/gifts',
        body: {'giftId': giftId, 'quantity': 1, 'requestId': requestId},
      );

  Future<WalletBalance> wallet() async =>
      WalletBalance.fromJson(await client.get('/wallet'));

  /// Gifts sent and received and coin purchases, newest first.
  Future<(List<WalletEntry>, int?)> walletHistory({int offset = 0}) async {
    final data = await client.get(
      '/wallet/transactions',
      query: {'offset': '$offset'},
    );
    final rows = ((data['transactions'] as List?) ?? const [])
        .map((t) => WalletEntry.fromJson((t as Map).cast<String, dynamic>()))
        .toList();
    return (rows, (data['nextOffset'] as num?)?.toInt());
  }

  Future<CreatorEarnings> creatorEarnings() async =>
      CreatorEarnings.fromJson(await client.get('/creator/monetization'));

  /// Join the creator program (the person confirms they are 18 or older).
  Future<void> joinCreatorProgram() =>
      client.post('/creator/monetization/join', body: {'confirmAdult': true});

  /// [range] is '7', '28' or '90' days.
  Future<AnalyticsOverview> analytics(String range) async =>
      AnalyticsOverview.fromJson(
        await client.get('/analytics/overview', query: {'range': range}),
      );

  /// Permanently deletes the signed-in account.
  Future<void> deleteAccount() => client.delete('/users/me');

  static final _random = Random.secure();

  /// A random id for one gift tap.
  static String newRequestId() => List.generate(
    16,
    (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}
