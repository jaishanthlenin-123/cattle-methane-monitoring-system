/// Mirrors `/devices/<id>/calibration_status` published by `firmware/main/main.ino`.
class CalibrationState {
  const CalibrationState({
    this.imuCalibrated = false,
    this.refCalibrated = false,
    this.status = 'Not Calibrated',
    this.gxBias,
    this.gyBias,
    this.gzBias,
    this.axBias,
    this.ayBias,
    this.azBias,
    this.accScale,
    this.refPitch,
    this.refRoll,
    this.invertPitch = false,
    this.invertRoll = false,
    this.invertYaw = false,
    this.message,
    this.timestamp,
  });

  final bool imuCalibrated;
  final bool refCalibrated;
  final String status;
  final double? gxBias;
  final double? gyBias;
  final double? gzBias;
  final double? axBias;
  final double? ayBias;
  final double? azBias;
  final double? accScale;
  final double? refPitch;
  final double? refRoll;
  final bool invertPitch;
  final bool invertRoll;
  final bool invertYaw;
  final String? message;
  final int? timestamp;

  bool get isFullyCalibrated => imuCalibrated && refCalibrated;

  factory CalibrationState.fromMap(Map<dynamic, dynamic>? map) {
    if (map == null) return const CalibrationState();
    return CalibrationState(
      imuCalibrated: map['imu_calibrated'] == true,
      refCalibrated: map['ref_calibrated'] == true,
      status: map['status']?.toString() ?? 'Not Calibrated',
      gxBias: _numToDouble(map['gx_bias']),
      gyBias: _numToDouble(map['gy_bias']),
      gzBias: _numToDouble(map['gz_bias']),
      axBias: _numToDouble(map['ax_bias']),
      ayBias: _numToDouble(map['ay_bias']),
      azBias: _numToDouble(map['az_bias']),
      accScale: _numToDouble(map['acc_scale']),
      refPitch: _numToDouble(map['ref_pitch']),
      refRoll: _numToDouble(map['ref_roll']),
      invertPitch: map['invert_pitch'] == true,
      invertRoll: map['invert_roll'] == true,
      invertYaw: map['invert_yaw'] == true,
      message: map['message']?.toString(),
      timestamp: (map['timestamp'] as num?)?.toInt(),
    );
  }

  static double? _numToDouble(dynamic v) => v is num ? v.toDouble() : null;
}
