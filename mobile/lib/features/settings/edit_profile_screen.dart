import 'dart:async';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../core/auth/auth_state.dart';
import '../../core/auth/fliq_user.dart';
import '../../core/data/fliq_api.dart';
import '../../core/networking/api_client.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import '../feed/format.dart';

/// Picks a picture for the profile photo.
typedef PickImage = Future<XFile?> Function();

Future<XFile?> _pickImage() => ImagePicker().pickImage(
  source: ImageSource.gallery,
  maxWidth: 1024,
  maxHeight: 1024,
  imageQuality: 88,
);

/// Edit Profile, as on the website: photo, name, username (with a live
/// "available" check), bio, website, location and gender. Pops with true
/// once saved.
class EditProfileScreen extends StatefulWidget {
  const EditProfileScreen({super.key, this.pickImage = _pickImage});

  final PickImage pickImage;

  @override
  State<EditProfileScreen> createState() => _EditProfileScreenState();
}

enum _Name { idle, checking, available, taken, invalid }

class _EditProfileScreenState extends State<EditProfileScreen> {
  final _name = TextEditingController();
  final _username = TextEditingController();
  final _bio = TextEditingController();
  final _website = TextEditingController();
  final _location = TextEditingController();
  String _gender = '';
  bool _genderVisible = false;
  String? _avatarUrl;
  String _originalUsername = '';
  bool _loading = true;
  bool _saving = false;
  bool _uploading = false;
  String? _error;
  _Name _nameStatus = _Name.idle;
  String? _nameReason;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    for (final c in [_name, _username, _bio, _website, _location]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final me = await context.read<FliqApi>().me();
      if (!mounted) return;
      setState(() {
        _name.text = (me['displayName'] as String?) ?? '';
        _username.text = _originalUsername = (me['username'] as String?) ?? '';
        _bio.text = (me['bio'] as String?) ?? '';
        _website.text = (me['website'] as String?) ?? '';
        _location.text = (me['location'] as String?) ?? '';
        _gender = (me['gender'] as String?) ?? '';
        _genderVisible = (me['genderVisible'] as bool?) ?? false;
        _avatarUrl = FliqUser.fromJson({
          'id': me['id'] ?? '',
          'username': me['username'] ?? '',
          'avatarUrl': me['avatarUrl'],
        }).avatarUrl;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.message;
        });
      }
    }
  }

  void _usernameChanged(String raw) {
    final v = raw.toLowerCase().replaceAll(RegExp(r'\s'), '');
    if (v != raw) {
      _username.value = TextEditingValue(
        text: v,
        selection: TextSelection.collapsed(offset: v.length),
      );
    }
    _debounce?.cancel();
    if (v == _originalUsername || v.isEmpty) {
      setState(() => _nameStatus = _Name.idle);
      return;
    }
    if (!RegExp(r'^[a-z0-9_]{3,30}$').hasMatch(v)) {
      setState(() {
        _nameStatus = _Name.invalid;
        _nameReason = '3-30 characters, letters/numbers/underscore only';
      });
      return;
    }
    setState(() => _nameStatus = _Name.checking);
    _debounce = Timer(const Duration(milliseconds: 400), () async {
      try {
        final (ok, reason) = await context.read<FliqApi>().checkUsername(v);
        if (!mounted || _username.text != v) return;
        setState(() {
          _nameStatus = ok ? _Name.available : _Name.taken;
          _nameReason = reason;
        });
      } on ApiException {
        if (mounted) setState(() => _nameStatus = _Name.idle);
      }
    });
  }

  Future<void> _changePhoto() async {
    final XFile? file;
    try {
      file = await widget.pickImage();
    } catch (_) {
      _snack("Couldn't open your photos. Check FLIQ can use them.");
      return;
    }
    if (file == null || !mounted) return;
    setState(() => _uploading = true);
    final api = context.read<FliqApi>();
    final auth = context.read<AuthState>();
    try {
      final name = file.name.toLowerCase();
      final url = await api.uploadAvatar(
        UploadFile(
          name: file.name,
          contentType:
              file.mimeType ??
              (name.endsWith('.png')
                  ? 'image/png'
                  : name.endsWith('.webp')
                  ? 'image/webp'
                  : 'image/jpeg'),
          length: await file.length(),
          open: file.openRead,
        ),
      );
      if (!mounted) return;
      setState(() => _avatarUrl = url);
      final u = auth.user;
      if (u != null) {
        auth.setUser(
          FliqUser(
            id: u.id,
            username: u.username,
            displayName: u.displayName,
            email: u.email,
            avatarUrl: url,
            bio: u.bio,
            isVerified: u.isVerified,
            isAdmin: u.isAdmin,
          ),
        );
      }
      _snack('Profile photo updated');
    } on ApiException catch (e) {
      _snack(e.message);
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _save() async {
    if (_nameStatus == _Name.taken || _nameStatus == _Name.invalid) {
      _snack('Please choose a valid, available username');
      return;
    }
    setState(() => _saving = true);
    final api = context.read<FliqApi>();
    final auth = context.read<AuthState>();
    try {
      final updated = await api.updateMe({
        'displayName': _name.text.trim(),
        'username': _username.text.trim(),
        'bio': _bio.text,
        'website': _website.text.trim(),
        'location': _location.text.trim(),
        'gender': _gender,
        'genderVisible': _genderVisible,
      });
      auth.setUser(FliqUser.fromJson(updated));
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _saving = false);
      _snack(e.message);
    }
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Edit Profile'),
        actions: [
          _saving
              ? const Padding(
                  padding: EdgeInsets.all(16),
                  child: SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                )
              : TextButton(
                  key: const Key('edit_profile_save'),
                  onPressed: _loading || _error != null ? null : _save,
                  child: const Text(
                    'Save',
                    style: TextStyle(
                      color: FliqColors.magenta,
                      fontWeight: FontWeight.w700,
                      fontSize: 16,
                    ),
                  ),
                ),
        ],
      ),
      body: _loading
          ? const SkeletonList(rows: 6)
          : _error != null
          ? EmptyState(
              icon: Icons.cloud_off_outlined,
              title: "Couldn't load your profile",
              message: _error,
              actionLabel: 'Try again',
              onAction: () {
                setState(() {
                  _loading = true;
                  _error = null;
                });
                _load();
              },
            )
          : _form(),
    );
  }

  Widget _form() {
    final name = _name.text.isEmpty ? _username.text : _name.text;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      children: [
        Center(
          child: GestureDetector(
            key: const Key('change_photo'),
            onTap: _uploading ? null : _changePhoto,
            child: Stack(
              children: [
                Avatar(url: _avatarUrl, name: name, size: 104, ring: true),
                Positioned(
                  right: 0,
                  bottom: 0,
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: FliqColors.brandGradient,
                      border: Border.all(
                        color: FliqColors.background,
                        width: 2,
                      ),
                    ),
                    child: _uploading
                        ? const Padding(
                            padding: EdgeInsets.all(7),
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(
                            Icons.photo_camera,
                            size: 15,
                            color: Colors.white,
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),
        _label('Name'),
        TextField(
          key: const Key('edit_name'),
          controller: _name,
          maxLength: 50,
          onChanged: (_) => setState(() {}),
        ),
        _label('Username'),
        TextField(
          key: const Key('edit_username'),
          controller: _username,
          maxLength: 30,
          onChanged: _usernameChanged,
          decoration: InputDecoration(
            prefixText: '@',
            suffixIcon: switch (_nameStatus) {
              _Name.checking => const Padding(
                padding: EdgeInsets.all(14),
                child: SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
              _Name.available => const Icon(
                Icons.check,
                color: FliqColors.success,
              ),
              _Name.taken || _Name.invalid => const Icon(
                Icons.close,
                color: FliqColors.danger,
              ),
              _Name.idle => null,
            },
          ),
        ),
        if (_nameStatus != _Name.idle && _nameStatus != _Name.checking)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
              switch (_nameStatus) {
                _Name.available => 'Username is available',
                _Name.taken => _nameReason ?? 'This username is taken',
                _ =>
                  _nameReason ??
                      '3-30 characters, letters/numbers/underscore only',
              },
              key: const Key('username_status'),
              style: TextStyle(
                fontSize: 12,
                color: _nameStatus == _Name.available
                    ? FliqColors.success
                    : FliqColors.danger,
              ),
            ),
          ),
        _label('Bio'),
        TextField(
          key: const Key('edit_bio'),
          controller: _bio,
          maxLength: 160,
          maxLines: 3,
          minLines: 2,
        ),
        _label('Website / Links'),
        TextField(
          controller: _website,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(hintText: 'https://'),
        ),
        const SizedBox(height: 12),
        _label('Location'),
        TextField(
          controller: _location,
          decoration: const InputDecoration(hintText: 'City, Country'),
        ),
        const SizedBox(height: 12),
        _label('Gender'),
        DropdownButtonFormField<String>(
          initialValue: _gender,
          items: const [
            DropdownMenuItem(value: '', child: Text('Prefer not to say')),
            DropdownMenuItem(value: 'woman', child: Text('Woman')),
            DropdownMenuItem(value: 'man', child: Text('Man')),
            DropdownMenuItem(value: 'nonbinary', child: Text('Non-binary')),
            DropdownMenuItem(value: 'custom', child: Text('Custom')),
          ],
          onChanged: (v) => setState(() => _gender = v ?? ''),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text(
            'Show gender on profile',
            style: TextStyle(color: FliqColors.muted, fontSize: 14),
          ),
          value: _genderVisible,
          activeTrackColor: FliqColors.magenta,
          onChanged: (v) => setState(() => _genderVisible = v),
        ),
      ],
    );
  }

  Widget _label(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 6, top: 4),
    child: Text(
      text,
      style: const TextStyle(
        color: FliqColors.muted,
        fontSize: 13,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}
