import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../services/csv_export_service.dart';
import '../services/telemetry_provider.dart';
import '../theme/app_theme.dart';
import '../utils/timestamp_utils.dart';
import '../widgets/section_header.dart';

/// Screen E: Data Export
/// Generates and shares 24-column CSV datasets (raw + IST timestamps) matching
/// the web dashboard export format via Android Share Sheet.
class ExportScreen extends StatefulWidget {
  const ExportScreen({super.key});

  @override
  State<ExportScreen> createState() => _ExportScreenState();
}

class _ExportScreenState extends State<ExportScreen> {
  bool _exportingLoaded = false;
  bool _exportingFull = false;
  String? _statusMessage;
  bool _isError = false;

  Future<void> _exportLoaded(TelemetryProvider provider) async {
    final readings = provider.selectedHistory;
    if (readings.isEmpty) {
      setState(() {
        _statusMessage = 'No loaded historical readings available to export.';
        _isError = true;
      });
      return;
    }

    setState(() {
      _exportingLoaded = true;
      _statusMessage = null;
      _isError = false;
    });

    try {
      await CsvExportService.exportAndShare(
        deviceId: provider.selectedDeviceId,
        readings: readings,
        suffix: 'recent_${readings.length}',
      );
      if (!mounted) return;
      setState(() {
        _statusMessage =
            'Exported ${readings.length} readings for ${provider.selectedDeviceId}.';
        _isError = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusMessage = 'CSV export failed: $e';
        _isError = true;
      });
    } finally {
      if (mounted) {
        setState(() => _exportingLoaded = false);
      }
    }
  }

  Future<void> _exportFullFirebase(TelemetryProvider provider) async {
    setState(() {
      _exportingFull = true;
      _statusMessage = null;
      _isError = false;
    });

    try {
      final allReadings =
          await provider.fetchCompleteHistory(provider.selectedDeviceId);
      if (!mounted) return;
      if (allReadings.isEmpty) {
        setState(() {
          _statusMessage =
              'No Firebase history records found for ${provider.selectedDeviceId}.';
          _isError = true;
        });
        return;
      }

      await CsvExportService.exportAndShare(
        deviceId: provider.selectedDeviceId,
        readings: allReadings,
        suffix: 'complete_history',
      );
      if (!mounted) return;
      setState(() {
        _statusMessage =
            'Exported complete Firebase archive (${allReadings.length} readings) for ${provider.selectedDeviceId}.';
        _isError = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusMessage = 'Full history export failed: $e';
        _isError = true;
      });
    } finally {
      if (mounted) {
        setState(() => _exportingFull = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<TelemetryProvider>();
    final devices = provider.devices;
    final history = provider.selectedHistory;
    final recordCount = history.length;
    final oldestTs = history.isNotEmpty ? history.first.timestamp : null;
    final newestTs = history.isNotEmpty ? history.last.timestamp : null;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      children: [
        const SectionHeader(
          title: 'CSV Dataset Export',
          subtitle: 'Export Firebase history with raw & IST timestamps',
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (devices.length > 1) ...[
                  const Text(
                    'Select Device',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textMuted,
                    ),
                  ),
                  const SizedBox(height: 6),
                  DropdownButtonFormField<String>(
                    initialValue: devices
                            .any((d) => d.deviceId == provider.selectedDeviceId)
                        ? provider.selectedDeviceId
                        : null,
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      contentPadding:
                          EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    ),
                    items: devices
                        .map(
                          (d) => DropdownMenuItem<String>(
                            value: d.deviceId,
                            child: Text(d.deviceId),
                          ),
                        )
                        .toList(),
                    onChanged: (val) {
                      if (val != null) provider.selectDevice(val);
                    },
                  ),
                  const SizedBox(height: 12),
                ] else ...[
                  Row(
                    children: [
                      const Icon(Icons.table_chart_outlined,
                          color: AppTheme.primaryGreen, size: 22),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Device: ${provider.selectedDeviceId}',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.textCharcoal,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                ],
                Text(
                  'Loaded recent history: $recordCount readings',
                  style: const TextStyle(fontSize: 13, color: AppTheme.textMuted),
                ),
                if (oldestTs != null && newestTs != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    'Window: ${TimestampUtils.formatShortIst(oldestTs)} -> ${TimestampUtils.formatShortIst(newestTs)} IST',
                    style:
                        const TextStyle(fontSize: 12, color: AppTheme.textMuted),
                  ),
                ],
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: (_exportingLoaded ||
                            _exportingFull ||
                            recordCount == 0)
                        ? null
                        : () => _exportLoaded(provider),
                    icon: _exportingLoaded
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.download_rounded),
                    label: Text(
                      _exportingLoaded
                          ? 'Preparing CSV...'
                          : 'Export Loaded History ($recordCount rows)',
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: (_exportingLoaded || _exportingFull)
                        ? null
                        : () => _exportFullFirebase(provider),
                    icon: _exportingFull
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.cloud_download_outlined),
                    label: Text(
                      _exportingFull
                          ? 'Fetching Full Archive...'
                          : 'Fetch & Export Complete Firebase History',
                    ),
                  ),
                ),
                if (_statusMessage != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: (_isError
                              ? AppTheme.statusOffline
                              : AppTheme.statusLive)
                          .withAlpha(20),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      _statusMessage!,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                        color: _isError
                            ? AppTheme.statusOffline
                            : AppTheme.primaryGreen,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        const Card(
          child: Padding(
            padding: EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Included Export Columns (24 Fields)',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textCharcoal,
                  ),
                ),
                SizedBox(height: 8),
                Text(
                  '• Timestamps: timestamp (Unix/uptime), timestamp_ist (IST DD-MM-YYYY HH:MM:SS AM/PM)\n'
                  '• Environment & Gas: device_id, temperature, humidity, mq4_adc, mq4_voltage, mq4DO, methane_ppm\n'
                  '• Power: battery_v, battery_pct\n'
                  '• Inertial & Orientation: imu.ax/ay/az, imu.gx/gy/gz, imu.roll/pitch/yaw, cow_head_position, cow_side_tilt, cow_head_turning, cow_movement_status',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: AppTheme.textMuted,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
