import 'package:flutter/material.dart';

import '../../core/models/portal.dart';
import '../../core/ui/fliq_theme.dart';

/// How each kind of portal looks.
class PortalKind {
  const PortalKind(this.label, this.icon, this.color);
  final String label;
  final IconData icon;
  final Color color;

  static const all = <String, PortalKind>{
    'video': PortalKind('Video', Icons.play_circle_rounded, FliqColors.pink),
    'profile': PortalKind('Creator', Icons.person_rounded, FliqColors.purple),
    'chat': PortalKind('Group chat', Icons.forum_rounded, FliqColors.blue),
    'community': PortalKind(
      'Community',
      Icons.campaign_rounded,
      FliqColors.cyan,
    ),
    'live': PortalKind('LIVE', Icons.sensors_rounded, FliqColors.danger),
    'event': PortalKind('Event', Icons.event_rounded, FliqColors.warning),
    'interactive': PortalKind(
      'Interactive story',
      Icons.alt_route_rounded,
      FliqColors.magenta,
    ),
    'capsule': PortalKind(
      'Time capsule',
      Icons.hourglass_bottom_rounded,
      FliqColors.success,
    ),
    'world': PortalKind(
      'Digital world',
      Icons.public_rounded,
      FliqColors.muted,
    ),
  };

  static PortalKind of(String kind) =>
      all[kind] ??
      const PortalKind(
        'Portal',
        Icons.blur_circular_rounded,
        FliqColors.purple,
      );
}

const accessLabels = {
  'everyone': 'Everyone',
  'followers': 'Followers',
  'mutuals': 'People who follow each other',
  'invited': 'Only people I invite',
  'link': 'Anyone with the secret link',
};

/// A portal: what it leads to, who made it, and whether you can go
/// through. [compact] is the small card shown on videos.
class PortalCard extends StatelessWidget {
  const PortalCard({
    super.key,
    required this.portal,
    this.onTap,
    this.step,
    this.compact = false,
    this.trailing,
  });

  final PortalCardData portal;
  final VoidCallback? onTap;

  /// "Step 2", shown above the title in a journey.
  final String? step;
  final bool compact;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final kind = PortalKind.of(portal.kind);
    final t = portal.target;
    final image = t?.imageUrl;
    final size = compact ? 40.0 : 56.0;
    final subtitle = !portal.canOpen
        ? (portal.reason ?? "You can't open this.")
        : portal.action == 'join'
        ? 'Join to open · ${t?.subtitle ?? ''}'
        : portal.action == 'wait' && t?.startsAt != null
        ? 'Starts ${_when(t!.startsAt!)}'
        : (t?.subtitle ?? '');
    return Semantics(
      button: onTap != null,
      label: 'Portal: ${portal.title}',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: Key('portal_card_${portal.code}'),
          borderRadius: BorderRadius.circular(FliqSizes.radiusLg),
          onTap: onTap,
          child: Ink(
            padding: EdgeInsets.all(compact ? 8 : 12),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: compact ? 0.45 : 0.25),
              borderRadius: BorderRadius.circular(FliqSizes.radiusLg),
              border: Border.all(color: kind.color.withValues(alpha: 0.45)),
            ),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(compact ? 10 : 12),
                  child: SizedBox(
                    width: size,
                    height: size,
                    child: image != null && image.isNotEmpty
                        ? Image.network(
                            image,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => _Glyph(kind: kind),
                          )
                        : _Glyph(kind: kind),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Icon(kind.icon, size: 13, color: kind.color),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              step != null
                                  ? '$step · ${kind.label}'
                                  : 'Portal · ${kind.label}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: kind.color,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        portal.title,
                        maxLines: compact ? 1 : 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: compact ? 13 : 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (!compact && (portal.note?.isNotEmpty ?? false))
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            portal.note!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      if (subtitle.isNotEmpty)
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: FliqColors.muted,
                            fontSize: 12,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                trailing ??
                    Icon(
                      portal.canOpen
                          ? Icons.arrow_forward_ios_rounded
                          : Icons.lock_outline_rounded,
                      size: compact ? 14 : 16,
                      color: FliqColors.muted,
                    ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Glyph extends StatelessWidget {
  const _Glyph({required this.kind});
  final PortalKind kind;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        colors: [kind.color.withValues(alpha: 0.85), FliqColors.surface3],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      ),
    ),
    child: Center(child: Icon(kind.icon, color: Colors.white, size: 24)),
  );
}

String _when(DateTime d) {
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  final m = d.minute.toString().padLeft(2, '0');
  return '${d.day} ${months[d.month - 1]}, $h:$m ${d.hour < 12 ? 'AM' : 'PM'}';
}

/// "18 Dec, 7:30 PM"
String portalWhen(DateTime d) => _when(d);
