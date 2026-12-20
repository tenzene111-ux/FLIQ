import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/auth/auth_state.dart';
import '../../core/data/fliq_api.dart';
import '../../core/data/voice_api.dart';
import '../../core/models/capsule.dart';
import '../../core/models/inbox.dart';
import '../../core/models/voice.dart';
import '../../core/networking/api_exception.dart';
import '../../core/realtime/live_updates.dart';
import '../../core/ui/fliq_icons.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/safety.dart';
import '../create/voice.dart';
import '../feed/format.dart';
import '../future/new_capsule_screen.dart';
import '../profile/profile_screen.dart';
import '../calls/call_screen.dart';
import '../voice/call_translate_ui.dart'
    show languageName, showTranslateProblem;
import 'chat_widgets.dart';
import 'inbox_organise.dart';

/// One conversation, Telegram style: photos, videos and voice messages,
/// swipe to reply, reactions, edit and delete, read ticks, "typing…" and
/// "online / last seen". New messages appear the moment they're sent when
/// live updates work; otherwise the screen checks every few seconds.
class ChatScreen extends StatefulWidget {
  const ChatScreen({
    super.key,
    required this.conversationId,
    required this.title,
    this.username,
    this.avatarUrl,
    this.isGroup = false,
    this.isSaved = false,
  });

  final String conversationId;
  final String title;
  final bool isGroup;

  /// Your private "Saved Messages" chat.
  final bool isSaved;

  /// The other person in a one-to-one chat (opens their profile).
  final String? username;
  final String? avatarUrl;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  List<ChatMessage> _messages = [];
  ChatDetails _details = const ChatDetails();
  late String _title = widget.title;

  /// A message to flash after jumping to it from search or the pinned bar.
  String? _highlightId;
  final _bubbleKeys = <String, GlobalKey>{};

  /// FLIQ VOICE BRIDGE: messages translated (or written out) by AI.
  final _translations = <String, MessageTranslation>{};
  final _translating = <String>{};
  List<ScheduledItem> _scheduled = [];
  bool _loading = true;
  bool _sending = false;
  bool _hasMore = false;
  bool _loadingOlder = false;
  bool _typing = false;
  String? _error;
  ChatMessage? _replyTo;
  ChatMessage? _editing;
  StreamSubscription<LiveSignal>? _sub;
  Timer? _timer;
  Timer? _typingTimer;
  DateTime _lastLoad = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastTypingSent = DateTime.fromMillisecondsSinceEpoch(0);

  // Voice messages: hold the mic to record, let go to send.
  VoiceRecorder? _recorder;
  DateTime? _recordingSince;
  Timer? _recordTick;

  FliqApi get _api => context.read<FliqApi>();

