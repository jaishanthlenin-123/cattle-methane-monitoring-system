import '../utils/timestamp_utils.dart';
import 'calibration_state.dart';
import 'sensor_reading.dart';

/// Represents a cattle wearable device registered in Firebase RTDB.
class CattleDevice {
  const CattleDevice({
    required this.deviceId,
    this.latestReading,
    this.calibrationState = const CalibrationState(),
    this.history = const [],
  });

  final String deviceId;
  final SensorReading? latestReading;
  final CalibrationState calibrationState;
  final List<SensorReading> history;

  DeviceConnectivityState get connectivity =>
      TimestampUtils.evaluateConnectivity(latestReading?.timestamp);

  bool get isOnline => connectivity == DeviceConnectivityState.live;

  CattleDevice copyWith({
    SensorReading? latestReading,
    CalibrationState? calibrationState,
    List<SensorReading>? history,
  }) {
    return CattleDevice(
      deviceId: deviceId,
      latestReading: latestReading ?? this.latestReading,
      calibrationState: calibrationState ?? this.calibrationState,
      history: history ?? this.history,
    );
  }
}
