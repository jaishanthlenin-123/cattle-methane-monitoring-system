import 'dart:io';

import 'package:csv/csv.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../models/sensor_reading.dart';
import '../utils/timestamp_utils.dart';

/// Builds CSV datasets matching the web dashboard's 24-column export schema
/// (including both raw Unix `timestamp` and formatted `timestamp_ist`).
class CsvExportService {
  CsvExportService._();

  static const List<String> headers = [
    'timestamp',
    'timestamp_ist',
    'device_id',
    'temperature',
    'humidity',
    'mq4_adc',
    'mq4_voltage',
    'mq4DO',
    'methane_ppm',
    'battery_v',
    'battery_pct',
    'imu.ax',
    'imu.ay',
    'imu.az',
    'imu.gx',
    'imu.gy',
    'imu.gz',
    'imu.roll',
    'imu.pitch',
    'imu.yaw',
    'cow_head_position',
    'cow_side_tilt',
    'cow_head_turning',
    'cow_movement_status',
  ];

  static String buildCsvContent(List<SensorReading> readings) {
    final rows = <List<dynamic>>[headers];

    for (final r in readings) {
      rows.add([
        r.timestamp ?? '',
        TimestampUtils.formatIst(r.timestamp),
        r.deviceId,
        r.temperature ?? '',
        r.humidity ?? '',
        r.mq4Adc ?? '',
        r.mq4Voltage ?? '',
        r.mq4Do ?? '',
        r.methanePpm ?? '',
        r.batteryV ?? '',
        r.batteryPct ?? '',
        r.imu.ax ?? '',
        r.imu.ay ?? '',
        r.imu.az ?? '',
        r.imu.gx ?? '',
        r.imu.gy ?? '',
        r.imu.gz ?? '',
        r.imu.roll ?? '',
        r.imu.pitch ?? '',
        r.imu.yaw ?? '',
        r.displayHeadPosition,
        r.displaySideTilt,
        r.displayHeadTurning,
        r.displayMovementStatus,
      ]);
    }

    // Standard comma-separated CSV with UTF-8 BOM so Excel opens timestamps cleanly.
    final codec = Csv(addBom: true);
    return codec.encode(rows);
  }

  /// Writes CSV to app temporary storage and opens the Android Share Sheet.
  static Future<File> exportAndShare({
    required String deviceId,
    required List<SensorReading> readings,
    String suffix = 'history',
  }) async {
    final dir = await getTemporaryDirectory();
    final safeDevice =
        deviceId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final file = File('${dir.path}/${safeDevice}_${suffix}_$stamp.csv');
    await file.writeAsString(buildCsvContent(readings), flush: true);

    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path, mimeType: 'text/csv')],
        subject: 'Cattle Monitor CSV — $deviceId (${readings.length} readings)',
        text:
            'Cattle methane and IMU telemetry export for $deviceId (${readings.length} records).',
      ),
    );
    return file;
  }
}
