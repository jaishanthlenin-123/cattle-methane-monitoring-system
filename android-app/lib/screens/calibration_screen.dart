import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models/calibration_command.dart';
import '../models/calibration_state.dart';
import '../services/telemetry_provider.dart';
import '../theme/app_theme.dart';
import '../utils/timestamp_utils.dart';
import '../widgets/auth_sheet.dart';
import '../widgets/section_header.dart';
import '../widgets/status_badge.dart';

/// Screen F: Calibration & Remote Device Control
/// Mirrors the two-stage ESP32 workflow (`calibrate_imu`, `calibrate_reference`),
/// `set_axes` mounting polarity toggles, and `reset_calibration` via
/// `/devices/<id>/calibration_command` (role-gated per `database.rules.json`).
class CalibrationScreen extends StatefulWidget {
  const CalibrationScreen({super.key});

  @override
  State<CalibrationScreen> createState() => _CalibrationScreenState();
}

class _CalibrationScreenState extends State<CalibrationScreen> {
  String? _lastSyncedDeviceId;
  int? _lastSyncedCalTs;
  bool _invertPitch = false;
  bool _invertRoll = false;
  bool _invertYaw = false;
  String? _dispatchError;

  void _syncAxesFromDevice(String deviceId, CalibrationState cal) {
    if (_lastSyncedDeviceId != deviceId || _lastSyncedCalTs != cal.timestamp) {
      _lastSyncedDeviceId = deviceId;
      _lastSyncedCalTs = cal.timestamp;
      _invertPitch = cal.invertPitch;
      _invertRoll = cal.invertRoll;
      _invertYaw = cal.invertYaw;
    }
  }

