import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models/sensor_reading.dart';
import '../services/telemetry_provider.dart';
import '../theme/app_theme.dart';
import '../utils/timestamp_utils.dart';
import '../widgets/section_header.dart';
import '../widgets/telemetry_trend_chart.dart';

/// Screen D: Analytics
/// Interactive `fl_chart` trends for MQ-4 gas response, Temperature, and Humidity,
/// with IST session window filters and optional full-archive Firebase loading.
class AnalyticsScreen extends StatefulWidget {
  const AnalyticsScreen({super.key});

  @override
  State<AnalyticsScreen> createState() => _AnalyticsScreenState();
}

class _AnalyticsScreenState extends State<AnalyticsScreen> {
  String _selectedMeal = 'All';
  int _sampleLimit = 60; // 30, 60, or 0 (= all loaded)
  List<SensorReading>? _fullArchiveOverride;
  String? _archiveDeviceId;
  bool _loadingArchive = false;

  Future<void> _loadCompleteArchive(TelemetryProvider provider) async {
    setState(() => _loadingArchive = true);
    try {
      final rows = await provider.fetchCompleteHistory(provider.selectedDeviceId);
      if (!mounted) return;
      setState(() {
        _fullArchiveOverride = rows;
        _archiveDeviceId = provider.selectedDeviceId;
        _sampleLimit = 0;
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not fetch full archive: $e')),
      );
    } finally {
      if (mounted) {
        setState(() => _loadingArchive = false);
      }
    }
  }

  List<SensorReading> _applyFilters(List<SensorReading> source) {
    Iterable<SensorReading> list = source;

    if (_selectedMeal != 'All') {
      list = list.where((r) {
        final utc = TimestampUtils.toUtcDateTime(r.timestamp);
        if (utc == null) return false;
        final ist = utc.add(const Duration(hours: 5, minutes: 30));
        final hour = ist.hour;
        return switch (_selectedMeal) {
          'Morning' => hour >= 5 && hour < 12,
          'Lunch' => hour >= 12 && hour < 17,
          'Dinner' => hour >= 17 && hour < 23,
          _ => true,
        };
      });
    }

    final filtered = list.toList(growable: false);
    if (_sampleLimit > 0 && filtered.length > _sampleLimit) {
      return filtered.sublist(filtered.length - _sampleLimit);
    }
    return filtered;
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<TelemetryProvider>();
    final usingArchive = _fullArchiveOverride != null &&
        _archiveDeviceId == provider.selectedDeviceId;
    final rawHistory =
        usingArchive ? _fullArchiveOverride! : provider.selectedHistory;
    final filtered = _applyFilters(rawHistory);
    final hasPpm = filtered.any((r) => r.methanePpm != null);

    return RefreshIndicator(
      color: AppTheme.primaryGreen,
      onRefresh: () async {
        setState(() => _fullArchiveOverride = null);
        await provider.refresh();
      },
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        children: [
          SectionHeader(
            title: 'Sensor Analytics & Trends',
            subtitle:
                'Device: ${provider.selectedDeviceId} • ${filtered.length} points',
            trailing: TextButton.icon(
              onPressed:
                  _loadingArchive ? null : () => _loadCompleteArchive(provider),
              icon: _loadingArchive
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.cloud_download_outlined, size: 17),
              label: Text(usingArchive ? 'All Synced' : 'Load All'),
            ),
          ),
          const SizedBox(height: 12),

          // Session & Window Filters
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'IST Time-of-Day Session Filter',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textMuted,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: ['All', 'Morning', 'Lunch', 'Dinner'].map((meal) {
                      return ChoiceChip(
                        label: Text(meal),
                        selected: _selectedMeal == meal,
                        selectedColor: AppTheme.softGreenTint,
                        onSelected: (_) => setState(() => _selectedMeal = meal),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Sample Window',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textMuted,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      ChoiceChip(
                        label: const Text('Latest 30'),
                        selected: _sampleLimit == 30,
                        selectedColor: AppTheme.softGreenTint,
                        onSelected: (_) => setState(() => _sampleLimit = 30),
                      ),
                      ChoiceChip(
                        label: const Text('Latest 60'),
                        selected: _sampleLimit == 60,
                        selectedColor: AppTheme.softGreenTint,
                        onSelected: (_) => setState(() => _sampleLimit = 60),
                      ),
                      ChoiceChip(
                        label: Text('All (${rawHistory.length})'),
                        selected: _sampleLimit == 0,
                        selectedColor: AppTheme.softGreenTint,
                        onSelected: (_) => setState(() => _sampleLimit = 0),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),

          TelemetryTrendChart(
            title: 'MQ-4 Sensor Response Trend',
            subtitle: hasPpm
                ? 'Preliminary methane response (PPM*, uncalibrated)'
                : 'MQ-4 analog voltage response (V)',
            unit: hasPpm ? 'PPM*' : 'V',
            icon: Icons.air_rounded,
            lineColor: AppTheme.primaryGreen,
            readings: filtered,
            decimals: hasPpm ? 1 : 3,
            valueExtractor: (r) => hasPpm ? r.methanePpm : r.mq4Voltage,
          ),
          const SizedBox(height: 12),

          TelemetryTrendChart(
            title: 'Temperature Trend',
            subtitle: 'DHT11 ambient temperature (°C)',
            unit: '°C',
            icon: Icons.thermostat_rounded,
            lineColor: AppTheme.statusStale,
            readings: filtered,
            decimals: 1,
            valueExtractor: (r) => r.temperature,
          ),
          const SizedBox(height: 12),

          TelemetryTrendChart(
            title: 'Humidity Trend',
            subtitle: 'DHT11 relative humidity (%)',
            unit: '%',
            icon: Icons.water_drop_outlined,
            lineColor: AppTheme.statusInfo,
            readings: filtered,
            decimals: 0,
            valueExtractor: (r) => r.humidity,
          ),
        ],
      ),
    );
  }
}
