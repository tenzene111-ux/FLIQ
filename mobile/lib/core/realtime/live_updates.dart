import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:realtime_client/realtime_client.dart';

import '../data/fliq_api.dart';
import '../models/inbox.dart';
import '../networking/api_client.dart';

/// A live signal from the database (Phase 5): only ids, the screens reload
/// the details through the API.
///  - 'notification' {id, type}
///  - 'message' {conversationId, messageId, senderId}
///  - 'read' {conversationId, userId}
///  - 'call' {callId, status, ...}; 'call_caption' (a translated subtitle,
///    FLIQ VOICE BRIDGE); 'call_translation' {callId, userId, subtitles, shareVoice}
class LiveSignal {
  const LiveSignal(this.event, this.payload);
  final String event;
  final Map<String, dynamic> payload;

  String? get conversationId => payload['conversationId'] as String?;
}

/// Opens the person's private channel. Swapped for a fake in tests.
abstract class RealtimeConnector {
  /// Starts listening; returns a function that stops.
  Future<Future<void> Function()> connect({
    required String url,
    required String key,
    required String topic,
    required String accessToken,
    required Future<String?> Function() renewToken,
    required void Function(LiveSignal signal) onSignal,
    required void Function(bool live) onLive,
  });
}

/// The real connection through Supabase Realtime.
class SupabaseRealtimeConnector implements RealtimeConnector {
  const SupabaseRealtimeConnector();

  static const events = [
    'notification',
    'message',
    'read',
    'project',
    'call',
    'call_caption',
    'call_translation',
  ];

  @override
  Future<Future<void> Function()> connect({
    required String url,
    required String key,
    required String topic,
    required String accessToken,
    required Future<String?> Function() renewToken,
    required void Function(LiveSignal signal) onSignal,
    required void Function(bool live) onLive,
  }) async {
    final socketUrl =
        '${url.replaceFirst(RegExp(r'^http'), 'ws').replaceAll(RegExp(r'/$'), '')}/realtime/v1';
    final client = RealtimeClient(
      socketUrl,
      params: {'apikey': key},
      // Used again on reconnects, so an expired token is renewed.
      customAccessToken: renewToken,
    );
    await client.setAuth(accessToken);
    final channel = client.channel(
      topic,
      const RealtimeChannelConfig(private: true),
    );
    for (final event in events) {
      channel.onBroadcast(
        event: event,
        callback: (message) {
          final payload = message['payload'];
          onSignal(
            LiveSignal(
              event,
              payload is Map ? payload.cast<String, dynamic>() : const {},
            ),
          );
        },
      );
    }
    channel.subscribe(
      (status, _) => onLive(status == RealtimeSubscribeStatus.subscribed),
    );
    return () async {
      onLive(false);
      await client.removeChannel(channel).catchError((_) => '');
      await client.disconnect();
    };
  }
}

/// Keeps the inbox badges up to date and passes live signals to screens.
///
/// When Supabase Realtime works, counts reload the moment something happens
/// and the background check only runs once a minute. Without it (no Supabase
/// session on this sign-in, or the connection drops) it checks every 20 seconds.
class LiveUpdates extends ChangeNotifier {
  LiveUpdates({
    required this.api,
    required this.client,
    this.connector = const SupabaseRealtimeConnector(),
    this.tick = const Duration(seconds: 20),
  });

  final FliqApi api;
  final ApiClient client;
  final RealtimeConnector connector;
  final Duration tick;

  final _signals = StreamController<LiveSignal>.broadcast();
  Stream<LiveSignal> get signals => _signals.stream;

  UnreadCounts counts = const UnreadCounts();
  bool live = false;

  Timer? _timer;
  DateTime _lastCheck = DateTime.fromMillisecondsSinceEpoch(0);
  Future<void> Function()? _stop;
  bool _disposed = false;

  Future<void> start() async {
    _timer ??= Timer.periodic(tick, (_) {
      final wait = live ? const Duration(seconds: 60) : tick;
      if (DateTime.now().difference(_lastCheck) >=
          wait - const Duration(seconds: 1)) {
        refreshCounts();
      }
    });
    unawaited(refreshCounts());
    await _connect();
  }

  /// Sign-ins with 2-step verification have no Supabase session of their own,
  /// so the server gives them one just for listening.
  Future<String?> _token() async =>
      await client.supabaseAccessToken() ?? await api.realtimeToken();

  Future<void> _connect() async {
    try {
      final info = await api.realtimeInfo();
      final url = info['url'], key = info['key'], topic = info['topic'];
      if (info['enabled'] != true ||
          url is! String ||
          key is! String ||
          topic is! String) {
        return;
      }
      final token = await _token();
      if (token == null || _disposed) return;
      final stop = await connector.connect(
        url: url,
        key: key,
        topic: topic,
        accessToken: token,
        renewToken: _token,
        onSignal: _onSignal,
        onLive: _setLive,
      );
      if (_disposed) {
        await stop();
      } else {
        _stop = stop;
      }
    } catch (e) {
      debugPrint(
        '[live updates] unavailable, checking every ${tick.inSeconds}s: $e',
      );
    }
  }

  void _onSignal(LiveSignal signal) {
    if (_disposed) return;
    _signals.add(signal);
    refreshCounts();
  }

  void _setLive(bool value) {
    if (_disposed || live == value) return;
    live = value;
    notifyListeners();
  }

  Future<void> refreshCounts() async {
    _lastCheck = DateTime.now();
    try {
      final fresh = await api.unreadCounts();
      if (_disposed) return;
      if (fresh.notifications != counts.notifications ||
          fresh.messages != counts.messages) {
        counts = fresh;
        notifyListeners();
      }
    } catch (_) {
      // Offline: try again on the next tick.
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _stop?.call();
    _signals.close();
    super.dispose();
  }
}
