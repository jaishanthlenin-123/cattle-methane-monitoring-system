import 'package:intl/intl.dart';

enum DeviceConnectivityState { live, stale, offline, unknown }

/// Timestamp conversion and freshness helpers consistent with the web dashboard.
/// Firmware pushes Unix seconds when NTP synced (`time_synced: true`) or boot
/// uptime seconds (`millis() / 1000`) when unsynced.
class TimestampUtils {
  TimestampUtils._();

  static const Duration liveWindow = Duration(seconds: 15);
  static const Duration staleWindow = Duration(minutes: 2);
  static const Duration istOffset = Duration(hours: 5, minutes: 30);

  /// Returns `DateTime` in UTC if [rawTimestamp] represents a calendar epoch
  /// (seconds or milliseconds). Returns `null` if missing or boot uptime.
  static DateTime? toUtcDateTime(num? rawTimestamp) {
    if (rawTimestamp == null || rawTimestamp <= 0) return null;
    final int val = rawTimestamp.toInt();
    // Seconds (~10 digits) vs milliseconds (~13 digits)
    final int ms = val > 100000000000 ? val : val * 1000;
    // Values below 1e12 ms (~year 2001) represent boot uptime seconds
    if (ms < 1000000000000) return null;
    return DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
  }

  /// Formats a Firebase timestamp in Indian Standard Time (`DD-MM-YYYY hh:mm:ss AM/PM`).
  static String formatIst(num? rawTimestamp) {
    if (rawTimestamp == null || rawTimestamp <= 0) return 'N/A';
    final utc = toUtcDateTime(rawTimestamp);
    if (utc == null) {
      return 'Uptime: ${rawTimestamp.toInt()}s (Unsynced)';
    }
    final ist = utc.add(istOffset);
    return DateFormat('dd-MM-yyyy hh:mm:ss a').format(ist);
  }

  /// Short readable time label (`hh:mm:ss a`) for compact cards & charts.
  static String formatShortIst(num? rawTimestamp) {
    if (rawTimestamp == null || rawTimestamp <= 0) return 'N/A';
    final utc = toUtcDateTime(rawTimestamp);
    if (utc == null) return '${rawTimestamp.toInt()}s';
    final ist = utc.add(istOffset);
    return DateFormat('hh:mm:ss a').format(ist);
  }

  /// Evaluates whether a reading is live, stale, or offline compared to UTC now.
  /// Never treats unsynced or missing timestamps as live.
  static DeviceConnectivityState evaluateConnectivity(
    num? rawTimestamp, {
    DateTime? nowUtc,
  }) {
    final utc = toUtcDateTime(rawTimestamp);
    if (utc == null) return DeviceConnectivityState.unknown;

    final referenceNow = (nowUtc ?? DateTime.now().toUtc());
    final age = referenceNow.difference(utc);
    if (age.abs() <= liveWindow) {
      return DeviceConnectivityState.live;
    }
    if (age <= staleWindow && !age.isNegative) {
      return DeviceConnectivityState.stale;
    }
    return DeviceConnectivityState.offline;
  }
}
