import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

import '../../core/auth/auth_state.dart';
import '../../core/data/fliq_api.dart';
import '../../core/data/live_host_api.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import '../../core/ui/glass.dart';
import '../feed/format.dart';
import 'host_tools.dart';
import 'live_camera.dart';
import 'live_room_screen.dart';

const _topics = [
  'Chat',
  'Music',
  'Dance',
  'Comedy',
  'Gaming',
  'Sports',
  'Travel',
  'Food',
  'Fashion',
  'Technology',
  'Education',
  'Fitness',
  'Art',
  'Lifestyle',
];

/// Before a LIVE: the host sees their own camera, gets the picture right,
/// says what it's about and picks who can do what.
class GoLiveScreen extends StatefulWidget {
  const GoLiveScreen({super.key, this.onEnded, this.openCamera});

  /// After the LIVE is over.
  final VoidCallback? onEnded;

  /// Stands in for the phone's camera in tests.
  final Future<LiveCamera> Function()? openCamera;

  @override
  State<GoLiveScreen> createState() => _GoLiveScreenState();
}

class _GoLiveScreenState extends State<GoLiveScreen> {
  late final FliqApi _api = context.read<FliqApi>();
  final _title = TextEditingController();
  LiveCamera? _camera;
  String? _problem; // why the camera isn't showing
  bool _denied = false;
  bool _audioOnly = false;
  bool _guests = true;
  bool _gifts = true;
  bool _comments = true;
  String _topic = _topics.first;
  bool _opening = false;
  bool _starting = false;
  bool _handedOver = false;

  @override
  void initState() {
    super.initState();
    Upright.hold();
    _openCamera();
  }

