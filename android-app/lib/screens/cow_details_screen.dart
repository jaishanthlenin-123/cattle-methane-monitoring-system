import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models/cattle_device.dart';
import '../models/sensor_reading.dart';
import '../services/telemetry_provider.dart';
import '../theme/app_theme.dart';
import '../utils/timestamp_utils.dart';
import '../widgets/empty_state_card.dart';
import '../widgets/orientation_card.dart';
import '../widgets/section_header.dart';
import '../widgets/sensor_card.dart';
import '../widgets/status_badge.dart';
import '../widgets/telemetry_trend_chart.dart';

/// Screen C: Individual Cow Details
/// Shows live sensor readings, orientation labels, IMU diagnostics,
/// latest timestamp, and recent temperature/humidity/MQ-4 history.
class CowDetailsScreen extends StatelessWidget {
  const CowDetailsScreen({super.key, required this.deviceId});

  final String deviceId;

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<TelemetryProvider>();
    CattleDevice? device;
    for (final d in provider.devices) {
      if (d.deviceId == deviceId) {
        device = d;
        break;
      }
    }

    final reading = device?.latestReading ??
        (provider.selectedDeviceId == deviceId ? provider.latestReading : null);
    final history = device?.history ??
        (provider.selectedDeviceId == deviceId
            ? provider.selectedHistory
            : const <SensorReading>[]);
    final recentHistory = history.reversed.take(20).toList(growable: false);
    final connectivity =
        TimestampUtils.evaluateConnectivity(reading?.timestamp);

