import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import '../../core/auth/auth_state.dart';
import '../../core/data/fliq_api.dart';
import '../../core/data/posts_api.dart';
import '../../core/models/caption.dart';
import '../../core/models/choice.dart';
import '../../core/models/comment.dart';
import '../../core/models/video.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_icons.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/pip.dart';
import '../../core/ui/safety.dart';
import '../create/create_screen.dart' show startRemix;
import '../create/camera_screen.dart';
import '../create/post_queue.dart' show kPostQueued;
import '../choice/choice_editor.dart';
import '../choice/choice_player.dart';
import '../dna/lineage_screen.dart';
import '../dna/video_gift_sheet.dart';
import '../create/edit_draft.dart' show CommentReply, RemixKind;
import '../profile/profile_screen.dart';
import '../sounds/sound_screen.dart';
import 'comments_sheet.dart';
import 'edit_post_screen.dart';
import 'caption_text.dart';
import 'cinema.dart';
import '../discover/video_list_screen.dart';
import '../collections/favorite_folders.dart';
import 'format.dart';
import 'poll_sticker.dart';
import 'save_video.dart';
import 'share_sheet.dart';
import 'video_preloader.dart';
import '../portals/my_portals_screen.dart';
import '../portals/video_portals.dart';
import '../playlists/playlists.dart';

/// Sound on or off for every video in the app (the speaker button).
final feedMuted = ValueNotifier<bool>(false);

/// How fast videos play (chosen in the long-press menu).
final feedSpeed = ValueNotifier<double>(1);

/// "Clear display": hides buttons, captions and bars so only the video shows.
/// A tap anywhere brings them back.
final feedClean = ValueNotifier<bool>(false);

/// "Auto scroll": when a video ends, the next one plays by itself.
final feedAutoScroll = ValueNotifier<bool>(false);

/// One post in the Cinema look: the looping video (or photos) on a screen,
/// with who posted it and the like / comment / share buttons under it.
class VideoPage extends StatefulWidget {
  const VideoPage({
    super.key,
    required this.video,
    required this.isActive,
    this.preload = false,
    this.passed = false,
    this.preloader,
    this.onFinished,
  });

  final FliqVideo video;
  final bool isActive;
  final bool preload;

  /// Already swiped past: it still shows at the side, but gives its player
  /// back, as phones can only keep a few videos open.
  final bool passed;

  /// Hands over a player the feed already got ready, if it has one.
  final VideoPreloader<VideoPlayerController>? preloader;

  /// Auto scroll calls this when the post ends; it moves on to the next one
  /// and returns true, or returns false if there isn't one (then this post
  /// plays again). Null where posts aren't in a swipeable list.
  final bool Function()? onFinished;

  @override
  State<VideoPage> createState() => _VideoPageState();
}

class _VideoPageState extends State<VideoPage> {
  VideoPlayerController? _player;
  late final FliqApi _api;
  String? _originalSoundId;
  bool _failed = false;
  bool _userPaused = false;
  final List<_Heart> _hearts = [];
  Offset? _lastDoubleTap;
  bool _wasPlaying = false;
  bool _covered = false;
  // FLIQ CHOICE: the story this clip starts, fetched when its choices show.
  ChoiceStory? _story;
  bool _storyLoading = false;
  bool _showChoices = false;
  bool _choiceEnded = false;
  int _heartSeq = 0;

  // Auto scroll: the end was dealt with, and the photo slideshow.
  bool _endHandled = false;
  Timer? _slideshow;
  final _photoPages = PageController();
  int _photo = 0;

  /// Where the last tap landed across the picture, 0 to 1.
  double? _tapAt;

  /// Lets go of the player of a post that was swiped past.
  Timer? _release;

  // Watch tracking for the For You feed: total seconds watched (loops count).
  DateTime? _activeSince;
  Duration _lastPosition = Duration.zero;
  double _watched = 0;

  FliqVideo get v => widget.video;

  @override
  void initState() {
    super.initState();
    // Kept so the last view can still be reported while the page closes.
    _api = context.read<FliqApi>();
    feedMuted.addListener(_onSoundChanged);
    feedSpeed.addListener(_onSoundChanged);
    feedClean.addListener(_onCleanChanged);
    feedAutoScroll.addListener(_onAutoScrollChanged);
    _sync();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Also runs when something opens or closes on top of this screen.
    _covered = !(ModalRoute.isCurrentOf(context) ?? true);
    _syncPip();
  }

  /// Leaving the app keeps a playing video on screen in a small window.
  /// Interactive stories need their buttons, so they don't.
  void _syncPip() {
    final p = _player;
    if (p == null ||
        !p.value.isInitialized ||
        !p.value.isPlaying ||
        !widget.isActive ||
        _covered ||
        v.choiceCount > 0) {
      // Kept while the small window is open, so pausing there doesn't blank it.
      if (!Pip.instance.active.value) Pip.instance.withdraw(this);
      return;
    }
    Pip.instance.offer(
      this,
      aspect: p.value.aspectRatio,
      content: (_) => Center(
        child: AspectRatio(
          aspectRatio: p.value.aspectRatio,
          child: VideoPlayer(p),
        ),
      ),
    );
  }

  @override
  void didUpdateWidget(VideoPage old) {
    super.didUpdateWidget(old);
    if (old.isActive != widget.isActive ||
        old.preload != widget.preload ||
        old.passed != widget.passed) {
      _sync();
    }
  }

  @override
  void dispose() {
    feedMuted.removeListener(_onSoundChanged);
    feedSpeed.removeListener(_onSoundChanged);
    feedClean.removeListener(_onCleanChanged);
    feedAutoScroll.removeListener(_onAutoScrollChanged);
    Pip.instance.withdraw(this);
    _slideshow?.cancel();
    _release?.cancel();
    _photoPages.dispose();
    _reportView();
    _player?.removeListener(_onTick);
    _player?.dispose();
    super.dispose();
  }

  Future<void> _sync() async {
    _release?.cancel();
    if (widget.passed && !v.isPhoto) {
      // Once the swipe has settled, so the picture doesn't change in motion.
      _release = Timer(const Duration(milliseconds: 600), () {
        final p = _player;
        if (!mounted || p == null) return;
        p.removeListener(_onTick);
        setState(() => _player = null);
        _wasPlaying = false;
        _lastPosition = Duration.zero;
        p.dispose();
      });
    }
    if (v.isPhoto || _failed) {
      _syncSlideshow();
      if (widget.isActive) {
        _activeSince ??= DateTime.now();
      } else {
        _reportView();
      }
      return;
    }
    final wanted = widget.isActive || widget.preload;
    if (wanted && _player == null) await _create();
    final p = _player;
    if (p == null) return;
    if (widget.isActive) {
      _activeSince ??= DateTime.now();
      if (!_userPaused) p.play();
    } else {
      p.pause();
      Pip.instance.withdraw(this);
      _reportView();
    }
  }

