import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';
import '../utils/timestamp_utils.dart';

class StatusBadge extends StatelessWidget {
  const StatusBadge({
    super.key,
    required this.label,
    required this.color,
    this.showDot = true,
  });

  final String label;
  final Color color;
  final bool showDot;

  factory StatusBadge.fromConnectivity(DeviceConnectivityState state) {
    switch (state) {
      case DeviceConnectivityState.live:
        return const StatusBadge(label: 'Live', color: AppTheme.statusLive);
      case DeviceConnectivityState.stale:
        return const StatusBadge(label: 'Stale', color: AppTheme.statusStale);
      case DeviceConnectivityState.offline:
        return const StatusBadge(
            label: 'Offline', color: AppTheme.statusOffline);
      case DeviceConnectivityState.unknown:
        return const StatusBadge(label: 'No Data', color: AppTheme.textMuted);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withAlpha(24),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withAlpha(80)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showDot) ...[
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 6),
          ],
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
