/// Verified Firebase Realtime Database endpoint and node paths
/// matching `firmware/main/main.ino`, `dashboard/index.html`, and
/// `firebase/database.rules.json`.
class FirebasePaths {
  FirebasePaths._();

  static const String databaseUrl =
      'https://cattle-moniter-default-rtdb.asia-southeast1.firebasedatabase.app';
  static const String defaultDeviceId = 'cow_014';

  static String deviceRoot(String deviceId) => 'devices/$deviceId';
  static String current(String deviceId) => 'devices/$deviceId/current';
  static String history(String deviceId) => 'devices/$deviceId/history';
  static String aiAnalysis(String deviceId) => 'devices/$deviceId/ai_analysis';
  static String calibrationStatus(String deviceId) =>
      'devices/$deviceId/calibration_status';
  static String calibrationCommand(String deviceId) =>
      'devices/$deviceId/calibration_command';
  static String userRole(String uid) => 'user_roles/$uid';
  static String userDevices(String uid) => 'user_devices/$uid';
  static const String registeredDevicesRoot = 'registered_devices';
  static String registeredDevice(String deviceId) =>
      'registered_devices/$deviceId';
}
