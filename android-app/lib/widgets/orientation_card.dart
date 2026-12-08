import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

/// Displays human-readable cow head orientation & kinematic status.
/// Displays `Unknown` cleanly when IMU data is absent.
class OrientationCard extends StatelessWidget {
  const OrientationCard({
    super.key,
    required this.title,
    required this.status,
    required this.icon,
    this.detailText,
  });

  final String title;
  final String status;
  final IconData icon;
  final String? detailText;

  Color _statusColor() {
    switch (status) {
      case 'Head Level':
      case 'Level':
      case 'Facing Forward':
      case 'Stationary':
        return AppTheme.statusLive;
      case 'Head Up':
      case 'Head Down':
      case 'Moving':
        return AppTheme.statusInfo;
      case 'Tilted Left':
      case 'Tilted Right':
      case 'Turning Left':
      case 'Turning Right':
        return AppTheme.statusStale;
      default:
        return AppTheme.textMuted;
    }
  }

  @override
  Widget build(BuildContext context) {
    final color = _statusColor();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(icon, size: 17, color: AppTheme.primaryGreen),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textMuted,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: color.withAlpha(22),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: color.withAlpha(70)),
              ),
              child: Text(
                status,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: color,
                ),
              ),
            ),
            if (detailText != null) ...[
              const SizedBox(height: 6),
              Text(
                detailText!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 11,
                  color: AppTheme.textMuted,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