  Future<void> _create() async {
    final warmed = widget.preloader?.take(v.id);
    final p = warmed != null ? await warmed : await openPlayer(v);
    if (p == null) {
      if (mounted) setState(() => _failed = true);
      return;
    }
    if (!mounted || _player != null) return p.dispose();
    // An interactive story stops at the end for its choices instead of
    // looping, and auto scroll goes on to the next video.
    if (v.choiceCount > 0 || _autoScrolls) await p.setLooping(false);
    if (!mounted) return p.dispose();
    p.addListener(_onTick);
    await _applySound(p);
    if (!mounted) return p.dispose();
    setState(() => _player = p);
    if (widget.isActive && !_userPaused) p.play();
  }

  Future<void> _applySound([VideoPlayerController? player]) async {
    final p = player ?? _player;
    if (p == null) return;
    await p.setVolume(feedMuted.value ? 0 : 1);
    await p.setPlaybackSpeed(feedSpeed.value);
  }

  /// Auto scroll is on and there's a list to move through. Interactive
  /// stories wait for a choice instead.
  bool get _autoScrolls =>
      feedAutoScroll.value && widget.onFinished != null && v.choiceCount == 0;

  void _onAutoScrollChanged() {
    if (v.isPhoto) return _syncSlideshow();
    if (v.choiceCount == 0) _player?.setLooping(!_autoScrolls);
  }

  /// Nothing (comments, a menu, another page) is open on top of the video.
  bool get _onTop => ModalRoute.of(context)?.isCurrent ?? true;

  /// Auto scroll: the video ended. Goes on to the next one, or plays again
  /// while something is open on top or this is the last one.
  void _checkFinished() {
    final p = _player;
    if (p == null || !p.value.isCompleted) {
      _endHandled = false;
      return;
    }
    if (_endHandled || !widget.isActive || !_autoScrolls || !mounted) return;
    _endHandled = true;
    if (_onTop && widget.onFinished!()) return;
    p.seekTo(Duration.zero);
    p.play();
  }