  @override
  void initState() {
    super.initState();
    _input.addListener(_onTextChanged);
    _scroll.addListener(_onScroll);
    _load();
    _loadDetails();
    _loadScheduled();
    final live = context.read<LiveUpdates?>();
    _sub = live?.signals.listen((s) {
      if (s.conversationId != widget.conversationId) return;
      if (s.event == 'message') _load();
      if (s.event == 'read') _loadDetails();
    });
    // Backup check: every 5 s without live updates, every 30 s with them.
    _timer = Timer.periodic(const Duration(seconds: 5), (_) {
      final wait = (live?.live ?? false) ? 30 : 5;
      if (DateTime.now().difference(_lastLoad).inSeconds >= wait - 1) {
        _load();
        _loadDetails();
      }
    });
    // "typing…" lasts a few seconds, so check often while the chat is open.
    if (widget.username != null) {
      _typingTimer = Timer.periodic(
        const Duration(seconds: 3),
        (_) => _checkTyping(),
      );
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    _timer?.cancel();
    _typingTimer?.cancel();
    _recordTick?.cancel();
    _recorder?.dispose();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onTextChanged() {
    setState(() {}); // mic <-> send button
    if (_input.text.isEmpty || _editing != null) return;
    if (DateTime.now().difference(_lastTypingSent).inSeconds < 3) return;
    _lastTypingSent = DateTime.now();
    _api.sendTyping(widget.conversationId).catchError((Object _) {});
  }

  void _onScroll() {
    // The list is reversed: the top (older messages) is the far end.
    if (_hasMore &&
        !_loadingOlder &&
        _scroll.position.pixels > _scroll.position.maxScrollExtent - 300) {
      _loadOlder();
    }
  }

  Future<void> _checkTyping() async {
    try {
      final typing = await _api.isTyping(widget.conversationId);
      if (mounted && typing != _typing) setState(() => _typing = typing);
    } catch (_) {}
  }

  Future<void> _loadScheduled() async {
    try {
      final items = await _api.scheduledMessages(widget.conversationId);
      if (mounted) setState(() => _scheduled = items);
    } catch (_) {}
  }

  /// Hold the send button: pick when the message goes out.
  Future<void> _schedule() async {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    final now = DateTime.now();
    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: const Color(0xFF15151D),
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.all(14),
              child: Text(
                'Send later',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
              ),
            ),
            ListTile(
              key: const Key('schedule_1h'),
              leading: const Icon(Icons.schedule_rounded),
              title: const Text('In 1 hour'),
              onTap: () => Navigator.of(sheet).pop('1h'),
            ),
            ListTile(
              key: const Key('schedule_tomorrow'),
              leading: const Icon(Icons.wb_sunny_outlined),
              title: const Text('Tomorrow at 9:00'),
              onTap: () => Navigator.of(sheet).pop('tomorrow'),
            ),
            ListTile(
              key: const Key('schedule_pick'),
              leading: const Icon(Icons.event_rounded),
              title: const Text('Pick date and time'),
              onTap: () => Navigator.of(sheet).pop('pick'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || choice == null) return;
    DateTime? when;
    if (choice == '1h') when = now.add(const Duration(hours: 1));
    if (choice == 'tomorrow') {
      when = DateTime(now.year, now.month, now.day + 1, 9);
    }
    if (choice == 'pick') {
      final day = await showDatePicker(
        context: context,
        firstDate: now,
        lastDate: now.add(const Duration(days: 365)),
        initialDate: now,
      );
      if (day == null || !mounted) return;
      final time = await showTimePicker(
        context: context,
        initialTime: TimeOfDay.fromDateTime(now.add(const Duration(hours: 1))),
      );
      if (time == null || !mounted) return;
      when = DateTime(day.year, day.month, day.day, time.hour, time.minute);
    }
    if (when == null) return;
    try {
      final item = await _api.scheduleMessage(
        widget.conversationId,
        text,
        when,
      );
      if (!mounted) return;
      _input.clear();
      setState(
        () =>
            _scheduled = [..._scheduled, item]
              ..sort((a, b) => a.sendAt.compareTo(b.sendAt)),
      );
      _toast('Scheduled for ${dayLabel(when)} at ${clockTime(when)}');
    } on ApiException catch (e) {
      _toast(e.message);
    }
  }

  Future<void> _openScheduled() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF15151D),
      builder: (sheet) => StatefulBuilder(
        builder: (sheet, setSheet) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheet).height * 0.7,
            ),
            child: ListView(
              shrinkWrap: true,
              children: [
                const Padding(
                  padding: EdgeInsets.all(14),
                  child: Text(
                    'Scheduled messages',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                  ),
                ),
                for (final item in _scheduled)
                  ListTile(
                    key: Key('scheduled_${item.id}'),
                    title: Text(
                      item.text,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      '${dayLabel(item.sendAt)} at ${clockTime(item.sendAt)}',
                    ),
                    trailing: IconButton(
                      key: Key('cancel_${item.id}'),
                      tooltip: 'Cancel',
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () async {
                        try {
                          await _api.cancelScheduled(item.id);
                          if (!mounted) return;
                          setState(
                            () => _scheduled = _scheduled
                                .where((x) => x.id != item.id)
                                .toList(),
                          );
                          setSheet(() {});
                          if (_scheduled.isEmpty && sheet.mounted) {
                            Navigator.of(sheet).pop();
                          }
                        } on ApiException catch (e) {
                          _toast(e.message);
                        }
                      },
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static const _timerChoices = <int?, String>{
    null: 'Off',
    60: '1 minute',
    3600: '1 hour',
    86400: '1 day',
    604800: '1 week',
  };

  /// Auto-delete: new messages disappear for everyone after this long.
  Future<void> _chooseTimer() async {
    final current = _details.autoDeleteSeconds;
    final picked = await showModalBottomSheet<(int?,)>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF15151D),
      builder: (sheet) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 14, 16, 4),
                child: Text(
                  'Auto-delete messages',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                ),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  'New messages in this chat disappear for everyone after:',
                  style: TextStyle(color: Colors.white60),
                ),
              ),
              for (final e in _timerChoices.entries)
                ListTile(
                  key: Key('timer_${e.key ?? 'off'}'),
                  title: Text(e.value),
                  trailing: e.key == current
                      ? const Icon(Icons.check_rounded, color: FliqColors.cyan)
                      : null,
                  onTap: () => Navigator.of(sheet).pop((e.key,)),
                ),
            ],
          ),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    final seconds = picked.$1;
    try {
      await _api.setAutoDelete(widget.conversationId, seconds);
      if (!mounted) return;
      setState(
        () => _details = seconds == null
            ? _details.copyWith(clearAutoDelete: true)
            : _details.copyWith(autoDeleteSeconds: seconds),
      );
      _toast(
        seconds == null
            ? 'Auto-delete is off'
            : 'New messages disappear after ${_timerChoices[seconds]}',
      );
    } on ApiException catch (e) {
      _toast(e.message);
    }
  }

  Future<void> _loadDetails() async {
    try {
      final d = await _api.chatDetails(widget.conversationId);
      if (mounted) {
        setState(() {
          _details = d;
          if (d.isGroup && d.name != null) _title = d.name!;
        });
      }
    } catch (_) {}
  }

  Future<void> _load() async {
    _lastLoad = DateTime.now();
    try {
      final (page, hasMore) = await _api.messagePage(widget.conversationId);
      if (!mounted) return;
      final hadNew =
          page.isNotEmpty &&
          (_messages.isEmpty || page.last.id != _messages.last.id);
      setState(() {
        // Keep older messages already loaded above this page.
        final older = page.isEmpty
            ? <ChatMessage>[]
            : _messages
                  .where((m) => m.createdAt.isBefore(page.first.createdAt))
                  .toList();
        _messages = [...older, ...page];
        if (older.isEmpty) _hasMore = hasMore;
        _loading = false;
        _error = null;
        if (hadNew) _typing = false;
      });
      if (hadNew) {
        await _api.markConversationRead(widget.conversationId);
        if (mounted) context.read<LiveUpdates?>()?.refreshCounts();
      }
    } on ApiException catch (e) {
      if (mounted && _loading) {
        setState(() {
          _loading = false;
          _error = e.message;
        });
      }
    }
  }

  Future<void> _loadOlder() async {
    if (_messages.isEmpty) return;
    setState(() => _loadingOlder = true);
    try {
      final (older, hasMore) = await _api.messagePage(
        widget.conversationId,
        before: _messages.first.createdAt,
      );
      if (!mounted) return;
      setState(() {
        _messages = [...older, ..._messages];
        _hasMore = hasMore;
      });
    } catch (_) {
    } finally {
      if (mounted) setState(() => _loadingOlder = false);
    }
  }

  void _toast(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty || _sending) return;
    final editing = _editing;
    setState(() => _sending = true);
    try {
      if (editing != null) {
        final updated = await _api.editMessage(editing.id, text);
        if (!mounted) return;
        _input.clear();
        setState(() {
          final i = _messages.indexWhere((m) => m.id == editing.id);
          if (i >= 0) _messages[i] = updated;
          _editing = null;
        });
        return;
      }
      final message = await _api.sendMessage(
        widget.conversationId,
        text,
        replyToId: _replyTo?.id,
      );
      if (!mounted) return;
      _input.clear();
      setState(() {
        _replyTo = null;
        if (!_messages.any((m) => m.id == message.id)) _messages.add(message);
      });
    } on ApiException catch (e) {
      _toast(e.message);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// Uploads a photo, video or voice note and sends it.
  Future<void> _sendFile(String path, {String caption = ''}) async {
    setState(() => _sending = true);
    try {
      final file = await uploadFileFromPath(path);
      final (url, type) = await _api.uploadChatMedia(file);
      final message = await _api.sendMessage(
        widget.conversationId,
        caption,
        type: type,
        mediaUrl: url,
        replyToId: _replyTo?.id,
      );
      if (!mounted) return;
      setState(() {
        _replyTo = null;
        if (!_messages.any((m) => m.id == message.id)) _messages.add(message);
      });
    } on ApiException catch (e) {
      _toast(
        e.statusCode == 404
            ? 'Sending photos and voice messages isn\'t switched on yet.'
            : e.message,
      );
    } catch (_) {
      _toast("That didn't send. Try again.");
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _attach() async {
    final picked = await chatMediaPickerOf(context)();
    if (picked == null || !mounted) return;
    await _sendFile(picked.path, caption: _input.text.trim());
    if (mounted) _input.clear();
  }

  Future<void> _startRecording() async {
    if (_recorder != null || _sending) return;
    final recorder = voiceRecorderOf(context);
    final path = await chatTempPath(
      'voice-${DateTime.now().millisecondsSinceEpoch}.m4a',
    );
    final ok = await recorder.start(path);
    if (!mounted) return;
    if (!ok) {
      await recorder.dispose();
      _toast(
        'Allow the microphone in your phone settings to send voice messages.',
      );
      return;
    }
    setState(() {
      _recorder = recorder;
      _recordingSince = DateTime.now();
    });
    _recordTick = Timer.periodic(
      const Duration(milliseconds: 500),
      (_) => mounted ? setState(() {}) : null,
    );
  }

  Future<void> _stopRecording({bool send = true}) async {
    final recorder = _recorder;
    if (recorder == null) return;
    final started = _recordingSince ?? DateTime.now();
    _recordTick?.cancel();
    setState(() {
      _recorder = null;
      _recordingSince = null;
    });
    final path = await recorder.stop();
    await recorder.dispose();
    if (!send || path == null) return;
    if (DateTime.now().difference(started).inMilliseconds < 700) {
      _toast('Hold the mic to record, let go to send.');
      return;
    }
    if (await File(path).exists()) await _sendFile(path);
  }

  Future<void> _react(ChatMessage m, String emoji) async {
    try {
      final updated = await _api.reactToMessage(m.id, emoji);
      if (!mounted) return;
      setState(() {
        final i = _messages.indexWhere((x) => x.id == m.id);
        if (i >= 0) _messages[i] = updated;
      });
    } on ApiException catch (e) {
      _toast(e.message);
    }
  }

  Future<void> _openMenu(ChatMessage m, bool mine) async {
    final choice = await showMessageMenu(
      context,
      message: m,
      mine: mine,
      canPin: _details.canPinMessages,
      isPinned: _details.pinnedMessage?.id == m.id,
    );
    if (!mounted || choice == null) return;
    if (choice is String) return _react(m, choice);
    switch (choice as MessageAction) {
      case MessageAction.reply:
        setState(() {
          _replyTo = m;
          _editing = null;
        });
      case MessageAction.copy:
        await copyMessage(context, m);
      case MessageAction.translate:
        await _translate(m);
      case MessageAction.forward:
        await forwardMessage(context, m);
      case MessageAction.pin:
      case MessageAction.unpin:
        final pin = choice == MessageAction.pin;
        try {
          await _api.pinMessage(widget.conversationId, pin ? m.id : null);
          if (!mounted) return;
          setState(
            () => _details = pin
                ? _details.copyWith(pinnedMessage: m)
                : _details.copyWith(clearPinnedMessage: true),
          );
          _toast(pin ? 'Pinned' : 'Unpinned');
        } on ApiException catch (e) {
          _toast(e.message);
        }
      case MessageAction.edit:
        setState(() {
          _editing = m;
          _replyTo = null;
          _input.text = m.text ?? '';
        });
      case MessageAction.delete:
        try {
          await _api.deleteMessage(m.id);
          if (mounted) {
            setState(() {
              m.isDeleted = true;
              m.text = null;
            });
          }
        } on ApiException catch (e) {
          _toast(e.message);
        }
      case MessageAction.report:
        await showReportSheet(
          context,
          targetType: 'message',
          targetId: m.id,
          title: 'Report message',
        );
    }
  }

  Future<void> _translate(ChatMessage m) async {
    if (_translating.contains(m.id)) return;
    setState(() => _translating.add(m.id));
    try {
      final t = await _api.translateMessage(m.id);
      if (mounted) setState(() => _translations[m.id] = t);
    } on ApiException catch (e) {
      if (mounted) await showTranslateProblem(context, e);
    } catch (_) {
      _toast("Couldn't translate that message.");
    } finally {
      if (mounted) setState(() => _translating.remove(m.id));
    }
  }

  Widget _translationOf(ChatMessage m, bool mine) {
    final t = _translations[m.id];
    final busy = _translating.contains(m.id);
    if (t == null && !busy) return const SizedBox.shrink();
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        key: Key('msg_translation_${m.id}'),
        constraints: const BoxConstraints(maxWidth: 300),
        margin: const EdgeInsets.only(top: 3, bottom: 4, left: 6, right: 6),
        padding: const EdgeInsets.fromLTRB(10, 7, 10, 8),
        decoration: BoxDecoration(
          color: const Color(0xFF141422),
          border: Border.all(color: FliqColors.cyan.withValues(alpha: 0.35)),
          borderRadius: BorderRadius.circular(12),
        ),
        child: t == null
            ? const Text(
                'Translating…',
                style: TextStyle(fontSize: 12, color: Colors.white60),
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (t.transcript != null) ...[
                    Text(
                      '“${t.transcript}”',
                      style: const TextStyle(
                        fontSize: 13,
                        color: Colors.white70,
                      ),
                    ),
                    const SizedBox(height: 4),
                  ],
                  Text(t.text, style: const TextStyle(fontSize: 14)),
                  const SizedBox(height: 4),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.translate_rounded,
                        size: 12,
                        color: FliqColors.cyan,
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          t.fromLang == null || t.fromLang == t.lang
                              ? 'AI translation'
                              : 'AI translation · from ${languageName(t.fromLang!)}',
                          style: const TextStyle(
                            fontSize: 11,
                            color: Colors.white60,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
      ),
    );
  }

  Future<void> _openChatMenu(String? myId) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                key: const Key('chat_search'),
                leading: const Icon(Icons.search_rounded),
                title: const Text('Search in chat'),
                onTap: () => Navigator.of(sheet).pop('search'),
              ),
              if (!widget.isSaved && (!widget.isGroup || _details.canManage))
                ListTile(
                  key: const Key('chat_timer'),
                  leading: const Icon(Icons.timer_outlined),
                  title: const Text('Auto-delete messages'),
                  trailing: Text(
                    _timerChoices[_details.autoDeleteSeconds] ?? 'Off',
                    style: const TextStyle(color: Colors.white54),
                  ),
                  onTap: () => Navigator.of(sheet).pop('timer'),
                ),
              if (widget.isGroup)
                ListTile(
                  key: const Key('chat_group_info'),
                  leading: const Icon(Icons.group_outlined),
                  title: Text(
                    _details.isChannel ? 'Channel info' : 'Group info',
                  ),
                  onTap: () => Navigator.of(sheet).pop('group'),
                ),
              if (!widget.isSaved)
                ListTile(
                  key: const Key('chat_mute'),
                  leading: Icon(
                    _details.muted
                        ? Icons.notifications_active_outlined
                        : Icons.notifications_off_outlined,
                  ),
                  title: Text(_details.muted ? 'Unmute' : 'Mute notifications'),
                  onTap: () => Navigator.of(sheet).pop('mute'),
                ),
              if (widget.username != null)
                ListTile(
                  key: const Key('chat_capsule'),
                  leading: const Icon(Icons.hourglass_top_rounded),
                  title: const Text('Send a time capsule'),
                  subtitle: const Text(
                    'For a birthday, a new year, or any date to come',
                  ),
                  onTap: () => Navigator.of(sheet).pop('capsule'),
                ),
              if (widget.username != null)
                ListTile(
                  key: const Key('chat_safety'),
                  leading: const Icon(Icons.shield_outlined),
                  title: const Text('Report or block'),
                  onTap: () => Navigator.of(sheet).pop('safety'),
                ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'search') {
      final id = await Navigator.of(context).push<String>(
        MaterialPageRoute(
          builder: (_) => MessageSearchScreen(
            conversationId: widget.conversationId,
            chatTitle: _title,
          ),
        ),
      );
      if (id != null && mounted) _jumpTo(id);
      return;
    }
    if (choice == 'group') return _openGroupInfo();
    if (choice == 'capsule') {
      final made = await Navigator.of(context).push<TimeCapsule>(
        MaterialPageRoute(
          builder: (_) => NewCapsuleScreen(
            people: {widget.username!.toLowerCase(): CapsuleRole.recipient},
          ),
        ),
      );
      if (made != null && mounted) {
        _toast(
          'Sealed. @${widget.username} gets it in ${timeUntil(made.unlockAt)}.',
        );
      }
      return;
    }
    if (choice == 'timer') return _chooseTimer();
    if (choice == 'mute') {
      try {
        final muted = await _api.muteChat(
          widget.conversationId,
          !_details.muted,
        );
        if (!mounted) return;
        setState(() => _details = _details.copyWith(muted: muted));
        _toast(muted ? 'Muted' : 'Unmuted');
      } on ApiException catch (e) {
        _toast(e.message);
      }
    } else {
      await _openSafety(myId);
    }
  }

  /// Report or block the other person in a one-to-one chat.
  Future<void> _openSafety(String? myId) async {
    final username = widget.username!;
    var otherId = _details.otherUserId;
    if (otherId == null) {
      for (final m in _messages) {
        if (m.sender.id != myId) {
          otherId = m.sender.id;
          break;
        }
      }
    }
    if (otherId == null) {
      if (await confirmBlock(context, username) && mounted) {
        Navigator.of(context).pop();
      }
      return;
    }
    await showUserSafetySheet(
      context,
      userId: otherId,
      username: username,
      onBlocked: () {
        if (mounted) Navigator.of(context).pop();
      },
    );
  }

  Future<void> _answerRequest(bool accept) async {
    try {
      if (accept) {
        await _api.acceptChat(widget.conversationId);
        if (!mounted) return;
        setState(() => _details = _details.copyWith(isRequest: false));
      } else {
        await _api.declineChat(widget.conversationId);
        if (mounted) Navigator.of(context).pop();
      }
      if (mounted) context.read<LiveUpdates?>()?.refreshCounts();
    } on ApiException catch (e) {
      _toast(e.message);
    }
  }

  Future<void> _call({required bool video}) => startCall(
    context,
    conversationId: widget.conversationId,
    peerName: _title,
    peerAvatar: widget.avatarUrl,
    video: video,
  );

  Future<void> _openGroupInfo() async {
    final result = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => GroupInfoScreen(conversationId: widget.conversationId),
      ),
    );
    if (!mounted) return;
    if (result == 'left') {
      Navigator.of(context).pop();
      return;
    }
    _loadDetails();
  }

  /// Scrolls to a message (if it's loaded) and flashes it.
  void _jumpTo(String messageId) {
    final ctx = _bubbleKeys[messageId]?.currentContext;
    if (ctx == null) {
      _toast('Scroll up to find older messages');
      return;
    }
    Scrollable.ensureVisible(
      ctx,
      alignment: 0.4,
      duration: const Duration(milliseconds: 300),
    );
    setState(() => _highlightId = messageId);
    Future.delayed(const Duration(milliseconds: 1500), () {
      if (mounted && _highlightId == messageId) {
        setState(() => _highlightId = null);
      }
    });
  }

  String get _status {
    if (_typing) return 'typing…';
    return lastSeenText(_details.lastSeenAt, online: _details.online);
  }

  @override
  Widget build(BuildContext context) {
    final myId = context.select<AuthState, String?>((a) => a.user?.id);
    final status = widget.isGroup
        ? (_details.members.isEmpty
              ? ''
              : _details.isChannel
              ? '${_details.members.length} subscribers'
              : '${_details.members.length} members')
        : widget.username == null
        ? ''
        : _status;
    return Scaffold(
      backgroundColor: const Color(0xFF07070B),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0B0B12),
        titleSpacing: 0,
        title: InkWell(
          onTap: widget.isGroup
              ? _openGroupInfo
              : widget.username == null
              ? null
              : () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => ProfileScreen(username: widget.username!),
                  ),
                ),
          child: Row(
            children: [
              Stack(
                children: [
                  if (widget.isSaved)
                    const SavedAvatar(size: 36)
                  else
                    Avatar(url: widget.avatarUrl, name: _title, size: 36),
                  if (_details.online)
                    Positioned(
                      right: 0,
                      bottom: 0,
                      child: Container(
                        width: 11,
                        height: 11,
                        decoration: BoxDecoration(
                          color: FliqColors.success,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: const Color(0xFF0B0B12),
                            width: 2,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            _title,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 16),
                          ),
                        ),
                        if (_details.muted)
                          const Padding(
                            padding: EdgeInsets.only(left: 4),
                            child: Icon(
                              Icons.volume_off_rounded,
                              size: 15,
                              color: Colors.white54,
                            ),
                          ),
                        if (_details.autoDeleteSeconds != null)
                          const Padding(
                            padding: EdgeInsets.only(left: 4),
                            child: Icon(
                              Icons.timer_outlined,
                              key: Key('chat_timer_icon'),
                              size: 15,
                              color: Colors.white54,
                            ),
                          ),
                      ],
                    ),
                    if (status.isNotEmpty)
                      Text(
                        status,
                        key: const Key('chat_status'),
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w400,
                          color: _typing || _details.online
                              ? FliqColors.cyan
                              : Colors.white54,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        actions: [
          if (widget.username != null && !widget.isSaved) ...[
            IconButton(
              key: const Key('chat_call_video'),
              tooltip: 'Video call',
              icon: const Icon(Icons.videocam_outlined),
              onPressed: () => _call(video: true),
            ),
            IconButton(
              key: const Key('chat_call_voice'),
              tooltip: 'Voice call',
              icon: const Icon(Icons.call_outlined),
              onPressed: () => _call(video: false),
            ),
          ],
          IconButton(
            key: const Key('chat_more'),
            tooltip: 'More',
            icon: const Icon(Icons.more_vert),
            onPressed: () => _openChatMenu(myId),
          ),
        ],
      ),
      body: Column(
        children: [
          if (_details.isRequest) _requestBanner(),
          if (_details.pinnedMessage != null) _pinnedBar(),
          Expanded(child: _list(myId)),
          if (_scheduled.isNotEmpty) _scheduledBar(),
          if (_replyTo != null || _editing != null) _contextBar(),
          if (_details.canPost) _composer() else _readOnlyBar(),
        ],
      ),
    );
  }

  Widget _scheduledBar() => Material(
    color: const Color(0xFF101018),
    child: InkWell(
      key: const Key('scheduled_bar'),
      onTap: _openScheduled,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Row(
          children: [
            const Icon(
              Icons.schedule_send_rounded,
              size: 18,
              color: FliqColors.cyan,
            ),
            const SizedBox(width: 8),
            Text(
              _scheduled.length == 1
                  ? '1 scheduled message'
                  : '${_scheduled.length} scheduled messages',
              style: const TextStyle(fontSize: 13),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _readOnlyBar() => Container(
    key: const Key('channel_readonly'),
    width: double.infinity,
    color: const Color(0xFF0B0B12),
    child: const SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.all(14),
        child: Text(
          "Only the channel's admins can post",
          textAlign: TextAlign.center,
          style: TextStyle(color: Colors.white54),
        ),
      ),
    ),
  );

  Widget _pinnedBar() {
    final p = _details.pinnedMessage!;
    return Material(
      color: const Color(0xFF101018),
      child: InkWell(
        key: const Key('pinned_bar'),
        onTap: () => _jumpTo(p.id),
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 8, 4, 8),
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: FliqColors.border)),
          ),
          child: Row(
            children: [
              Container(width: 3, height: 34, color: FliqColors.magenta),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Pinned message',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: FliqColors.magenta,
                      ),
                    ),
                    Text(
                      p.displayText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13),
                    ),
                  ],
                ),
              ),
              if (_details.canPinMessages)
                IconButton(
                  key: const Key('pinned_unpin'),
                  tooltip: 'Unpin',
                  icon: const Icon(Icons.close_rounded, size: 18),
                  onPressed: () async {
                    try {
                      await _api.pinMessage(widget.conversationId, null);
                      if (mounted) {
                        setState(
                          () => _details = _details.copyWith(
                            clearPinnedMessage: true,
                          ),
                        );
                      }
                    } on ApiException catch (e) {
                      _toast(e.message);
                    }
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _requestBanner() => Container(
    key: const Key('request_banner'),
    width: double.infinity,
    color: const Color(0xFF15151D),
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
    child: Column(
      children: [
        Text(
          '${widget.title} wants to message you.',
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.white70),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                key: const Key('request_decline'),
                onPressed: () => _answerRequest(false),
                child: const Text('Delete'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton(
                key: const Key('request_accept'),
                onPressed: () => _answerRequest(true),
                child: const Text('Accept'),
              ),
            ),
          ],
        ),
      ],
    ),
  );

  Widget _list(String? myId) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) return Center(child: Text(_error!));
    if (_messages.isEmpty) {
      return const Center(
        child: Text('Say hi 👋', style: TextStyle(color: Colors.white54)),
      );
    }
    final readUpTo = _details.otherLastReadAt;
    return ListView.builder(
      key: const Key('chat_list'),
      controller: _scroll,
      reverse: true,
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      itemCount: _messages.length + (_loadingOlder ? 1 : 0),
      itemBuilder: (_, i) {
        if (i == _messages.length) {
          return const Padding(
            padding: EdgeInsets.all(12),
            child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
          );
        }
        final index = _messages.length - 1 - i;
        final m = _messages[index];
        final mine = m.sender.id == myId;
        final prev = index > 0 ? _messages[index - 1] : null;
        final newDay =
            prev == null ||
            prev.createdAt.day != m.createdAt.day ||
            prev.createdAt.month != m.createdAt.month ||
            prev.createdAt.year != m.createdAt.year;
        final swipe = _Swipeable(
          key: Key('bubble_${m.id}'),
          enabled: !m.isDeleted,
          onSwipe: () => setState(() {
            _replyTo = m;
            _editing = null;
          }),
          onLongPress: () => _openMenu(m, mine),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 250),
            decoration: BoxDecoration(
              color: _highlightId == m.id
                  ? const Color(0x33D946EF)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(14),
            ),
            child: ChatBubble(
              key: _bubbleKeys.putIfAbsent(m.id, GlobalKey.new),
              message: m,
              mine: mine,
              showSender: widget.isGroup,
              myId: myId,
              seen: readUpTo != null && !m.createdAt.isAfter(readUpTo),
              onReaction: (e) => _react(m, e),
              onReplyTap: m.replyToId == null
                  ? null
                  : () => _jumpTo(m.replyToId!),
              onOpenMedia: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => ChatMediaScreen(message: m),
                ),
              ),
            ),
          ),
        );
        final bubble =
            _translations.containsKey(m.id) || _translating.contains(m.id)
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [swipe, _translationOf(m, mine)],
              )
            : swipe;
        if (!newDay) return bubble;
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFF1A1A22),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  dayLabel(m.createdAt),
                  style: const TextStyle(fontSize: 12, color: Colors.white60),
                ),
              ),
            ),
            bubble,
          ],
        );
      },
    );
  }

  Widget _contextBar() {
    final editing = _editing != null;
    final m = _editing ?? _replyTo!;
    return Container(
      key: const Key('chat_context_bar'),
      color: const Color(0xFF101018),
      padding: const EdgeInsets.fromLTRB(14, 8, 4, 8),
      child: Row(
        children: [
          Icon(
            editing ? Icons.edit_outlined : Icons.reply_rounded,
            color: FliqColors.magenta,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  editing ? 'Edit message' : 'Reply to ${m.sender.displayName}',
                  style: const TextStyle(
                    color: FliqColors.magenta,
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
                Text(
                  m.displayText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white70, fontSize: 13),
                ),
              ],
            ),
          ),
          IconButton(
            key: const Key('chat_context_close'),
            icon: const Icon(Icons.close_rounded),
            onPressed: () => setState(() {
              if (editing) _input.clear();
              _editing = null;
              _replyTo = null;
            }),
          ),
        ],
      ),
    );
  }

  Widget _composer() {
    final recording = _recordingSince != null;
    final hasText = _input.text.trim().isNotEmpty;
    final secs = recording
        ? DateTime.now().difference(_recordingSince!).inSeconds
        : 0;
    return Container(
      color: const Color(0xFF0B0B12),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(6, 6, 6, 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (!recording && _editing == null)
                IconButton(
                  key: const Key('chat_attach'),
                  tooltip: 'Photo or video',
                  onPressed: _sending ? null : _attach,
                  icon: const Icon(
                    Icons.attach_file_rounded,
                    color: Colors.white70,
                  ),
                ),
              Expanded(
                child: recording
                    ? Container(
                        key: const Key('recording_bar'),
                        height: 46,
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        alignment: Alignment.centerLeft,
                        child: Row(
                          children: [
                            const Icon(
                              Icons.fiber_manual_record,
                              color: FliqColors.danger,
                              size: 14,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '${secs ~/ 60}:${(secs % 60).toString().padLeft(2, '0')}',
                            ),
                            const Spacer(),
                            const Text(
                              'Let go to send',
                              style: TextStyle(color: Colors.white54),
                            ),
                          ],
                        ),
                      )
                    : TextField(
                        key: const Key('chat_input'),
                        controller: _input,
                        minLines: 1,
                        maxLines: 5,
                        maxLength: 2000,
                        textCapitalization: TextCapitalization.sentences,
                        decoration: InputDecoration(
                          hintText: 'Message',
                          counterText: '',
                          filled: true,
                          fillColor: const Color(0xFF181822),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(24),
                            borderSide: BorderSide.none,
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 12,
                          ),
                        ),
                        onSubmitted: (_) => _send(),
                      ),
              ),
              const SizedBox(width: 6),
              if (hasText || _editing != null)
                _RoundButton(
                  key: const Key('chat_send'),
                  onTap: _sending ? null : _send,
                  // Hold to send later.
                  onLongPress: _editing == null && !_sending ? _schedule : null,
                  child: _editing != null
                      ? const Icon(Icons.check_rounded, color: Colors.white)
                      : const FliqIcon(FliqGlyph.share, size: 22),
                )
              else
                GestureDetector(
                  key: const Key('chat_mic'),
                  onLongPressStart: (_) => _startRecording(),
                  onLongPressEnd: (_) => _stopRecording(),
                  onLongPressCancel: () => _stopRecording(send: false),
                  onTap: () =>
                      _toast('Hold the mic to record, let go to send.'),
                  child: _RoundButton(
                    big: recording,
                    child: const Icon(Icons.mic_rounded, color: Colors.white),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.big = false,
  });
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool big;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    onLongPress: onLongPress,
    child: AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      width: big ? 58 : 46,
      height: big ? 58 : 46,
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF7C3AED), FliqColors.magenta, FliqColors.pink],
        ),
      ),
      alignment: Alignment.center,
      child: child,
    ),
  );
}