  @override
  void dispose() {
    Upright.letGo();
    _title.dispose();
    _camera?.removeListener(_changed);
    if (!_handedOver) _camera?.close();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _openCamera() async {
    if (_opening) return; // the one on its way will do
    setState(() {
      _opening = true;
      _problem = null;
      _denied = false;
    });
    await _tryCamera();
    if (mounted) setState(() => _opening = false);
  }

  Future<void> _tryCamera() async {
    LiveCamera? camera;
    try {
      if (widget.openCamera != null) {
        camera = await widget.openCamera!();
      } else {
        final granted = await [
          Permission.camera,
          Permission.microphone,
        ].request();
        if (!granted.values.every((s) => s.isGranted)) {
          if (mounted) {
            setState(() {
              _denied = true;
              _problem = 'Allow the camera and microphone to go LIVE.';
            });
          }
          return;
        }
        camera = await LiveCamera.open(await _api.liveAppId());
      }
      await camera.start();
      if (!mounted || _audioOnly) {
        await camera.close();
        return;
      }
      camera.addListener(_changed);
      setState(() => _camera = camera);
    } catch (_) {
      camera?.close();
      if (mounted) {
        setState(
          () => _problem = "Your camera couldn't open. You can try again.",
        );
      }
    }
  }

  void _pickKind(bool audioOnly) {
    if (audioOnly == _audioOnly) return;
    setState(() => _audioOnly = audioOnly);
    if (audioOnly) {
      final camera = _camera;
      camera?.removeListener(_changed);
      setState(() => _camera = null);
      camera?.close();
    } else {
      _openCamera();
    }
  }

  Future<void> _start() async {
    if (_starting) return;
    FocusScope.of(context).unfocus();
    setState(() => _starting = true);
    final me = context.read<AuthState>().user;
    final title = _title.text.trim();
    try {
      final room = await _api.startLive(
        title: title.isEmpty
            ? '${me?.displayName ?? me?.username ?? 'FLIQ'} is LIVE'
            : title,
        category: _topic,
        audioOnly: _audioOnly,
        guestsEnabled: _guests,
        giftsEnabled: _gifts,
        commentsOn: _comments,
        maxGuests: _audioOnly ? 8 : 3,
      );
      if (!mounted) {
        // They left while it was starting: nobody would be on camera.
        _api.endLive(room.id).ignore();
        return;
      }
      final camera = _camera;
      camera?.removeListener(_changed);
      // This screen lets go of the picture first, so the room can show it.
      setState(() {
        _handedOver = true;
        _camera = null;
      });
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) {
        camera?.close();
        _api.endLive(room.id).ignore();
        return;
      }
      final onEnded = widget.onEnded;
      await Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) =>
              LiveRoomScreen(room: room, isHost: true, camera: camera),
        ),
      );
      onEnded?.call();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _starting = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  void _openEnhance() {
    final camera = _camera;
    if (camera == null) return;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF161616),
      barrierColor: Colors.transparent, // so they can see what changes
      builder: (_) => EnhanceSheet(camera: camera),
    );
  }

  Future<void> _toggleTorch() async {
    final camera = _camera;
    if (camera == null) return;
    final ok = await camera.setTorch(!camera.torch);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("This phone's flash isn't available.")),
      );
    }
  }

  Widget _picture() {
    final camera = _camera;
    if (camera != null) {
      return CameraGestures(camera: camera, child: camera.view());
    }
    final me = context.read<AuthState>().user;
    return DecoratedBox(
      decoration: const BoxDecoration(gradient: FliqColors.brandDiagonal),
      child: Align(
        alignment: const Alignment(0, -0.35),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 40),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Avatar(
                url: me?.avatarUrl,
                name: me?.displayName ?? 'F',
                size: 96,
              ),
              const SizedBox(height: 16),
              Text(
                _audioOnly
                    ? 'Only your voice is LIVE'
                    : _problem ??
                          (_handedOver
                              ? 'Starting your LIVE...'
                              : 'Opening your camera...'),
                textAlign: TextAlign.center,
              ),
              if (!_audioOnly && _problem != null) ...[
                const SizedBox(height: 14),
                OutlinedButton(
                  key: const Key('camera_retry_button'),
                  onPressed: _denied ? openAppSettings : _openCamera,
                  child: Text(_denied ? 'Open settings' : 'Try again'),
                ),
                if (_denied)
                  TextButton(
                    onPressed: _openCamera,
                    child: const Text("I've allowed it"),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _tools(LiveCamera camera) => Glass(
    radius: 28,
    width: 64,
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        HostTool(
          key: const Key('setup_flip'),
          icon: Icons.cameraswitch_outlined,
          label: 'Flip',
          onTap: () => camera.flip().ignore(),
        ),
        HostTool(
          key: const Key('setup_enhance'),
          icon: Icons.auto_awesome_outlined,
          label: 'Enhance',
          on: camera.look.beauty || camera.look.lowLight,
          onTap: _openEnhance,
        ),
        if (camera.front)
          HostTool(
            key: const Key('setup_mirror'),
            icon: Icons.flip,
            label: 'Mirror',
            on: camera.look.mirror,
            onTap: () => camera.setLook(
              camera.look.copyWith(mirror: !camera.look.mirror),
            ),
          )
        else
          HostTool(
            key: const Key('setup_flash'),
            icon: camera.torch ? Icons.flash_on : Icons.flash_off,
            label: 'Flash',
            on: camera.torch,
            onTap: _toggleTorch,
          ),
      ],
    ),
  );

  Widget _choice(
    String key,
    String label,
    bool value,
    ValueChanged<bool> onChanged,
  ) => FilterChip(
    key: Key(key),
    label: Text(label),
    selected: value,
    onSelected: onChanged,
    showCheckmark: true,
    checkmarkColor: Colors.white,
    backgroundColor: Colors.transparent,
    selectedColor: glassChosen,
    side: const BorderSide(color: Color(0x40FFFFFF)),
    shape: const StadiumBorder(),
    labelStyle: const TextStyle(fontSize: 13, color: Colors.white),
    visualDensity: VisualDensity.compact,
  );

  Widget _card() => Glass(
    radius: 30,
    padding: const EdgeInsets.fromLTRB(18, 14, 18, 12),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          key: const Key('live_title_field'),
          controller: _title,
          maxLength: 100,
          textInputAction: TextInputAction.done,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
          decoration: const InputDecoration(
            counterText: '',
            hintText: 'What is your LIVE about?',
            hintStyle: TextStyle(color: Color(0xCCFFFFFF)),
            filled: false,
            isDense: true,
            contentPadding: EdgeInsets.symmetric(vertical: 6),
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
          ),
        ),
        const SizedBox(height: 6),
        SizedBox(
          height: 36,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (final t in _topics)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    key: Key('topic_$t'),
                    label: Text(t),
                    selected: t == _topic,
                    onSelected: (_) => setState(() => _topic = t),
                    showCheckmark: false,
                    backgroundColor: Colors.transparent,
                    selectedColor: Colors.white,
                    side: const BorderSide(color: Color(0x40FFFFFF)),
                    shape: const StadiumBorder(),
                    labelStyle: TextStyle(
                      fontSize: 13,
                      color: t == _topic ? Colors.black : Colors.white,
                    ),
                    visualDensity: VisualDensity.compact,
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 2,
          children: [
            _choice(
              'setup_guests',
              _audioOnly ? 'Guests (up to 8)' : 'Guests (up to 3)',
              _guests,
              (v) => setState(() => _guests = v),
            ),
            _choice(
              'setup_gifts',
              'Gifts',
              _gifts,
              (v) => setState(() => _gifts = v),
            ),
            _choice(
              'setup_comments',
              'Comments',
              _comments,
              (v) => setState(() => _comments = v),
            ),
          ],
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final camera = _camera;
    return Scaffold(
      backgroundColor: Colors.black,
      resizeToAvoidBottomInset: false, // the picture stays where it is
      body: Stack(
        fit: StackFit.expand,
        children: [
          _picture(),
          Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: SafeArea(
              minimum: const EdgeInsets.only(bottom: 14),
              child: BackdropGroup(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Column(
                    children: [
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          GlassButton(
                            label: 'Close',
                            size: 46,
                            onTap: () => Navigator.of(context).maybePop(),
                            child: const Icon(
                              Icons.close,
                              size: 22,
                              color: Colors.white,
                            ),
                          ),
                          Expanded(
                            child: Center(
                              child: Glass(
                                radius: 23,
                                height: 46,
                                padding: const EdgeInsets.all(4),
                                child: Row(
                                  key: const Key('room_type_toggle'),
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    _kind('Video', false),
                                    _kind('Audio room', true),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 46),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Expanded(
                        child: Align(
                          alignment: Alignment.topRight,
                          child: camera == null
                              ? null
                              : SingleChildScrollView(child: _tools(camera)),
                        ),
                      ),
                      const SizedBox(height: 10),
                      _card(),
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        child: GradientButton(
                          key: const Key('start_live_button'),
                          label: 'Go LIVE',
                          height: 54,
                          loading: _starting,
                          onPressed: _opening && !_audioOnly ? null : _start,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _kind(String label, bool audio) => Semantics(
    button: true,
    selected: _audioOnly == audio,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _starting ? null : () => _pickKind(audio),
      child: Container(
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(
          color: _audioOnly == audio ? glassChosen : null,
          borderRadius: BorderRadius.circular(19),
        ),
        child: Text(
          label,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        ),
      ),
    ),
  );
}