  /// Auto scroll on a photo post: shows each photo for 3 seconds, then goes on.
  void _syncSlideshow() {
    _slideshow?.cancel();
    _slideshow = null;
    if (!v.isPhoto || !widget.isActive || !_autoScrolls) return;
    _slideshow = Timer.periodic(const Duration(seconds: 3), (_) {
      if (!mounted || !_onTop || !_photoPages.hasClients) return;
      final page = _photoPages.page?.round() ?? 0;
      if (page + 1 < v.photos.length) {
        _photoPages.nextPage(
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      } else if (!widget.onFinished!() && v.photos.length > 1) {
        _photoPages.jumpToPage(0);
      }
    });
  }

  void _onSoundChanged() {
    _applySound();
    if (mounted) setState(() {});
  }

  void _onTick() {
    final playing = _player?.value.isPlaying ?? false;
    if (playing != _wasPlaying && mounted) {
      setState(() => _wasPlaying = playing); // starts/stops the sound disc
      _syncPip();
    }
    final pos = _player?.value.position ?? Duration.zero;
    final delta = (pos - _lastPosition).inMilliseconds / 1000;
    if (delta > 0 && delta < 1.5)
      _watched += delta; // skips the jump back when it loops
    _lastPosition = pos;
    if (v.choiceCount > 0) _checkChoices(pos);
    _checkFinished();
  }

  /// An interactive story: its choices show on the video at the creator's
  /// set time, or when it ends (then it stops instead of looping).
  void _checkChoices(Duration pos) {
    final p = _player;
    if (p == null || !widget.isActive) return;
    final len = p.value.duration;
    final atEnd =
        len > Duration.zero && pos >= len - const Duration(milliseconds: 300);
    final showAt = _story?.sceneOf(v.id).showAt;
    final due = atEnd || (showAt != null && pos >= Duration(seconds: showAt));
    if (!_storyLoading && _story == null) _loadStory();
    if (due && !_showChoices) setState(() => _showChoices = true);
    if (atEnd && !_choiceEnded) {
      _choiceEnded = true;
      p.pause();
      setState(() {});
    }
  }

  Future<void> _loadStory() async {
    _storyLoading = true;
    try {
      final story = await context.read<FliqApi>().choiceStory(v.id);
      if (mounted) setState(() => _story = story);
    } on ApiException {
      _storyLoading = false; // tries again on a later tick
    }
  }

  Future<void> _pickInFeed(StoryChoice c) async {
    final story = _story;
    if (story == null) return;
    _player?.pause();
    try {
      await context.read<FliqApi>().pickChoice(story.rootId, c.id);
    } on ApiException {
      // The story still plays on.
    }
    if (!mounted) return;
    await openChoiceStory(context, v, story: story, startAt: c.to);
    if (mounted) _resetChoices();
  }

  Future<void> _openStory() async {
    _player?.pause();
    await openChoiceStory(context, v, story: _story);
    if (mounted) _resetChoices();
  }

  void _resetChoices() {
    setState(() {
      _showChoices = false;
      _choiceEnded = false;
    });
    final p = _player;
    if (p != null && widget.isActive && !_userPaused) {
      p.seekTo(Duration.zero);
      p.play();
    }
  }

  Future<void> _editStory() async {
    _player?.pause();
    await Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => ChoiceEditorScreen(root: v)));
    if (!mounted) return;
    setState(() {
      _story = null;
      _storyLoading = false;
    });
    final p = _player;
    if (p != null && widget.isActive && !_userPaused) p.play();
  }

  void _reportView() {
    final since = _activeSince;
    if (since == null) return;
    _activeSince = null;
    final onScreen = DateTime.now().difference(since).inMilliseconds / 1000;
    if (onScreen < 0.3) return;
    final watched = v.isPhoto ? onScreen : _watched;
    _watched = 0;
    // Quick swipes are reported too: they tell the feed what to show less of.
    _api
        .recordView(
          v.id,
          watchSeconds: double.parse(watched.toStringAsFixed(1)),
          completed: watched >= v.duration - 1,
        )
        .catchError((_) {});
  }

  void _onCleanChanged() {
    if (mounted) setState(() {});
  }

  void _togglePause() {
    if (feedClean.value) {
      feedClean.value = false;
      return;
    }
    if (_choiceEnded) return _resetChoices(); // watch it again
    final p = _player;
    if (p == null) return;
    setState(() => _userPaused = !_userPaused);
    _userPaused ? p.pause() : p.play();
  }

  Future<void> _toggleLike({bool forceLike = false}) async {
    if (forceLike && v.isLiked) return;
    final liked = !v.isLiked;
    setState(() {
      v.isLiked = liked;
      v.likes += liked ? 1 : -1;
    });
    try {
      await context.read<FliqApi>().setLiked(v.id, liked);
    } on ApiException {
      if (!mounted) return;
      setState(() {
        v.isLiked = !liked;
        v.likes += liked ? -1 : 1;
      });
    }
  }

  void _doubleTapLike() {
    _toggleLike(forceLike: true);
    final at =
        _lastDoubleTap ?? (context.size?.center(Offset.zero) ?? Offset.zero);
    // A heart pops where the finger tapped, tilted a little, like TikTok.
    final tilt = ((_heartSeq * 37) % 50 - 25) / 100;
    setState(() => _hearts.add(_Heart(++_heartSeq, at, tilt)));
  }

  Future<void> _follow() async {
    setState(() => v.isFollowingAuthor = true);
    try {
      await context.read<FliqApi>().setFollowing(v.user.username, true);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => v.isFollowingAuthor = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  bool get _canSaveVideo =>
      v.postType == 'video' &&
      v.videoUrl != null &&
      (v.allowDownload || _isOwn);

  void _saveVideo() => saveVideoToPhone(
    context,
    videoUrl: v.videoUrl!,
    username: v.user.username,
  );

  Future<void> _share() => showVideoShareSheet(
    context,
    video: v,
    onRepost: _toggleRepost,
    onSaveVideo: _canSaveVideo ? _saveVideo : null,
  );

  Future<void> _toggleSave() async {
    final saved = !v.isSaved;
    setState(() {
      v.isSaved = saved;
      v.saves += saved ? 1 : -1;
    });
    final messenger = ScaffoldMessenger.of(context);
    try {
      await context.read<FliqApi>().setSaved(v.id, saved);
      if (saved && mounted) {
        messenger.showSnackBar(
          SnackBar(
            content: const Text('Saved to Favorites'),
            // Goes by itself, as it lies over the buttons.
            persist: false,
            duration: const Duration(seconds: 3),
            action: SnackBarAction(
              label: 'Add to folder',
              onPressed: () => showAddToFolder(context, v.id),
            ),
          ),
        );
      }
    } on ApiException {
      if (!mounted) return;
      setState(() {
        v.isSaved = !saved;
        v.saves += saved ? -1 : 1;
      });
    }
  }

  Future<void> _toggleRepost() async {
    final reposted = !v.isReposted;
    setState(() {
      v.isReposted = reposted;
      v.reposts += reposted ? 1 : -1;
    });
    try {
      await context.read<FliqApi>().setReposted(v.id, reposted);
      if (mounted && reposted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Reposted to your followers')),
        );
      }
    } on ApiException {
      if (!mounted) return;
      setState(() {
        v.isReposted = !reposted;
        v.reposts += reposted ? -1 : 1;
      });
    }
  }

  /// Your own post: puts it at the top of your profile, or takes it off.
  Future<void> _togglePin() async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      v.isPinned = await _api.togglePin(v.id);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            v.isPinned
                ? 'Pinned to your profile'
                : 'Unpinned from your profile',
          ),
        ),
      );
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _editPost() async {
    await _player?.pause();
    if (!mounted) return;
    final saved = await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute(builder: (_) => EditPostScreen(video: v)));
    if (!mounted) return;
    if (saved == true) setState(() {});
    if (widget.isActive && !_userPaused) _player?.play();
  }

  Future<void> _publishDraft() async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await _api.publishDraft(v.id);
      messenger.showSnackBar(const SnackBar(content: Text('Posted to FLIQ!')));
      _leave();
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _deletePost() async {
    final messenger = ScaffoldMessenger.of(context);
    final sure = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(v.isPhoto ? 'Delete this post?' : 'Delete this video?'),
        content: const Text(
          "Its likes and comments go too. This can't be undone.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(d).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            key: const Key('delete_post_confirm'),
            onPressed: () => Navigator.of(d).pop(true),
            child: const Text(
              'Delete',
              style: TextStyle(color: Colors.redAccent),
            ),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    try {
      await _api.deleteVideo(v.id);
      messenger.showSnackBar(const SnackBar(content: Text('Deleted')));
      _leave();
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  /// Closes the player after its post is gone from this list (the home feed
  /// just moves on to the next one).
  void _leave() {
    if (!mounted) return;
    final nav = Navigator.of(context);
    nav.canPop() ? nav.pop() : widget.onFinished?.call();
  }

  /// Playback speed choices at the top of the long-press menu.
  Widget _speedRow(BuildContext sheet) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
    child: Row(
      children: [
        const Icon(Icons.speed_rounded, size: 22),
        const SizedBox(width: 12),
        const Text('Speed'),
        const SizedBox(width: 8),
        // Scrolls sideways on narrow phones instead of overflowing.
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            reverse: true,
            child: Row(
              children: [
                for (final x in const [0.5, 1.0, 1.5, 2.0])
                  Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: ChoiceChip(
                      key: Key('speed_$x'),
                      label: Text('${x == x.roundToDouble() ? x.toInt() : x}x'),
                      selected: feedSpeed.value == x,
                      onSelected: (_) {
                        feedSpeed.value = x;
                        Navigator.of(sheet).pop();
                      },
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    ),
  );

  /// Wide videos: plays sideways across the whole screen.
  Future<void> _openFullScreen() async {
    final p = _player;
    if (p == null) return;
    await Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => FullScreenVideo(player: p)));
    if (mounted && widget.isActive && !_userPaused) p.play();
  }

  void _openMore() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        // Scrolls on short phones, where the menu doesn't fit.
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // What only the person who posted it can do comes first, so Delete
              // is never below the edge of the screen.
              if (_isOwn &&
                  (v.status == 'published' || v.status == 'scheduled'))
                ListTile(
                  key: const Key('more_edit_post'),
                  leading: const Icon(Icons.edit_outlined),
                  title: const Text('Edit post'),
                  subtitle: const Text('Caption, who can watch, comments'),
                  onTap: () {
                    Navigator.of(sheet).pop();
                    _editPost();
                  },
                ),
              if (_isOwn)
                ListTile(
                  key: const Key('more_delete'),
                  leading: const Icon(
                    Icons.delete_outline,
                    color: Colors.redAccent,
                  ),
                  title: const Text(
                    'Delete',
                    style: TextStyle(color: Colors.redAccent),
                  ),
                  onTap: () {
                    Navigator.of(sheet).pop();
                    _deletePost();
                  },
                ),
              if (!v.isPhoto) _speedRow(sheet),
              if (widget.onFinished != null)
                SwitchListTile(
                  key: const Key('more_auto_scroll'),
                  secondary: const Icon(Icons.swipe_up_rounded),
                  title: const Text('Auto scroll'),
                  subtitle: const Text('Play the next video by itself'),
                  value: feedAutoScroll.value,
                  activeThumbColor: Colors.black,
                  activeTrackColor: FliqColors.magenta,
                  onChanged: (on) {
                    Navigator.of(sheet).pop();
                    feedAutoScroll.value = on;
                  },
                ),
              if (_isOwn && v.status == 'draft')
                ListTile(
                  key: const Key('more_post_draft'),
                  leading: const Icon(Icons.arrow_upward_rounded),
                  title: const Text('Post now'),
                  onTap: () {
                    Navigator.of(sheet).pop();
                    _publishDraft();
                  },
                ),
              if (_isOwn && v.status == 'published') ...[
                ListTile(
                  key: const Key('more_playlist'),
                  leading: const Icon(Icons.playlist_add_rounded),
                  title: const Text('Add to playlist'),
                  subtitle: v.playlist == null
                      ? null
                      : Text('In ${v.playlist!.name}'),
                  onTap: () async {
                    Navigator.of(sheet).pop();
                    if (await showAddToPlaylist(context, v) && mounted) {
                      setState(() {});
                    }
                  },
                ),
                ListTile(
                  key: const Key('more_pin'),
                  leading: const Icon(Icons.push_pin_outlined),
                  title: Text(
                    v.isPinned ? 'Unpin from profile' : 'Pin to profile',
                  ),
                  onTap: () {
                    Navigator.of(sheet).pop();
                    _togglePin();
                  },
                ),
              ],
              ListTile(
                leading: const Icon(Icons.share_outlined),
                title: const Text('Share'),
                onTap: () {
                  Navigator.of(sheet).pop();
                  _share();
                },
              ),
              if (v.postType == 'video' && v.videoUrl != null && v.allowDuet)
                ListTile(
                  key: const Key('more_duet'),
                  leading: const Icon(Icons.view_column_outlined),
                  title: const Text('Duet'),
                  onTap: () {
                    Navigator.of(sheet).pop();
                    _remix(RemixKind.duet);
                  },
                ),
              if (v.postType == 'video' && v.videoUrl != null && v.allowStitch)
                ListTile(
                  key: const Key('more_stitch'),
                  leading: const Icon(Icons.content_cut),
                  title: const Text('Stitch'),
                  onTap: () {
                    Navigator.of(sheet).pop();
                    _remix(RemixKind.stitch);
                  },
                ),
              if (_canSaveVideo)
                ListTile(
                  key: const Key('more_save_video'),
                  leading: const Icon(Icons.download_outlined),
                  title: const Text('Save video'),
                  onTap: () {
                    Navigator.of(sheet).pop();
                    _saveVideo();
                  },
                ),
              ListTile(
                key: const Key('more_clear_display'),
                leading: const Icon(Icons.fullscreen_rounded),
                title: const Text('Clear display'),
                subtitle: const Text('Tap the video to bring buttons back'),
                onTap: () {
                  Navigator.of(sheet).pop();
                  feedClean.value = true;
                },
              ),
              if (v.status == 'published')
                ListTile(
                  key: const Key('more_repost'),
                  leading: const Icon(Icons.repeat_rounded),
                  title: Text(v.isReposted ? 'Remove repost' : 'Repost'),
                  subtitle: v.reposts > 0
                      ? Text('${formatCount(v.reposts)} reposts')
                      : null,
                  onTap: () {
                    Navigator.of(sheet).pop();
                    _toggleRepost();
                  },
                ),
              ListTile(
                key: const Key('more_favorite'),
                leading: Icon(
                  v.isSaved ? Icons.bookmark_rounded : Icons.bookmark_border,
                ),
                title: Text(
                  v.isSaved ? 'Remove from Favorites' : 'Add to Favorites',
                ),
                onTap: () {
                  Navigator.of(sheet).pop();
                  _toggleSave();
                },
              ),
              ListTile(
                key: const Key('more_dna'),
                leading: const Icon(Icons.account_tree_outlined),
                title: const Text('Credits & lineage'),
                subtitle: Text(
                  _isOwn
                      ? 'Credits, remix rights, gift shares, history'
                      : 'Where this video comes from and who made it',
                ),
                onTap: () {
                  Navigator.of(sheet).pop();
                  _openDna();
                },
              ),
              if (!_isOwn && v.status == 'published')
                ListTile(
                  key: const Key('more_gift'),
                  leading: const Icon(Icons.card_giftcard_rounded),
                  title: const Text('Send a gift'),
                  onTap: () {
                    Navigator.of(sheet).pop();
                    showVideoGiftSheet(context, v.id);
                  },
                ),
              if (_isOwn && v.postType == 'video' && v.status == 'published')
                ListTile(
                  key: const Key('more_choice_story'),
                  leading: const Icon(Icons.call_split_rounded),
                  title: Text(
                    v.choiceCount > 0
                        ? 'Edit interactive story'
                        : 'Make it interactive',
                  ),
                  subtitle: const Text('Add choices that play other clips'),
                  onTap: () {
                    Navigator.of(sheet).pop();
                    _editStory();
                  },
                ),
              if (v.status == 'published')
                ListTile(
                  key: const Key('more_portal'),
                  leading: const Icon(Icons.blur_circular_rounded),
                  title: const Text('Make a portal'),
                  subtitle: const Text(
                    'A card and link that takes people straight here',
                  ),
                  onTap: () {
                    Navigator.of(sheet).pop();
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => NewPortalScreen(
                          kind: v.choiceCount > 0 ? 'interactive' : 'video',
                          targetId: v.id,
                          targetTitle: v.caption.isEmpty ? null : v.caption,
                        ),
                      ),
                    );
                  },
                ),
              ListTile(
                key: const Key('more_add_folder'),
                leading: const Icon(Icons.folder_outlined),
                title: const Text('Add to favorites folder'),
                onTap: () {
                  Navigator.of(sheet).pop();
                  showAddToFolder(context, v.id);
                },
              ),
              ListTile(
                leading: const Icon(Icons.heart_broken_outlined),
                title: const Text('Not interested'),
                onTap: () {
                  Navigator.of(sheet).pop();
                  context
                      .read<FliqApi>()
                      .notInterested(v.id)
                      .catchError((Object _) {});
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text(
                        "Got it. You'll see fewer posts like this.",
                      ),
                    ),
                  );
                },
              ),
              if (!_isOwn) ...[
                ListTile(
                  key: const Key('more_report'),
                  leading: const Icon(Icons.flag_outlined),
                  title: const Text('Report'),
                  onTap: () {
                    Navigator.of(sheet).pop();
                    showReportSheet(
                      context,
                      targetType: 'video',
                      targetId: v.id,
                      title: 'Report video',
                    );
                  },
                ),
                ListTile(
                  key: const Key('more_block'),
                  leading: const Icon(Icons.block, color: Colors.redAccent),
                  title: Text(
                    'Block @${v.user.username}',
                    style: const TextStyle(color: Colors.redAccent),
                  ),
                  onTap: () {
                    Navigator.of(sheet).pop();
                    confirmBlock(context, v.user.username);
                  },
                ),
              ],
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openDna() async {
    await _player?.pause();
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => LineageScreen(videoId: v.id)),
    );
    if (mounted && widget.isActive && !_userPaused) _player?.play();
  }

  Future<void> _remix(RemixKind kind) async {
    await _player?.pause();
    if (!mounted) return;
    final status = await startRemix(context, v, kind);
    if (!mounted || status == null) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          status == 'published'
              ? 'Posted to FLIQ!'
              : status == 'processing'
              ? 'Still processing. Your post will appear on your profile in a few minutes.'
              : 'Saved to your drafts.',
        ),
      ),
    );
  }

  /// Votes in the poll; results show right away and the server's counts
  /// replace them when they arrive.
  Future<void> _vote(int option) async {
    final poll = v.poll;
    if (poll == null || poll.myVote != null) return;
    setState(() {
      poll.myVote = option;
      poll.counts = [
        for (var i = 0; i < poll.counts.length; i++)
          poll.counts[i] + (i == option ? 1 : 0),
      ];
    });
    try {
      final (counts, mine) = await context.read<FliqApi>().votePoll(
        v.id,
        option,
      );
      if (!mounted) return;
      setState(() {
        if (counts.length == poll.options.length) poll.counts = counts;
        poll.myVote = mine;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  bool get _isOwn => context.read<AuthState>().user?.id == v.user.id;

  void _openComments() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF121212),
      builder: (_) => CommentsSheet(
        video: v,
        onAdded: () => setState(() => v.comments += 1),
        onRemoved: () =>
            setState(() => v.comments = (v.comments - 1).clamp(0, 1 << 30)),
        onReplyWithVideo: _replyWithVideo,
      ),
    );
  }

  /// Opens the camera to answer [c] with a video (creator only).
  Future<void> _replyWithVideo(FliqComment c) async {
    _player?.pause();
    final messenger = ScaffoldMessenger.of(context);
    final status = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => CameraScreen(
          replyTo: CommentReply(
            commentId: c.id,
            username: c.user.username,
            text: c.text,
          ),
        ),
      ),
    );
    // Queued posts say when they're done from the home screen.
    if (status == null || status == kPostQueued) return;
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          status == 'draft' ? 'Saved to your drafts.' : 'Reply posted!',
        ),
      ),
    );
  }

  void _openProfile() {
    _player?.pause();
    Navigator.of(context)
        .push(
          MaterialPageRoute<void>(
            builder: (_) => ProfileScreen(username: v.user.username),
          ),
        )
        .then((_) => _sync());
  }

  void _tapScreen() {
    if (!widget.isActive) {
      final slot = CinemaSlot.of(context);
      if (slot != null && slot.distance.abs() > 0.5) return slot.bringForward();
    }
    final at = _tapAt;
    if (!feedClean.value && v.photos.length > 1 && at != null) {
      // Photos turn by tapping the sides, as swiping goes to the next post.
      final to = _photo + (at < 1 / 3 ? -1 : 1);
      if (to >= 0 && to < v.photos.length) {
        _photoPages.animateToPage(
          to,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOut,
        );
      }
      return;
    }
    _togglePause();
  }

  @override
  Widget build(BuildContext context) {
    final slot = CinemaSlot.of(context);
    final pad = MediaQuery.paddingOf(context);
    final clean = feedClean.value;
    final page = Column(
      children: [
        SizedBox(height: pad.top + (clean ? 8 : slot?.topInset ?? 8)),
        Expanded(
          child: CinemaScreen(
            fill: clean,
            reflection: _mirrored(),
            child: _screen(clean),
          ),
        ),
        if (!clean) ...[
          const SizedBox(height: 12),
          CinemaFade(child: _details()),
        ],
        // Room for the tab bar when the feed draws under it.
        SizedBox(height: pad.bottom + 8),
      ],
    );
    if (slot != null) return page;
    return DecoratedBox(decoration: cinemaBackdrop, child: page);
  }

  /// The video itself with what belongs on the picture.
  Widget _screen(bool clean) => LayoutBuilder(
    builder: (context, box) => GestureDetector(
      onTapDown: (d) => _tapAt = d.localPosition.dx / box.maxWidth,
      onTap: _tapScreen,
      onDoubleTapDown: (d) => _lastDoubleTap = d.localPosition,
      onDoubleTap: _doubleTapLike,
      onLongPress: _openMore,
      child: Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: Color(0xFF0C0E10)),
          _media(),
          Center(
            child: AnimatedScale(
              scale: _userPaused ? 1 : 1.4,
              duration: const Duration(milliseconds: 160),
              child: AnimatedOpacity(
                opacity: _userPaused ? 1 : 0,
                duration: const Duration(milliseconds: 160),
                child: const Icon(
                  Icons.play_arrow_rounded,
                  size: 84,
                  color: Colors.white70,
                ),
              ),
            ),
          ),
          for (final h in _hearts)
            _HeartBurst(
              key: ValueKey(h.id),
              heart: h,
              onDone: () => setState(() => _hearts.remove(h)),
            ),
          CinemaFade(
            child: Stack(fit: StackFit.expand, children: _onPicture(clean)),
          ),
        ],
      ),
    ),
  );

  List<Widget> _onPicture(bool clean) => [
    if (!clean) const _BottomShade(),
    if (!clean && v.poll != null)
      Align(
        alignment: const Alignment(0, -0.35),
        child: PollSticker(
          poll: v.poll!,
          onVote: _vote,
          onAnswer: _openComments,
        ),
      ),
    if (!clean)
      Positioned(
        left: 14,
        right: 14,
        bottom: 22,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (v.captions.isNotEmpty && _player != null) _spokenLine(),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(child: _tags()),
                // The spinning record: opens the sound's page.
                if (!v.isPhoto)
                  Semantics(
                    button: true,
                    label: 'Sound',
                    child: GestureDetector(
                      key: const Key('rail_sound'),
                      behavior: HitTestBehavior.opaque,
                      onTap: _openSound,
                      child: Padding(
                        padding: const EdgeInsets.only(left: 8, top: 8),
                        child: _SoundDisc(
                          avatarUrl: v.user.avatarUrl,
                          name: v.user.displayName,
                          spinning: _wasPlaying,
                          size: 38,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    if (_showChoices && _story != null)
      Positioned(left: 14, right: 14, bottom: 84, child: _feedChoices(_story!)),
    if (!clean && _player != null)
      Positioned(
        left: 16,
        right: 16,
        bottom: 0,
        child: VideoProgressBar(player: _player!),
      ),
    if (!clean && v.photos.length > 1)
      Positioned(
        left: 20,
        right: 20,
        top: 12,
        child: IgnorePointer(
          child: Row(
            key: const Key('photo_marks'),
            children: [
              for (var i = 0; i < v.photos.length; i++)
                Expanded(
                  child: Container(
                    height: 3,
                    margin: const EdgeInsets.symmetric(horizontal: 2),
                    decoration: BoxDecoration(
                      color: i == _photo ? Colors.white : Colors.white38,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    if (!clean && !v.isPhoto)
      Positioned(
        right: 6,
        top: 6,
        child: IconButton(
          key: const Key('video_mute'),
          tooltip: feedMuted.value ? 'Sound on' : 'Sound off',
          onPressed: () => feedMuted.value = !feedMuted.value,
          icon: Icon(
            feedMuted.value
                ? Icons.volume_off_rounded
                : Icons.volume_up_rounded,
            color: Colors.white,
            shadows: const [Shadow(blurRadius: 6, color: Colors.black54)],
          ),
        ),
      ),
  ];

  /// Captions of what's being said, in time with the video.
  Widget _spokenLine() => IgnorePointer(
    child: ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: _player!,
      builder: (context, value, _) {
        final line = captionAt(
          v.captions,
          value.position.inMilliseconds / 1000,
        );
        if (line == null) return const SizedBox.shrink();
        return Container(
          key: const Key('live_caption'),
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.55),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            line,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
        );
      },
    ),
  );

  /// What the floor mirrors: the same picture, without buttons.
  Widget _mirrored() {
    final p = _player;
    if (p != null && p.value.isInitialized && p.value.aspectRatio <= 1.05) {
      return _filling(p);
    }
    final url = v.isPhoto
        ? (v.photos.isEmpty ? null : v.photos[_photo])
        : v.thumbnailUrl;
    return url == null ? const SizedBox() : _picture(url);
  }

  Widget _filling(VideoPlayerController p) => FittedBox(
    fit: BoxFit.cover,
    clipBehavior: Clip.hardEdge,
    child: SizedBox(
      width: p.value.size.width,
      height: p.value.size.height,
      child: VideoPlayer(p),
    ),
  );

  Widget _picture(String url) => Image.network(
    url,
    fit: BoxFit.cover,
    errorBuilder: (_, _, _) => const SizedBox(),
  );

  Widget _media() {
    if (v.isPhoto) {
      return PageView(
        controller: _photoPages,
        physics: const NeverScrollableScrollPhysics(),
        onPageChanged: (i) => setState(() => _photo = i),
        children: [for (final url in v.photos) _PhotoSlide(url: url)],
      );
    }
    final p = _player;
    if (p != null && p.value.isInitialized && p.value.aspectRatio > 1.05) {
      // Wide video: shown whole, with a Full screen button underneath.
      final wide = Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: AspectRatio(
                aspectRatio: p.value.aspectRatio,
                child: VideoPlayer(p),
              ),
            ),
            const SizedBox(height: 14),
            TextButton.icon(
              key: const Key('video_fullscreen'),
              onPressed: _openFullScreen,
              style: TextButton.styleFrom(
                foregroundColor: Colors.white,
                backgroundColor: Colors.white24,
                shape: const StadiumBorder(),
              ),
              icon: const Icon(Icons.fullscreen_rounded),
              label: const Text('Full screen'),
            ),
          ],
        ),
      );
      if (v.thumbnailUrl == null) return wide;
      return Stack(
        fit: StackFit.expand,
        children: [
          _picture(v.thumbnailUrl!),
          const ColoredBox(color: Color(0xB3000000)),
          wide,
        ],
      );
    }
    if (p != null && p.value.isInitialized) {
      return _filling(p);
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        if (v.thumbnailUrl != null) _picture(v.thumbnailUrl!),
        if (_failed)
          const Center(
            child: Text(
              "Couldn't play this video",
              style: TextStyle(color: Colors.white70),
            ),
          )
        else if (widget.isActive)
          const Center(
            child: CircularProgressIndicator(
              color: Colors.white54,
              strokeWidth: 2,
            ),
          ),
      ],
    );
  }

  /// Under the screen: who posted it and what they wrote, then the buttons.
  Widget _details() => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 6),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _author(),
        const SizedBox(height: 10),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _ActionButton(
              glyph: FliqGlyph.heart,
              filled: v.isLiked,
              color: v.isLiked ? FliqColors.like : Colors.white,
              count: v.likes,
              label: v.isLiked ? 'Unlike' : 'Like',
              onTap: _toggleLike,
              popKey: v.isLiked,
            ),
            if (v.allowComments)
              _ActionButton(
                glyph: FliqGlyph.comment,
                count: v.comments,
                label: 'Comments',
                onTap: _openComments,
              ),
            if (_canGift)
              _ActionButton(
                key: const Key('action_gift'),
                glyph: FliqGlyph.gift,
                label: 'Gift',
                onTap: () => showVideoGiftSheet(context, v.id),
              ),
            _ActionButton(
              glyph: FliqGlyph.bookmark,
              filled: v.isSaved,
              count: v.saves,
              label: v.isSaved ? 'Unsave' : 'Save',
              onTap: _toggleSave,
            ),
            _ActionButton(
              glyph: FliqGlyph.share,
              count: v.shares,
              label: 'Share',
              onTap: _share,
            ),
            _ActionButton(
              glyph: FliqGlyph.more,
              label: 'More',
              onTap: _openMore,
            ),
          ],
        ),
      ],
    ),
  );

  bool get _canGift => !_isOwn && v.status == 'published';

  Widget _author() => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      GestureDetector(
        onTap: _openProfile,
        child: Avatar(
          url: v.user.avatarUrl,
          name: v.user.displayName,
          size: 44,
          verified: v.user.isVerified,
        ),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Flexible(
                  child: GestureDetector(
                    onTap: _openProfile,
                    child: Text(
                      '@${v.user.username}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                        fontSize: 16,
                      ),
                    ),
                  ),
                ),
                if (v.promoted) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white24,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: const Text(
                      'PROMOTED',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ],
            ),
            // Two lines are always kept free, so screens stand level. A long
            // caption that's been opened scrolls.
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 37, maxHeight: 160),
              child: SingleChildScrollView(
                child: CaptionText(
                  v.caption,
                  onHashtag: _openHashtag,
                  onMention: _openMention,
                  style: const TextStyle(
                    color: Color(0xFFC9CED3),
                    fontSize: 14,
                    height: 1.3,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      if (!_isOwn) ...[
        const SizedBox(width: 10),
        GestureDetector(
          key: const Key('caption_follow'),
          onTap: v.isFollowingAuthor ? null : _follow,
          child: Container(
            margin: const EdgeInsets.only(top: 4),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(FliqSizes.pill),
              color: v.isFollowingAuthor ? Colors.transparent : Colors.white,
              border: Border.all(
                color: v.isFollowingAuthor ? Colors.white30 : Colors.white,
              ),
            ),
            child: Text(
              v.isFollowingAuthor ? 'Following' : 'Follow',
              style: TextStyle(
                color: v.isFollowingAuthor ? Colors.white70 : Colors.black,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ],
    ],
  );

  void _push(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  void _openHashtag(String tag) => _push(
    VideoListScreen(title: '#$tag', load: (api) => api.hashtagVideos(tag)),
  );

  void _openMention(String username) =>
      _push(ProfileScreen(username: username));

  void _openLocation() {
    final place = v.location!;
    _push(
      VideoListScreen(title: place, load: (api) => api.locationVideos(place)),
    );
  }

  /// Opens the sound's page. A video with its own audio gets an
  /// "Original sound" page made the first time someone taps it.
  Future<void> _openSound() async {
    var id = v.soundId ?? _originalSoundId;
    if (id == null) {
      try {
        id = await _api.originalSound(v.id);
        _originalSoundId = id;
      } on ApiException catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(e.message)));
        }
        return;
      }
    }
    if (!mounted) return;
    final soundId = id;
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => SoundScreen(soundId: soundId)),
    );
  }

  Widget _feedChoices(ChoiceStory story) {
    final choices = story.choicesFrom(v.id);
    if (choices.isEmpty) return const SizedBox.shrink();
    return Container(
      key: const Key('feed_choices'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white24),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'What happens next?',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          for (final c in choices)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: OutlinedButton(
                key: Key('feed_choice_${c.id}'),
                onPressed: () => _pickInFeed(c),
                child: Text(c.label),
              ),
            ),
        ],
      ),
    );
  }

  /// Small labels on the picture: portals, story, place, playlist, sound.
  Widget _tags() {
    const shadow = [Shadow(blurRadius: 4, color: Colors.black54)];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        VideoPortals(videoId: v.id, active: widget.isActive),
        if (v.replyTo != null) ...[
          _ReplyToBubble(replyTo: v.replyTo!),
          const SizedBox(height: 8),
        ],
        if (v.choiceCount > 0 && !_showChoices) ...[
          GestureDetector(
            key: const Key('choice_chip'),
            onTap: _openStory,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.call_split_rounded, size: 16, color: Colors.black),
                  SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      'Interactive · you choose',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.black,
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
        if (v.location != null && v.location!.isNotEmpty) ...[
          const SizedBox(height: 6),
          GestureDetector(
            key: const Key('caption_location'),
            behavior: HitTestBehavior.opaque,
            onTap: _openLocation,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.place, size: 14, color: Colors.white),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      v.location!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
        if (v.playlist != null) ...[
          const SizedBox(height: 6),
          GestureDetector(
            key: const Key('caption_playlist'),
            behavior: HitTestBehavior.opaque,
            onTap: () {
              _player?.pause();
              openPlaylist(context, v.playlist!.id, playingId: v.id).then((_) {
                if (mounted) _sync();
              });
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.playlist_play_rounded, size: 16),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      'Playlist · ${v.playlist!.name}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                  const Icon(Icons.chevron_right_rounded, size: 16),
                ],
              ),
            ),
          ),
        ],
        if (v.soundTitle != null) ...[
          const SizedBox(height: 8),
          GestureDetector(
            key: const Key('caption_sound'),
            behavior: HitTestBehavior.opaque,
            onTap: _openSound,
            child: Row(
              children: [
                const Icon(
                  Icons.music_note_rounded,
                  size: 15,
                  color: Colors.white,
                  shadows: shadow,
                ),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    v.soundTitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      shadows: shadow,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

/// A button under the video: a thin icon with its count, or its name while
/// nobody has used it yet.
class _ActionButton extends StatelessWidget {
  const _ActionButton({
    super.key,
    required this.glyph,
    required this.label,
    required this.onTap,
    this.count,
    this.color = Colors.white,
    this.filled = false,
    this.popKey,
  });
  final FliqGlyph glyph;
  final String label;
  final VoidCallback onTap;
  final int? count;
  final Color color;
  final bool filled;

  /// When this changes to true the icon pops (used for likes).
  final bool? popKey;

  @override
  Widget build(BuildContext context) {
    Widget i = FliqIcon(glyph, size: 26, color: color, filled: filled);
    if (popKey == true) {
      i = TweenAnimationBuilder<double>(
        key: const ValueKey('liked'),
        tween: Tween(begin: 0.6, end: 1),
        duration: const Duration(milliseconds: 380),
        curve: Curves.elasticOut,
        builder: (context, s, child) => Transform.scale(scale: s, child: child),
        child: i,
      );
    }
    final n = count ?? 0;
    return Expanded(
      child: Semantics(
        button: true,
        label: label,
        child: GestureDetector(
          onTap: onTap,
          behavior: HitTestBehavior.opaque,
          child: Column(
            children: [
              SizedBox(height: 34, child: Center(child: i)),
              const SizedBox(height: 2),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  n > 0 ? formatCount(n) : label,
                  semanticsLabel: n > 0 ? null : '',
                  maxLines: 1,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BottomShade extends StatelessWidget {
  const _BottomShade();

  @override
  Widget build(BuildContext context) {
    return const IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            stops: [0.55, 1],
            colors: [Colors.transparent, Colors.black54],
          ),
        ),
      ),
    );
  }
}

class _Heart {
  _Heart(this.id, this.at, this.tilt);
  final int id;
  final Offset at;
  final double tilt;
}

/// The heart that pops where you double-tap, then floats up and fades.
class _HeartBurst extends StatelessWidget {
  const _HeartBurst({super.key, required this.heart, required this.onDone});

  final _Heart heart;
  final VoidCallback onDone;

  static const size = 110.0;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: heart.at.dx - size / 2,
      top: heart.at.dy - size / 2,
      child: IgnorePointer(
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          duration: const Duration(milliseconds: 850),
          onEnd: onDone,
          builder: (context, t, child) {
            final scale = t < 0.3
                ? Curves.easeOutBack.transform(t / 0.3) * 1.15
                : 1.15 - 0.15 * ((t - 0.3) / 0.7);
            final rise = t < 0.55 ? 0.0 : -60 * ((t - 0.55) / 0.45);
            final opacity = t < 0.6 ? 1.0 : 1 - (t - 0.6) / 0.4;
            return Transform.translate(
              offset: Offset(0, rise),
              child: Transform.rotate(
                angle: heart.tilt,
                child: Opacity(
                  opacity: opacity.clamp(0.0, 1.0),
                  child: Transform.scale(scale: scale, child: child),
                ),
              ),
            );
          },
          child: ShaderMask(
            blendMode: BlendMode.srcIn,
            shaderCallback: (r) => const LinearGradient(
              colors: [FliqColors.like, FliqColors.pink],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ).createShader(r),
            child: const Icon(
              Icons.favorite,
              size: size,
              shadows: [Shadow(blurRadius: 12, color: Colors.black38)],
            ),
          ),
        ),
      ),
    );
  }
}

/// The record that spins while the video plays, with the creator's photo.
class _SoundDisc extends StatefulWidget {
  const _SoundDisc({
    required this.avatarUrl,
    required this.name,
    required this.spinning,
    this.size = 16,
  });

  final String? avatarUrl;
  final String name;
  final bool spinning;
  final double size;

  @override
  State<_SoundDisc> createState() => _SoundDiscState();
}

class _SoundDiscState extends State<_SoundDisc>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 5),
  );

  @override
  void initState() {
    super.initState();
    if (widget.spinning) _c.repeat();
  }

  @override
  void didUpdateWidget(_SoundDisc old) {
    super.didUpdateWidget(old);
    if (widget.spinning && !_c.isAnimating) _c.repeat();
    if (!widget.spinning && _c.isAnimating) _c.stop();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RotationTransition(
      turns: _c,
      child: Container(
        width: widget.size,
        height: widget.size,
        padding: EdgeInsets.all(widget.size / 10),
        decoration: const BoxDecoration(
          shape: BoxShape.circle,
          gradient: SweepGradient(
            colors: [
              Color(0xFF1A1A22),
              Color(0xFF3A3A44),
              Color(0xFF1A1A22),
              Color(0xFF3A3A44),
              Color(0xFF1A1A22),
            ],
          ),
        ),
        child: Avatar(
          url: widget.avatarUrl,
          name: widget.name,
          size: widget.size * 0.8,
        ),
      ),
    );
  }
}

/// "Reply to @name's comment" card over a video made to answer a comment.
class _ReplyToBubble extends StatelessWidget {
  const _ReplyToBubble({required this.replyTo});
  final VideoReplyTo replyTo;

  @override
  Widget build(BuildContext context) => Container(
    key: const Key('video_reply_to'),
    constraints: const BoxConstraints(maxWidth: 260),
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          "Reply to @${replyTo.username}'s comment",
          style: const TextStyle(
            color: Colors.black54,
            fontSize: 11,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          replyTo.text,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: Colors.black,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    ),
  );
}

/// Thin bar at the bottom showing how far the video has played.
/// Drag along it to jump to another moment.
class VideoProgressBar extends StatefulWidget {
  const VideoProgressBar({super.key, required this.player});
  final VideoPlayerController player;

  @override
  State<VideoProgressBar> createState() => _VideoProgressBarState();
}

class _VideoProgressBarState extends State<VideoProgressBar> {
  double? _dragging; // 0..1 while the finger is on the bar

  void _seekTo(double dx, double width) {
    final f = (dx / width).clamp(0.0, 1.0);
    setState(() => _dragging = f);
  }

  void _commit() {
    final f = _dragging;
    final total = widget.player.value.duration;
    if (f != null && total > Duration.zero) {
      widget.player.seekTo(total * f);
    }
    setState(() => _dragging = null);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) => GestureDetector(
        key: const Key('video_progress'),
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: (d) => _seekTo(d.localPosition.dx, box.maxWidth),
        onHorizontalDragUpdate: (d) =>
            _seekTo(d.localPosition.dx, box.maxWidth),
        onHorizontalDragEnd: (_) => _commit(),
        onTapUp: (d) {
          _seekTo(d.localPosition.dx, box.maxWidth);
          _commit();
        },
        child: SizedBox(
          height: 18,
          child: ValueListenableBuilder<VideoPlayerValue>(
            valueListenable: widget.player,
            builder: (context, value, _) {
              final total = value.duration.inMilliseconds;
              final played =
                  _dragging ??
                  (total <= 0 ? 0.0 : value.position.inMilliseconds / total);
              final thick = _dragging != null;
              return Stack(
                alignment: Alignment.bottomLeft,
                children: [
                  if (thick)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 24,
                      child: Text(
                        '${_clock(value.duration * played)} / '
                        '${_clock(value.duration)}',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          shadows: [Shadow(blurRadius: 6)],
                        ),
                      ),
                    ),
                  Container(height: thick ? 4 : 2, color: Colors.white24),
                  FractionallySizedBox(
                    widthFactor: played.clamp(0.0, 1.0),
                    child: Container(
                      key: const Key('video_progress_fill'),
                      height: thick ? 4 : 2,
                      color: Colors.white,
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

String _clock(Duration d) {
  final s = d.inSeconds;
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

/// Plays a wide video sideways across the whole screen. Tap to show the
/// controls; the back button or the close button returns to the feed.
class FullScreenVideo extends StatefulWidget {
  const FullScreenVideo({super.key, required this.player});
  final VideoPlayerController player;

  @override
  State<FullScreenVideo> createState() => _FullScreenVideoState();
}

class _FullScreenVideoState extends State<FullScreenVideo> {
  bool _controls = true;

  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    widget.player.play();
  }

  @override
  void dispose() {
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.player;
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _controls = !_controls),
        onDoubleTap: () => p.value.isPlaying ? p.pause() : p.play(),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Center(
              child: AspectRatio(
                aspectRatio: p.value.aspectRatio,
                child: VideoPlayer(p),
              ),
            ),
            if (_controls) ...[
              Positioned(
                top: 8,
                left: 8,
                child: SafeArea(
                  child: IconButton(
                    key: const Key('fullscreen_close'),
                    tooltip: 'Exit full screen',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.fullscreen_exit_rounded, size: 30),
                  ),
                ),
              ),
              Positioned(
                left: 16,
                right: 16,
                bottom: 12,
                child: SafeArea(child: VideoProgressBar(player: p)),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// One photo of a photo post, shown whole (not cropped and blown up to fill
/// the screen), over a blurred copy of itself, like TikTok.
class _PhotoSlide extends StatelessWidget {
  const _PhotoSlide({required this.url});
  final String url;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        ImageFiltered(
          imageFilter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
          child: Image.network(
            url,
            fit: BoxFit.cover,
            filterQuality: FilterQuality.low,
            errorBuilder: (_, _, _) => const ColoredBox(color: Colors.black),
          ),
        ),
        const ColoredBox(color: Color(0x33000000)),
        Image.network(
          url,
          fit: BoxFit.contain,
          filterQuality: FilterQuality.high,
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
        ),
      ],
    );
  }
}