  Future<void> _confirmAndDispatch({
    required TelemetryProvider provider,
    required String title,
    required String description,
    required String action,
    bool? invertPitch,
    bool? invertRoll,
    bool? invertYaw,
    bool isDestructive = false,
  }) async {
    if (!provider.canSendCalibration) {
      await showAuthBottomSheet(context);
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(description),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: isDestructive
                ? ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.statusOffline,
                  )
                : null,
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Send Command'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() => _dispatchError = null);
    final err = await provider.sendCalibrationCommand(
      action: action,
      invertPitch: invertPitch,
      invertRoll: invertRoll,
      invertYaw: invertYaw,
    );
    if (!mounted) return;
    if (err != null) {
      setState(() => _dispatchError = err);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Sent "$action" to ${provider.selectedDeviceId}. ESP32 polls every 5s.',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<TelemetryProvider>();
    final cal = provider.calibrationState;
    final cmd = provider.latestCalibrationCommand;
    final devices = provider.devices;
    _syncAxesFromDevice(provider.selectedDeviceId, cal);

    final busy = provider.calibrationDispatching;
    final controlsEnabled = provider.canSendCalibration && !busy;

    return RefreshIndicator(
      color: AppTheme.primaryGreen,
      onRefresh: () => provider.refresh(),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        children: [
          SectionHeader(
            title: 'MPU6050 Calibration',
            subtitle: 'Device: ${provider.selectedDeviceId}',
            trailing: StatusBadge(
              label: cal.isFullyCalibrated ? 'Calibrated' : cal.status,
              color: cal.isFullyCalibrated
                  ? AppTheme.statusLive
                  : AppTheme.statusStale,
            ),
          ),
          const SizedBox(height: 12),

          if (devices.length > 1) ...[
            Card(
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                child: DropdownButtonFormField<String>(
                  initialValue: devices
                          .any((d) => d.deviceId == provider.selectedDeviceId)
                      ? provider.selectedDeviceId
                      : null,
                  decoration: const InputDecoration(
                    labelText: 'Target Wearable Device',
                    border: OutlineInputBorder(),
                    contentPadding:
                        EdgeInsets.symmetric(horizontal: 12, vertical: 8),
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
              ),
            ),
            const SizedBox(height: 12),
          ],

          // Role / Sign-In Gate Banner
          if (!provider.canSendCalibration) ...[
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.lock_outline_rounded,
                            color: AppTheme.primaryGreen, size: 20),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            provider.isSignedIn
                                ? 'Calibration Role Required'
                                : 'Read-Only Public Calibration Status',
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.textCharcoal,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      provider.isSignedIn
                          ? 'Signed in as ${provider.authEmail ?? 'user'}, but role "${provider.userRole ?? 'unassigned'}" cannot send hardware commands. Ask an administrator to grant researcher/admin access under /user_roles.'
                          : 'Remote calibration commands require Firebase researcher or admin sign-in per security rules.',
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppTheme.textMuted,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: () => showAuthBottomSheet(context),
                        icon: Icon(
                          provider.isSignedIn
                              ? Icons.verified_user_outlined
                              : Icons.login_rounded,
                        ),
                        label: Text(
                          provider.isSignedIn
                              ? 'Manage Account'
                              : 'Sign In to Calibrate',
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],

          // Live Command / Error Feedback Card
          if (_dispatchError != null || cmd != null) ...[
            _CommandFeedbackBanner(
              dispatchError: _dispatchError,
              command: cmd,
            ),
            const SizedBox(height: 12),
          ],

          // Current NVS Calibration Status Card
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Calibration Status Summary',
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.textCharcoal,
                    ),
                  ),
                  const SizedBox(height: 10),
                  _StatusRow(
                    label: 'IMU Sensor Calibration (Gyro + Gravity)',
                    value: cal.imuCalibrated ? 'Calibrated' : 'Not Calibrated',
                    ok: cal.imuCalibrated,
                  ),
                  const Divider(height: 16, color: AppTheme.borderSubtle),
                  _StatusRow(
                    label: 'Muzzle Neutral Reference',
                    value: cal.refCalibrated ? 'Calibrated' : 'Not Calibrated',
                    ok: cal.refCalibrated,
                  ),
                  if (cal.refPitch != null && cal.refRoll != null) ...[
                    const Divider(height: 16, color: AppTheme.borderSubtle),
                    Text(
                      'Neutral Offset: Pitch ${cal.refPitch!.toStringAsFixed(1)}°, Roll ${cal.refRoll!.toStringAsFixed(1)}°',
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppTheme.textMuted,
                      ),
                    ),
                  ],
                  if (cal.timestamp != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Updated (IST): ${TimestampUtils.formatIst(cal.timestamp)}',
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: AppTheme.textMuted,
                      ),
                    ),
                  ],
                  if (cal.message != null && cal.message!.trim().isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      'ESP32 Note: ${cal.message}',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: AppTheme.textCharcoal,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),

