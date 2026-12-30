import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Picture-in-picture: leaving the app while a video or LIVE plays keeps it
/// going in a small window (Android; see MainActivity.kt).
///
/// A screen calls [offer] while it plays something and [withdraw] when it
/// stops. Only the last one to offer counts.
class Pip {
  Pip._() {
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'changed') return;
      final args = (call.arguments as Map).cast<String, dynamic>();
      active.value = args['active'] == true;
      if (args['closed'] == true) closed.value++;
    });
    _load();
  }

  static final instance = Pip._();
  static const _channel = MethodChannel('fliq/pip');
  static const _pref = 'pip_on';

  /// The app is showing in the small window right now.
  final active = ValueNotifier<bool>(false);

  /// Goes up each time the small window is closed with its X.
  final closed = ValueNotifier<int>(0);

  /// The person's own on/off switch (Settings), kept on this phone.
  final enabled = ValueNotifier<bool>(true);

  Object? _owner;
  double _aspect = 9 / 16;

  /// What the small window shows; null when the screen itself handles it.
  WidgetBuilder? _content;
  final _contentChanged = ValueNotifier<int>(0);

  void _show(WidgetBuilder? content) {
    _content = content;
    // Only matters while the window is open (auto scroll went on to the next
    // video). Offers can come while a screen builds, so it waits for the frame.
    if (!active.value) return;
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _contentChanged.value++,
    );
  }

  Future<void> _load() async {
    try {
      final p = await SharedPreferences.getInstance();
      enabled.value = p.getBool(_pref) ?? true;
      _tell();
    } catch (_) {
      // Stays on.
    }
  }

  Future<void> setEnabled(bool on) async {
    enabled.value = on;
    _tell();
    final p = await SharedPreferences.getInstance();
    await p.setBool(_pref, on);
  }

  void offer(Object owner, {required double aspect, WidgetBuilder? content}) {
    if (_owner != owner || !active.value) _show(content);
    if (_owner == owner && _aspect == aspect) return;
    _owner = owner;
    _aspect = aspect;
    _tell();
  }

  void withdraw(Object owner) {
    if (_owner != owner) return;
    _owner = null;
    _show(null);
    _tell();
  }

  void _tell() {
    _channel
        .invokeMethod<bool>('ready', {
          'on': _owner != null && enabled.value,
          'aspect': _aspect,
        })
        .then((_) {}, onError: (Object _) {}); // not on this phone
  }
}

/// Wraps the whole app: in the small window only the video shows, without the
/// buttons and bars around it.
class PipLayer extends StatelessWidget {
  const PipLayer({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      Pip.instance.active,
      Pip.instance._contentChanged,
    ]),
    builder: (context, _) {
      final content = Pip.instance.active.value ? Pip.instance._content : null;
      return Stack(
        fit: StackFit.expand,
        children: [
          child,
          if (content != null)
            ColoredBox(
              key: const Key('pip_video'),
              color: Colors.black,
              child: content(context),
            ),
        ],
      );
    },
  );
}
