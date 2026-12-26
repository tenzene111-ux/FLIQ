import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/data/fliq_api.dart';
import '../../core/models/capsule.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import 'capsule_screen.dart';
import 'future_screen.dart' show CapsuleTile;

/// On a profile: "3 time capsules" when the person has public capsules.
class ProfileCapsulesChip extends StatefulWidget {
  const ProfileCapsulesChip({super.key, required this.username});
  final String username;

  @override
  State<ProfileCapsulesChip> createState() => _ProfileCapsulesChipState();
}

class _ProfileCapsulesChipState extends State<ProfileCapsulesChip> {
  List<TimeCapsule>? _capsules;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final list = await context.read<FliqApi>().capsules(
        'public',
        user: widget.username,
      );
      if (mounted) setState(() => _capsules = list);
    } on ApiException {
      // Not worth an error on someone's profile: just leave it out.
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = _capsules;
    if (list == null || list.isEmpty) return const SizedBox.shrink();
    final sealed = list.where((c) => c.isSealed).length;
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: ActionChip(
        key: const Key('profile_capsules'),
        avatar: const Icon(Icons.hourglass_top_rounded, size: 18),
        label: Text(
          '${list.length} time ${list.length == 1 ? 'capsule' : 'capsules'}'
          '${sealed > 0 ? ' · $sealed sealed' : ''}',
        ),
        backgroundColor: FliqColors.surface2,
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) =>
                ProfileCapsulesScreen(username: widget.username, first: list),
          ),
        ),
      ),
    );
  }
}

/// Someone's public time capsules, sealed and opened.
class ProfileCapsulesScreen extends StatelessWidget {
  const ProfileCapsulesScreen({
    super.key,
    required this.username,
    required this.first,
  });

  final String username;
  final List<TimeCapsule> first;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text("@$username's time capsules")),
      body: ListView.separated(
        padding: const EdgeInsets.all(12),
        itemCount: first.length,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (_, i) => CapsuleTile(
          capsule: first[i],
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => CapsuleScreen(capsuleId: first[i].id),
            ),
          ),
        ),
      ),
    );
  }
}