/// Swipe a message to the right to reply to it (like Telegram).
class _Swipeable extends StatefulWidget {
  const _Swipeable({
    super.key,
    required this.child,
    required this.onSwipe,
    required this.onLongPress,
    this.enabled = true,
  });
  final Widget child;
  final VoidCallback onSwipe;
  final VoidCallback onLongPress;
  final bool enabled;

  @override
  State<_Swipeable> createState() => _SwipeableState();
}

class _SwipeableState extends State<_Swipeable> {
  double _dx = 0;
  static const _trigger = 64.0;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onLongPress: widget.onLongPress,
      onHorizontalDragUpdate: widget.enabled
          ? (d) => setState(() => _dx = (_dx + d.delta.dx).clamp(0.0, 90.0))
          : null,
      onHorizontalDragEnd: widget.enabled
          ? (_) {
              if (_dx >= _trigger) widget.onSwipe();
              setState(() => _dx = 0);
            }
          : null,
      child: Stack(
        alignment: Alignment.centerLeft,
        children: [
          if (_dx > 8)
            Opacity(
              opacity: (_dx / _trigger).clamp(0.0, 1.0),
              child: const Padding(
                padding: EdgeInsets.only(left: 6),
                child: Icon(Icons.reply_rounded, color: Colors.white70),
              ),
            ),
          AnimatedContainer(
            duration: Duration(milliseconds: _dx == 0 ? 180 : 0),
            transform: Matrix4.translationValues(_dx, 0, 0),
            child: widget.child,
          ),
        ],
      ),
    );
  }
}
