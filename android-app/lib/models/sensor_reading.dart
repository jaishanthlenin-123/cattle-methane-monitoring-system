/// IMU 6-DoF telemetry & complementary filter angles pushed by ESP32.
class ImuData {
  const ImuData({
    this.ax,
    this.ay,
    this.az,
    this.gx,
    this.gy,
    this.gz,
    this.roll,
    this.pitch,
    this.yaw,
    this.relRoll,
    this.relPitch,
  });

  final double? ax;
  final double? ay;
  final double? az;
  final double? gx;
  final double? gy;
  final double? gz;
  final double? roll;
  final double? pitch;
  final double? yaw;
  final double? relRoll;
  final double? relPitch;

  factory ImuData.fromMap(Map<dynamic, dynamic>? map) {
    if (map == null) return const ImuData();
    return ImuData(
      ax: _toDouble(map['ax']),
      ay: _toDouble(map['ay']),
      az: _toDouble(map['az']),
      gx: _toDouble(map['gx']),
      gy: _toDouble(map['gy']),
      gz: _toDouble(map['gz']),
      roll: _toDouble(map['roll']),
      pitch: _toDouble(map['pitch']),
      yaw: _toDouble(map['yaw']),
      relRoll: _toDouble(map['rel_roll']),
      relPitch: _toDouble(map['rel_pitch']),
    );
  }
}

/// Null-safe sensor reading model matching `/devices/<id>/current` & `/history`.
class SensorReading {
  const SensorReading({
    required this.deviceId,
    this.timestamp,
    this.timeSynced = false,
    this.temperature,
    this.humidity,
    this.mq4Adc,
    this.mq4Voltage,
    this.methanePpm,
    this.mq4Do,
    this.batteryV,
    this.batteryPct,
    this.imu = const ImuData(),
    this.cowHeadPosition,
    this.cowSideTilt,
    this.cowHeadTurning,
    this.cowMovementStatus,
    this.imuCalibrated,
    this.refCalibrated,
  });

  final String deviceId;
  final int? timestamp;
  final bool timeSynced;
  final double? temperature;
  final double? humidity;
  final int? mq4Adc;
  final double? mq4Voltage;
  final double? methanePpm;
  final int? mq4Do;
  final double? batteryV;
  final double? batteryPct;
  final ImuData imu;
  final String? cowHeadPosition;
  final String? cowSideTilt;
  final String? cowHeadTurning;
  final String? cowMovementStatus;
  final bool? imuCalibrated;
  final bool? refCalibrated;

  String get displayHeadPosition =>
      (cowHeadPosition != null && cowHeadPosition!.trim().isNotEmpty)
          ? cowHeadPosition!
          : 'Unknown';

  String get displaySideTilt =>
      (cowSideTilt != null && cowSideTilt!.trim().isNotEmpty)
          ? cowSideTilt!
          : 'Unknown';

  String get displayHeadTurning =>
      (cowHeadTurning != null && cowHeadTurning!.trim().isNotEmpty)
          ? cowHeadTurning!
          : 'Unknown';

  String get displayMovementStatus =>
      (cowMovementStatus != null && cowMovementStatus!.trim().isNotEmpty)
          ? cowMovementStatus!
          : 'Unknown';

  factory SensorReading.fromMap(
    Map<dynamic, dynamic> map, {
    String fallbackDeviceId = 'cow_014',
  }) {
    final imuRaw = map['imu'];
    return SensorReading(
      deviceId: (map['device_id']?.toString().trim().isNotEmpty ?? false)
          ? map['device_id'].toString()
          : fallbackDeviceId,
      timestamp: _toInt(map['timestamp']),
      timeSynced: map['time_synced'] == true,
      temperature: _toDouble(map['temperature']),
      humidity: _toDouble(map['humidity']),
      mq4Adc: _toInt(map['mq4_adc']),
      mq4Voltage: _toDouble(map['mq4_voltage']),
      methanePpm: _toDouble(map['methane_ppm']),
      mq4Do: _toInt(map['mq4_do'] ?? map['mq4DO']),
      batteryV: _toDouble(map['battery_v']),
      batteryPct: _toDouble(map['battery_pct']),
      imu: imuRaw is Map ? ImuData.fromMap(imuRaw) : const ImuData(),
      cowHeadPosition: map['cow_head_position']?.toString(),
      cowSideTilt: map['cow_side_tilt']?.toString(),
      cowHeadTurning: map['cow_head_turning']?.toString(),
      cowMovementStatus: map['cow_movement_status']?.toString(),
      imuCalibrated:
          map['imu_calibrated'] is bool ? map['imu_calibrated'] as bool : null,
      refCalibrated:
          map['ref_calibrated'] is bool ? map['ref_calibrated'] as bool : null,
    );
  }
}

double? _toDouble(dynamic val) {
  if (val == null) return null;
  if (val is num) return val.toDouble();
  return double.tryParse(val.toString());
}

int? _toInt(dynamic val) {
  if (val == null) return null;
  if (val is int) return val;
  if (val is num) return val.toInt();
  return int.tryParse(val.toString());
}
