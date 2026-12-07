/// Mirrors `/devices/<id>/calibration_command` exchanged between mobile/web UI
/// and the ESP32 firmware (`calibrate_imu`, `calibrate_reference`, `reset_calibration`, `set_axes`).
class CalibrationCommand {
  const CalibrationCommand({
    this.action,
    this.commandId,
    this.status,
    this.requestedBy,
    this.message,
    this.invertPitch,
    this.invertRoll,
    this.invertYaw,
  });

  final String? action;
  final int? commandId;
  final String? status;
  final String? requestedBy;
  final String? message;
  final bool? invertPitch;
  final bool? invertRoll;
  final bool? invertYaw;

  bool get isPending => status == 'pending';
  bool get isCompleted => status == 'completed';
  bool get isRejected => status == 'rejected';

  factory CalibrationCommand.fromMap(Map<dynamic, dynamic>? map) {
    if (map == null) return const CalibrationCommand();
    return CalibrationCommand(
      action: map['action']?.toString(),
      commandId: (map['command_id'] as num?)?.toInt(),
      status: map['status']?.toString(),
      requestedBy: map['requested_by']?.toString(),
      message: map['message']?.toString(),
      invertPitch:
          map['invert_pitch'] is bool ? map['invert_pitch'] as bool : null,
      invertRoll:
          map['invert_roll'] is bool ? map['invert_roll'] as bool : null,
      invertYaw: map['invert_yaw'] is bool ? map['invert_yaw'] as bool : null,
    );
  }

  /// Builds the exact payload required by `firebase/database.rules.json` and `main.ino`.
  static Map<String, dynamic> buildPayload({
    required String action,
    required int commandId,
    required String requestedBy,
    bool? invertPitch,
    bool? invertRoll,
    bool? invertYaw,
  }) {
    final map = <String, dynamic>{
      'action': action,
      'command_id': commandId,
      'status': 'pending',
      'requested_by': requestedBy,
    };
    if (action == 'set_axes') {
      map['invert_pitch'] = invertPitch ?? false;
      map['invert_roll'] = invertRoll ?? false;
      map['invert_yaw'] = invertYaw ?? false;
    }
    return map;
  }
}
