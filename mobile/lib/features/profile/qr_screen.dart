import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/config/app_config.dart';
import '../../core/links/deep_links.dart';
import '../../core/ui/fliq_theme.dart';
import '../feed/format.dart';
import '../links/open_link.dart';

String profileLink(String username) =>
    Uri.parse(AppConfig.siteUrl).resolve('/profile/$username').toString();

/// Your FLIQ code: friends scan it to open your profile and follow you.
class ProfileQrScreen extends StatelessWidget {
  const ProfileQrScreen({
    super.key,
    required this.username,
    required this.displayName,
    this.avatarUrl,
  });

  final String username;
  final String displayName;
  final String? avatarUrl;

  @override
  Widget build(BuildContext context) {
    final link = profileLink(username);
    return Scaffold(
      appBar: AppBar(title: const Text('FLIQ code')),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  gradient: FliqColors.brandGradient,
                  borderRadius: BorderRadius.circular(24),
                ),
                child: Column(
                  children: [
                    Avatar(url: avatarUrl, name: displayName, size: 64),
                    const SizedBox(height: 8),
                    Text(
                      '@$username',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 18,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: QrImageView(
                        key: const Key('profile_qr_code'),
                        data: link,
                        size: 220,
                        backgroundColor: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'Friends can scan this to follow you.',
                style: TextStyle(color: Colors.white70),
              ),
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  OutlinedButton.icon(
                    key: const Key('qr_share'),
                    onPressed: () =>
                        SharePlus.instance.share(ShareParams(text: link)),
                    icon: const Icon(Icons.share_outlined),
                    label: const Text('Share'),
                  ),
                  const SizedBox(width: 12),
                  FilledButton.icon(
                    key: const Key('qr_scan'),
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const ScanQrScreen(),
                      ),
                    ),
                    icon: const Icon(Icons.qr_code_scanner),
                    label: const Text('Scan'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Scans a FLIQ code (or any FLIQ link QR) and opens it.
class ScanQrScreen extends StatefulWidget {
  const ScanQrScreen({super.key, this.title = 'Scan FLIQ code', this.pick});

  final String title;

  /// When set, the first code it returns a value for is handed back to the
  /// screen that opened the scanner, instead of opening a link.
  final String? Function(String raw)? pick;

  @override
  State<ScanQrScreen> createState() => _ScanQrScreenState();
}

class _ScanQrScreenState extends State<ScanQrScreen> {
  bool _handled = false;

  Future<void> _onDetect(BarcodeCapture capture) async {
    if (_handled) return;
    for (final code in capture.barcodes) {
      if (widget.pick case final pick?) {
        final found = pick(code.rawValue ?? '');
        if (found == null) continue;
        _handled = true;
        Navigator.of(context).pop(found);
        return;
      }
      final uri = Uri.tryParse(code.rawValue ?? '');
      if (uri == null || parseFliqLink(uri) == null) continue;
      _handled = true;
      final nav = Navigator.of(context);
      nav.pop();
      await openFliqLink(nav.context, uri);
      return;
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(title: Text(widget.title)),
    body: Stack(
      children: [
        MobileScanner(onDetect: _onDetect),
        Center(
          child: Container(
            width: 240,
            height: 240,
            decoration: BoxDecoration(
              border: Border.all(color: Colors.white, width: 3),
              borderRadius: BorderRadius.circular(20),
            ),
          ),
        ),
        const Positioned(
          left: 0,
          right: 0,
          bottom: 48,
          child: Text(
            'Point at a FLIQ code',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white, fontSize: 16),
          ),
        ),
      ],
    ),
  );
}