    return Scaffold(
      appBar: AppBar(
        title: Text('Device: $deviceId'),
      ),
      body: RefreshIndicator(
        color: AppTheme.primaryGreen,
        onRefresh: () => provider.refresh(),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
          children: [
            Card(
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
                            deviceId,
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.textCharcoal,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            'Last Updated (IST): ${TimestampUtils.formatIst(reading?.timestamp)}',
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppTheme.textMuted,
                            ),
                          ),
                          if (reading != null) ...[
                            const SizedBox(height: 2),
                            Text(
                              reading.timeSynced
                                  ? 'Clock: NTP Synchronized'
                                  : 'Clock: Uptime Fallback',
                              style: const TextStyle(
                                fontSize: 11,
                                color: AppTheme.textMuted,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    StatusBadge.fromConnectivity(connectivity),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            const SectionHeader(title: 'Live Sensor Readings'),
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
                      label: 'MQ-4 Response',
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
                          ? 'ADC ${reading!.mq4Adc} • ${reading.mq4Voltage?.toStringAsFixed(3) ?? 'N/A'} V'
                          : 'Uncalibrated response',
                    ),
                    SensorCard(
                      label: 'Battery',
                      value: reading?.batteryPct != null
                          ? reading!.batteryPct!.toStringAsFixed(0)
                          : 'N/A',
                      unit: '%',
                      icon: Icons.battery_std_rounded,
                      accentColor: AppTheme.statusLive,
                      subtitle: reading?.batteryV != null
                          ? '${reading!.batteryV!.toStringAsFixed(2)} V'
                          : '3S Li-ion Pack',
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 16),
            const SectionHeader(title: 'Orientation & Movement'),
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
                          ? 'Yaw Rate: ${reading!.imu.gz!.toStringAsFixed(2)} rad/s'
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
            const SizedBox(height: 16),
            const SectionHeader(
              title: 'IMU Diagnostics',
              subtitle: 'Raw 6-DoF accelerometer & filter angles',
            ),
            const SizedBox(height: 10),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _DiagnosticStat(
                      label: 'Rel Pitch',
                      value: reading?.imu.relPitch != null
                          ? '${reading!.imu.relPitch!.toStringAsFixed(1)}°'
                          : 'N/A',
                    ),
                    _DiagnosticStat(
                      label: 'Rel Roll',
                      value: reading?.imu.relRoll != null
                          ? '${reading!.imu.relRoll!.toStringAsFixed(1)}°'
                          : 'N/A',
                    ),
                    _DiagnosticStat(
                      label: 'Abs Yaw',
                      value: reading?.imu.yaw != null
                          ? '${reading!.imu.yaw!.toStringAsFixed(1)}°'
                          : 'N/A',
                    ),
                    _DiagnosticStat(
                      label: 'Accel Z',
                      value: reading?.imu.az != null
                          ? reading!.imu.az!.toStringAsFixed(2)
                          : 'N/A',
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            const SectionHeader(
              title: 'History Trends',
              subtitle: 'MQ-4, Temperature, and Humidity time series',
            ),
            const SizedBox(height: 10),
            TelemetryTrendChart(
              title: 'MQ-4 Response History',
              subtitle: history.any((r) => r.methanePpm != null)
                  ? 'Uncalibrated gas response (PPM*)'
                  : 'Analog sensor voltage (V)',
              unit: history.any((r) => r.methanePpm != null) ? 'PPM*' : 'V',
              icon: Icons.air_rounded,
              lineColor: AppTheme.primaryGreen,
              readings: history,
              decimals: history.any((r) => r.methanePpm != null) ? 1 : 3,
              height: 160,
              valueExtractor: (r) =>
                  history.any((x) => x.methanePpm != null)
                      ? r.methanePpm
                      : r.mq4Voltage,
            ),
            const SizedBox(height: 10),
            TelemetryTrendChart(
              title: 'Temperature History',
              subtitle: 'DHT11 ambient temperature (°C)',
              unit: '°C',
              icon: Icons.thermostat_rounded,
              lineColor: AppTheme.statusStale,
              readings: history,
              decimals: 1,
              height: 160,
              valueExtractor: (r) => r.temperature,
            ),
            const SizedBox(height: 10),
            TelemetryTrendChart(
              title: 'Humidity History',
              subtitle: 'DHT11 relative humidity (%)',
              unit: '%',
              icon: Icons.water_drop_outlined,
              lineColor: AppTheme.statusInfo,
              readings: history,
              decimals: 0,
              height: 160,
              valueExtractor: (r) => r.humidity,
            ),
            const SizedBox(height: 16),
            SectionHeader(
              title: 'Recent Sensor History',
              subtitle: recentHistory.isEmpty
                  ? 'Temperature, humidity & MQ-4 archive'
                  : 'Latest ${recentHistory.length} readings (newest first)',
            ),
            const SizedBox(height: 10),
            if (recentHistory.isEmpty)
              const StateBannerCard(
                title: 'No Historical Readings Yet',
                message:
                    'No archived telemetry rows are loaded for this device yet.',
                icon: Icons.timeline_rounded,
              )
            else
              Card(
                child: Column(
                  children: [
                    for (int i = 0; i < recentHistory.length; i++) ...[
                      _HistoryRowTile(reading: recentHistory[i]),
                      if (i < recentHistory.length - 1)
                        const Divider(height: 1, color: AppTheme.borderSubtle),
                    ],
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _DiagnosticStat extends StatelessWidget {
  const _DiagnosticStat({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 11, color: AppTheme.textMuted),
        ),
        const SizedBox(height: 3),
        Text(
          value,
          style: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: AppTheme.textCharcoal,
          ),
        ),
      ],
    );
  }
}

class _HistoryRowTile extends StatelessWidget {
  const _HistoryRowTile({required this.reading});

  final SensorReading reading;

  @override
  Widget build(BuildContext context) {
    final tempStr = reading.temperature != null
        ? '${reading.temperature!.toStringAsFixed(1)}°C'
        : 'N/A';
    final humStr = reading.humidity != null
        ? '${reading.humidity!.toStringAsFixed(0)}%'
        : 'N/A';
    final mq4Str = reading.methanePpm != null
        ? '${reading.methanePpm!.toStringAsFixed(1)} PPM*'
        : (reading.mq4Voltage != null
            ? '${reading.mq4Voltage!.toStringAsFixed(3)} V'
            : 'N/A');

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  TimestampUtils.formatIst(reading.timestamp),
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textCharcoal,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  '${reading.displayHeadPosition} • ${reading.displayMovementStatus}',
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppTheme.textMuted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                mq4Str,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.primaryGreen,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '$tempStr • $humStr',
                style: const TextStyle(
                  fontSize: 11.5,
                  color: AppTheme.textMuted,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
