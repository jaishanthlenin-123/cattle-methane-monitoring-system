import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../services/telemetry_provider.dart';
import '../theme/app_theme.dart';
import '../utils/timestamp_utils.dart';
import '../widgets/empty_state_card.dart';
import '../widgets/section_header.dart';
import '../widgets/status_badge.dart';
import 'cow_details_screen.dart';

/// Screen B: Cow / Device Monitoring
/// Lists cattle wearable devices discovered from Firebase without inventing records.
class DeviceListScreen extends StatelessWidget {
  const DeviceListScreen({super.key});

  Future<void> _promptAddDevice(BuildContext context) async {
    final controller = TextEditingController();
    final provider = context.read<TelemetryProvider>();

    final entered = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Watch Device ID'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(
            labelText: 'Device ID',
            hintText: 'e.g. cow_014',
            border: OutlineInputBorder(),
          ),
          autofocus: true,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            child: const Text('Check & Add'),
          ),
        ],
      ),
    );
    controller.dispose();

    if (entered == null || entered.isEmpty) return;
    final found = await provider.probeAndAddDevice(entered);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          found
              ? 'Subscribed to live Firebase stream for $entered.'
              : 'No telemetry record found in Firebase for "$entered".',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<TelemetryProvider>();
    final devices = provider.devices;

    return RefreshIndicator(
      color: AppTheme.primaryGreen,
      onRefresh: () => provider.refresh(),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        children: [
          SectionHeader(
            title: 'Cattle Wearables',
            subtitle: 'Select a device to inspect live telemetry and history',
            trailing: TextButton.icon(
              onPressed: () => _promptAddDevice(context),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Add ID'),
            ),
          ),
          const SizedBox(height: 12),
          if (devices.isEmpty)
            const StateBannerCard(
              title: 'No Devices Discovered Yet',
              message:
                  'Pull down to refresh or tap "+ Add ID" to monitor a public wearable (e.g. cow_014). Signed-in researchers and admins automatically load their assigned or registered devices.',
              icon: Icons.devices_other_rounded,
              color: AppTheme.primaryGreen,
            )
          else
          ...devices.map((device) {
            final r = device.latestReading;
            final mq4Text = r?.methanePpm != null
                ? '${r!.methanePpm!.toStringAsFixed(1)} PPM'
                : (r?.mq4Voltage != null
                    ? '${r!.mq4Voltage!.toStringAsFixed(3)} V'
                    : 'N/A');

            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Card(
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () {
                    provider.selectDevice(device.deviceId);
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) =>
                            CowDetailsScreen(deviceId: device.deviceId),
                      ),
                    );
                  },
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.pets_rounded,
                                size: 20, color: AppTheme.primaryGreen),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                device.deviceId,
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                  color: AppTheme.textCharcoal,
                                ),
                              ),
                            ),
                            StatusBadge.fromConnectivity(device.connectivity),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Last Reading: ${TimestampUtils.formatIst(r?.timestamp)}',
                          style: const TextStyle(
                              fontSize: 12, color: AppTheme.textMuted),
                        ),
                        const Divider(height: 18, color: AppTheme.borderSubtle),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            _MiniMetric(
                              label: 'Temp',
                              value: r?.temperature != null
                                  ? '${r!.temperature!.toStringAsFixed(1)} °C'
                                  : 'N/A',
                            ),
                            _MiniMetric(
                              label: 'Humidity',
                              value: r?.humidity != null
                                  ? '${r!.humidity!.toStringAsFixed(0)} %'
                                  : 'N/A',
                            ),
                            _MiniMetric(label: 'MQ-4', value: mq4Text),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          }),
        ],
      ),
    );
  }
}

class _MiniMetric extends StatelessWidget {
  const _MiniMetric({required this.label, required this.value});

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
        const SizedBox(height: 2),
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