          // Stage 1: Calibrate IMU
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Step 1: Calibrate IMU (Gyroscope & Gravity)',
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.textCharcoal,
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Keep the wearable completely stationary on a flat level surface while 1,000 samples are collected. Calibration is rejected automatically if movement is detected.',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: AppTheme.textMuted,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: controlsEnabled
                          ? () => _confirmAndDispatch(
                                provider: provider,
                                title: 'Calibrate IMU',
                                description:
                                    'Send "calibrate_imu" to ${provider.selectedDeviceId}? Ensure the wearable is completely stationary on a flat surface for ~5 seconds.',
                                action: 'calibrate_imu',
                              )
                          : null,
                      icon: const Icon(Icons.compass_calibration_rounded),
                      label: const Text('Calibrate IMU'),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),

          // Stage 2: Set Neutral Reference
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Step 2: Set Neutral Head Reference',
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.textCharcoal,
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Mount the wearable in its normal muzzle position and place the cow\'s head in a comfortable neutral posture before triggering reference calibration.',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: AppTheme.textMuted,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: controlsEnabled
                          ? () => _confirmAndDispatch(
                                provider: provider,
                                title: 'Set Neutral Reference',
                                description:
                                    'Capture the current neutral head posture as zero reference on ${provider.selectedDeviceId}?',
                                action: 'calibrate_reference',
                              )
                          : null,
                      icon: const Icon(Icons.center_focus_strong_rounded),
                      label: const Text('Set Neutral Reference'),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),

          // Axis Polarity Configuration
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Mounting Axis Polarity',
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.textCharcoal,
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Adjust if physical enclosure orientation inverts pitch, roll, or yaw axes.',
                    style: TextStyle(fontSize: 12, color: AppTheme.textMuted),
                  ),
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Invert Pitch Axis'),
                    value: _invertPitch,
                    activeTrackColor: AppTheme.secondaryGreen,
                    onChanged: controlsEnabled
                        ? (v) => setState(() => _invertPitch = v)
                        : null,
                  ),
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Invert Roll Axis'),
                    value: _invertRoll,
                    activeTrackColor: AppTheme.secondaryGreen,
                    onChanged: controlsEnabled
                        ? (v) => setState(() => _invertRoll = v)
                        : null,
                  ),
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Invert Yaw Axis'),
                    value: _invertYaw,
                    activeTrackColor: AppTheme.secondaryGreen,
                    onChanged: controlsEnabled
                        ? (v) => setState(() => _invertYaw = v)
                        : null,
                  ),
                  const SizedBox(height: 6),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: controlsEnabled
                          ? () => _confirmAndDispatch(
                                provider: provider,
                                title: 'Update Axis Polarity',
                                description:
                                    'Save axis inversion settings (Pitch: $_invertPitch, Roll: $_invertRoll, Yaw: $_invertYaw) to ESP32 NVS on ${provider.selectedDeviceId}?',
                                action: 'set_axes',
                                invertPitch: _invertPitch,
                                invertRoll: _invertRoll,
                                invertYaw: _invertYaw,
                              )
                          : null,
                      icon: const Icon(Icons.swap_vert_rounded),
                      label: const Text('Save Axis Polarity'),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),

          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: AppTheme.statusOffline,
                side: const BorderSide(color: AppTheme.statusOffline),
              ),
              onPressed: controlsEnabled
                  ? () => _confirmAndDispatch(
                        provider: provider,
                        title: 'Reset Calibration',
                        description:
                            'Clear saved IMU biases and neutral head reference offsets from ESP32 NVS on ${provider.selectedDeviceId}?',
                        action: 'reset_calibration',
                        isDestructive: true,
                      )
                  : null,
              icon: const Icon(Icons.restart_alt_rounded),
              label: const Text('Reset Calibration'),
            ),
          ),
        ],
      ),
    );
  }
}

class _CommandFeedbackBanner extends StatelessWidget {
  const _CommandFeedbackBanner({
    this.dispatchError,
    this.command,
  });

  final String? dispatchError;
  final CalibrationCommand? command;

  @override
  Widget build(BuildContext context) {
    late final Color color;
    late final IconData icon;
    late final String title;
    late final String message;

    if (dispatchError != null) {
      color = AppTheme.statusOffline;
      icon = Icons.error_outline_rounded;
      title = 'Command Dispatch Failed';
      message = dispatchError!;
    } else if (command!.isPending) {
      color = AppTheme.statusInfo;
      icon = Icons.hourglass_top_rounded;
      title = 'Pending Command: ${command!.action ?? 'calibration'}';
      message = 'Waiting for ESP32 device to acknowledge and apply...';
    } else if (command!.isCompleted) {
      color = AppTheme.statusLive;
      icon = Icons.check_circle_outline_rounded;
      title = 'Completed: ${command!.action ?? 'calibration'}';
      message = command!.message ?? 'Calibration completed cleanly.';
    } else {
      color = AppTheme.statusOffline;
      icon = Icons.cancel_outlined;
      title = 'Rejected: ${command!.action ?? 'calibration'}';
      message = command!.message ?? 'Command was rejected by ESP32.';
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: color.withAlpha(20),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withAlpha(90)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: color,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  message,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: AppTheme.textCharcoal,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusRow extends StatelessWidget {
  const _StatusRow({
    required this.label,
    required this.value,
    required this.ok,
  });

  final String label;
  final String value;
  final bool ok;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: const TextStyle(fontSize: 13, color: AppTheme.textCharcoal),
          ),
        ),
        StatusBadge(
          label: value,
          color: ok ? AppTheme.statusLive : AppTheme.statusStale,
        ),
      ],
    );
  }
}
