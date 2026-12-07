import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../services/telemetry_provider.dart';
import '../theme/app_theme.dart';
import '../utils/timestamp_utils.dart';
import '../widgets/empty_state_card.dart';
import '../widgets/orientation_card.dart';
import '../widgets/section_header.dart';
import '../widgets/sensor_card.dart';
import '../widgets/status_badge.dart';
import 'cow_details_screen.dart';

/// Screen A: Home Dashboard
/// Displays fleet summary (Total, Online, Offline), latest telemetry update,
/// live environmental & MQ-4 sensor readings, and 4 Cow Head Orientation cards.
class HomeDashboardScreen extends StatelessWidget {
  const HomeDashboardScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<TelemetryProvider>();
    final reading = provider.latestReading;
    final connectivity =
        TimestampUtils.evaluateConnectivity(reading?.timestamp);

    return RefreshIndicator(
      color: AppTheme.primaryGreen,
      onRefresh: () => provider.refresh(),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        children: [
          if (provider.errorMessage != null) ...[
            StateBannerCard(
              title: 'Connection Issue',
              message: provider.errorMessage!,
              icon: Icons.error_outline,
              color: AppTheme.statusOffline,
            ),
            const SizedBox(height: 14),
          ] else if (provider.isLoading) ...[
            const StateBannerCard(
              title: 'Connecting to Firebase RTDB',
              message:
                  'Subscribing to live cattle telemetry from cattle-moniter...',
              icon: Icons.sync_rounded,
              color: AppTheme.primaryGreen,
            ),
            const SizedBox(height: 14),
          ] else if (!provider.isFirebaseConnected &&
              provider.totalDeviceCount == 0) ...[
            const StateBannerCard(
              title: 'No Telemetry Loaded Yet',
              message:
                  'Waiting for Firebase Realtime Database stream. Pull down to refresh or add a device ID in the Devices tab.',
              icon: Icons.cloud_queue_rounded,
              color: AppTheme.primaryGreen,
            ),
            const SizedBox(height: 14),
          ],

          // Herd / Device Summary Row
          const SectionHeader(
            title: 'Monitoring Overview',
            subtitle: 'Registered cattle wearables & active telemetry',
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _SummaryStatCard(
                  label: 'Total Devices',
                  value: '${provider.totalDeviceCount}',
                  color: AppTheme.primaryGreen,
                  icon: Icons.sensors,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _SummaryStatCard(
                  label: 'Online',
                  value: '${provider.onlineDeviceCount}',
                  color: AppTheme.statusLive,
                  icon: Icons.wifi,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _SummaryStatCard(
                  label: 'Offline',
                  value: '${provider.offlineDeviceCount}',
                  color: AppTheme.textMuted,
                  icon: Icons.wifi_off,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Active Cow & Latest Update Header
          Card(
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) =>
                        CowDetailsScreen(deviceId: provider.selectedDeviceId),
                  ),
                );
              },
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppTheme.softGreenTint,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(
                        Icons.pets_rounded,
                        color: AppTheme.primaryGreen,
                        size: 24,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Active Device: ${provider.selectedDeviceId}',
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.textCharcoal,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            'Latest Update: ${TimestampUtils.formatIst(reading?.timestamp)}',
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppTheme.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    StatusBadge.fromConnectivity(connectivity),
                    const SizedBox(width: 4),
                    const Icon(
                      Icons.chevron_right_rounded,
                      size: 20,
                      color: AppTheme.textMuted,
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 18),

          // Live Environmental & MQ-4 Sensor Cards
          SectionHeader(
            title: 'Live Sensor Telemetry',
            subtitle: '5-second ESP32 telemetry cadence',
            trailing: reading?.batteryPct != null
                ? StatusBadge(
                    label: '${reading!.batteryPct!.toStringAsFixed(0)}% Bat',
                    color: AppTheme.primaryGreen,
                    showDot: false,
                  )
                : null,
          ),
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (context, constraints) {
              final cols = constraints.maxWidth >= 600 ? 4 : 2;
              return GridView.count(
                crossAxisCount: cols,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: cols == 4 ? 1.2 : 1.32,
                children: [
                  SensorCard(
                    label: 'Temperature',
                    value: reading?.temperature != null
                        ? reading!.temperature!.toStringAsFixed(1)
                        : 'N/A',
                    unit: '°C',
                    icon: Icons.thermostat_rounded,
                    accentColor: AppTheme.statusStale,
                    subtitle: 'DHT11 Ambient',
                  ),
                  SensorCard(
                    label: 'Humidity',
                    value: reading?.humidity != null
                        ? reading!.humidity!.toStringAsFixed(0)
                        : 'N/A',
                    unit: '%',
                    icon: Icons.water_drop_outlined,
                    accentColor: AppTheme.statusInfo,
                    subtitle: 'Relative Humidity',
                  ),
                  SensorCard(
                    label: 'MQ-4 Reading',
                    value: reading?.methanePpm != null
                        ? reading!.methanePpm!.toStringAsFixed(1)
                        : (reading?.mq4Voltage != null
                            ? reading!.mq4Voltage!.toStringAsFixed(3)
                            : 'N/A'),
                    unit: reading?.methanePpm != null
                        ? 'PPM*'
                        : (reading?.mq4Voltage != null ? 'V' : null),
                    icon: Icons.air_rounded,
                    accentColor: AppTheme.primaryGreen,
                    subtitle: reading?.mq4Adc != null
                        ? 'ADC: ${reading!.mq4Adc} • Uncalibrated*'
                        : 'Preliminary response',
                  ),
                  SensorCard(
                    label: 'Battery',
                    value: reading?.batteryPct != null
                        ? reading!.batteryPct!.toStringAsFixed(0)
                        : 'N/A',
                    unit: '%',
                    icon: Icons.battery_charging_full_rounded,
                    accentColor: AppTheme.statusLive,
                    subtitle: reading?.batteryV != null
                        ? '${reading!.batteryV!.toStringAsFixed(2)} V (3S Li-ion)'
                        : '3S Li-ion Pack',
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 18),

          // Cow Head Orientation Section
          const SectionHeader(
            title: 'Cow Head Orientation',
            subtitle: 'MPU6050 posture & movement status',
          ),
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (context, constraints) {
              final cols = constraints.maxWidth >= 600 ? 4 : 2;
              return GridView.count(
                crossAxisCount: cols,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: cols == 4 ? 1.25 : 1.4,
                children: [
                  OrientationCard(
                    title: 'Head Position',
                    status: reading?.displayHeadPosition ?? 'Unknown',
                    icon: Icons.height_rounded,
                    detailText: reading?.imu.relPitch != null
                        ? 'Rel Tilt: ${reading!.imu.relPitch!.toStringAsFixed(1)}°'
                        : null,
                  ),
                  OrientationCard(
                    title: 'Side Tilt',
                    status: reading?.displaySideTilt ?? 'Unknown',
                    icon: Icons.screen_rotation_alt_rounded,
                    detailText: reading?.imu.relRoll != null
                        ? 'Lateral: ${reading!.imu.relRoll!.toStringAsFixed(1)}°'
                        : null,
                  ),
                  OrientationCard(
                    title: 'Head Turning',
                    status: reading?.displayHeadTurning ?? 'Unknown',
                    icon: Icons.sync_rounded,
                    detailText: reading?.imu.gz != null
                        ? 'Rate: ${reading!.imu.gz!.toStringAsFixed(2)} rad/s'
                        : null,
                  ),
                  OrientationCard(
                    title: 'Movement',
                    status: reading?.displayMovementStatus ?? 'Unknown',
                    icon: Icons.directions_run_rounded,
                    detailText: 'Kinematic state',
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 10),
          const Text(
            '* MQ-4 PPM values are preliminary sensor-response estimates and are not calibrated against a reference methane analyzer.',
            style: TextStyle(fontSize: 11, color: AppTheme.textMuted),
          ),
        ],
      ),
    );
  }
}

class _SummaryStatCard extends StatelessWidget {
  const _SummaryStatCard({
    required this.label,
    required this.value,
    required this.color,
    required this.icon,
  });

  final String label;
  final String value;
  final Color color;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 17, color: color),
            const SizedBox(height: 6),
            Text(
              value,
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                color: AppTheme.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
