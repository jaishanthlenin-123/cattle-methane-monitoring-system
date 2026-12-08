import 'package:fl_chart/fl_chart.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:cattle_monitor/main.dart';
import 'package:cattle_monitor/models/calibration_command.dart';
import 'package:cattle_monitor/models/calibration_state.dart';
import 'package:cattle_monitor/models/sensor_reading.dart';
import 'package:cattle_monitor/screens/calibration_screen.dart';
import 'package:cattle_monitor/screens/main_shell.dart';
import 'package:cattle_monitor/services/csv_export_service.dart';
import 'package:cattle_monitor/services/firebase_service.dart';
import 'package:cattle_monitor/services/telemetry_provider.dart';
import 'package:cattle_monitor/theme/app_theme.dart';
import 'package:cattle_monitor/utils/timestamp_utils.dart';
import 'package:cattle_monitor/widgets/forge_brand_badge.dart';
import 'package:cattle_monitor/widgets/telemetry_trend_chart.dart';

void main() {
  testWidgets('Phase 2 UI foundation renders Home Dashboard and bottom tabs',
      (WidgetTester tester) async {
    await tester.pumpWidget(const CattleMonitorApp());

    // App bar & upper Home Dashboard sections
    expect(find.text('Cattle Monitor'), findsOneWidget);
    expect(find.text('Monitoring Overview'), findsOneWidget);
    expect(find.text('Live Sensor Telemetry'), findsOneWidget);

    // Without live Firebase data, unavailable fields safely show N/A
    expect(find.text('N/A'), findsWidgets);

    // Scroll down the Home Dashboard ListView to inspect Cow Head Orientation cards
    final homeScrollable = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(
      find.text('Cow Head Orientation'),
      300,
      scrollable: homeScrollable,
    );
    await tester.pumpAndSettle();

    expect(find.text('Cow Head Orientation'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Movement'),
      300,
      scrollable: homeScrollable,
    );
    await tester.pumpAndSettle();
    expect(find.text('Unknown'), findsNWidgets(4));

    // Bottom navigation switches to Calibration screen
    await tester.tap(find.text('Calibrate'));
    await tester.pumpAndSettle();
    expect(find.text('MPU6050 Calibration'), findsOneWidget);
    expect(find.text('Read-Only Public Calibration Status'), findsOneWidget);
    final calScrollable = find
        .descendant(
          of: find.byType(CalibrationScreen),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(
      find.text('Calibrate IMU'),
      300,
      scrollable: calScrollable,
    );
    await tester.pumpAndSettle();
    expect(find.text('Calibrate IMU'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Set Neutral Reference'),
      300,
      scrollable: calScrollable,
    );
    await tester.pumpAndSettle();
    expect(find.text('Set Neutral Reference'), findsOneWidget);
  });

  test('SensorReading parses Firebase telemetry JSON accurately', () {
    final reading = SensorReading.fromMap({
      'device_id': 'cow_014',
      'timestamp': 1796383543,
      'time_synced': true,
      'temperature': 27.1,
      'humidity': 54,
      'mq4_adc': 256,
      'mq4_voltage': 0.345,
      'methane_ppm': 79.58,
      'battery_pct': 97,
      'battery_v': 12.42,
      'cow_head_position': 'Head Up',
      'cow_side_tilt': 'Level',
      'cow_head_turning': 'Facing Forward',
      'cow_movement_status': 'Stationary',
      'imu': {
        'ax': 2.1,
        'ay': -0.1,
        'az': 9.51,
        'gx': 0.001,
        'gy': 0.003,
        'gz': 0.002,
        'rel_pitch': 49.7,
        'rel_roll': -4.5,
      },
    });

    expect(reading.deviceId, 'cow_014');
    expect(reading.temperature, 27.1);
    expect(reading.methanePpm, 79.58);
    expect(reading.displayHeadPosition, 'Head Up');
    expect(reading.imu.relPitch, 49.7);
    expect(TimestampUtils.formatIst(reading.timestamp), isNot('N/A'));
  });

  test('FirebaseService normalizes nested Object maps into String-keyed maps',
      () {
    final Object rawFirebasePayload = <Object?, Object?>{
      'device_id': 'cow_014',
      'timestamp': 1796383543,
      'temperature': 27.1,
      'imu': <Object?, Object?>{
        'rel_pitch': 12.5,
        'rel_roll': -1.2,
      },
    };

    final normalized = FirebaseService.toStringKeyedMap(rawFirebasePayload);
    expect(normalized, isNotNull);
    final reading = SensorReading.fromMap(normalized!);
    expect(reading.deviceId, 'cow_014');
    expect(reading.temperature, 27.1);
    expect(reading.imu.relPitch, 12.5);
  });

  test('TelemetryProvider tracks discovered online vs offline devices', () {
    final provider = TelemetryProvider(autoConnect: false);
    expect(provider.totalDeviceCount, 0);

    final nowSeconds = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    provider.upsertDeviceData(
      deviceId: 'cow_014',
      reading: SensorReading.fromMap({
        'device_id': 'cow_014',
        'timestamp': nowSeconds,
        'temperature': 28.0,
      }),
    );
    provider.upsertDeviceData(
      deviceId: 'cow_015',
      reading: SensorReading.fromMap({
        'device_id': 'cow_015',
        'timestamp': nowSeconds - 300,
        'temperature': 26.5,
      }),
    );

    expect(provider.totalDeviceCount, 2);
    expect(provider.onlineDeviceCount, 1);
    expect(provider.offlineDeviceCount, 1);
    provider.dispose();
  });

  test('CsvExportService generates 24-column UTF-8 BOM CSV with IST timestamps',
      () {
    final sample = SensorReading.fromMap({
      'device_id': 'cow_014',
      'timestamp': 1796383543,
      'temperature': 27.1,
      'humidity': 54,
      'mq4_adc': 256,
      'mq4_voltage': 0.345,
      'mq4_do': 1,
      'methane_ppm': 79.58,
      'battery_v': 12.42,
      'battery_pct': 97,
      'cow_head_position': 'Head Up',
      'cow_side_tilt': 'Level',
      'cow_head_turning': 'Facing Forward',
      'cow_movement_status': 'Stationary',
      'imu': {
        'ax': 2.1,
        'ay': -0.1,
        'az': 9.51,
        'gx': 0.001,
        'gy': 0.003,
        'gz': 0.002,
        'roll': -4.5,
        'pitch': 49.7,
        'yaw': 10.0,
      },
    });

    final content = CsvExportService.buildCsvContent([sample]);
    expect(content.startsWith('\uFEFF'), isTrue);
    final lines = content.replaceFirst('\uFEFF', '').trim().split('\r\n');
    expect(lines.length, 2);
    final headers = lines[0].split(',');
    expect(headers.length, 24);
    expect(headers.first, 'timestamp');
    expect(headers[1], 'timestamp_ist');
    expect(headers.last, 'cow_movement_status');
    expect(lines[1], contains('cow_014'));
    expect(lines[1], contains('79.58'));
    expect(lines[1], contains('Head Up'));
  });

  testWidgets('TelemetryTrendChart renders fl_chart and skips empty/null series',
      (WidgetTester tester) async {
    final samples = [
      SensorReading.fromMap({
        'device_id': 'cow_014',
        'timestamp': 1796383540,
        'methane_ppm': 75.2,
      }),
      SensorReading.fromMap({
        'device_id': 'cow_014',
        'timestamp': 1796383545,
        'methane_ppm': 82.6,
      }),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TelemetryTrendChart(
            title: 'MQ-4 Trend',
            subtitle: 'Test series',
            unit: 'PPM*',
            icon: Icons.air_rounded,
            lineColor: const Color(0xFF1B4332),
            readings: samples,
            valueExtractor: (r) => r.methanePpm,
          ),
        ),
      ),
    );

    expect(find.byType(LineChart), findsOneWidget);
    expect(find.text('2 pts'), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TelemetryTrendChart(
            title: 'Empty Temp',
            subtitle: 'Missing values',
            unit: '°C',
            icon: Icons.thermostat_rounded,
            lineColor: const Color(0xFFD97706),
            readings: samples,
            valueExtractor: (r) => r.temperature,
          ),
        ),
      ),
    );

    expect(find.byType(LineChart), findsNothing);
    expect(
      find.text('No valid telemetry points available for this metric yet.'),
      findsOneWidget,
    );
  });

  test('CalibrationCommand builds valid pending payloads and parses status',
      () async {
    final payload = CalibrationCommand.buildPayload(
      action: 'set_axes',
      commandId: 1796384000,
      requestedBy: 'uid_admin_1',
      invertPitch: true,
      invertRoll: false,
      invertYaw: true,
    );
    expect(payload['action'], 'set_axes');
    expect(payload['status'], 'pending');
    expect(payload['command_id'], 1796384000);
    expect(payload['invert_pitch'], isTrue);
    expect(payload['invert_yaw'], isTrue);

    final parsed = CalibrationCommand.fromMap({
      'action': 'calibrate_imu',
      'command_id': 1796384010,
      'status': 'completed',
      'message': 'IMU calibrated',
    });
    expect(parsed.isCompleted, isTrue);
    expect(parsed.message, 'IMU calibrated');

    final provider = TelemetryProvider(autoConnect: false);
    final err = await provider.sendCalibrationCommand(action: 'calibrate_imu');
    expect(err, isNotNull);
    provider.dispose();
  });

  test('TimestampUtils distinguishes live, stale, offline, and uptime values',
      () {
    final refNow = DateTime.utc(2026, 12, 7, 10, 0, 0);
    final nowSec = refNow.millisecondsSinceEpoch ~/ 1000;

    expect(
      TimestampUtils.evaluateConnectivity(null, nowUtc: refNow),
      DeviceConnectivityState.unknown,
    );
    expect(
      TimestampUtils.evaluateConnectivity(120, nowUtc: refNow),
      DeviceConnectivityState.unknown,
    );
    expect(TimestampUtils.formatIst(null), 'N/A');
    expect(TimestampUtils.formatIst(120), 'Uptime: 120s (Unsynced)');

    expect(
      TimestampUtils.evaluateConnectivity(nowSec - 10, nowUtc: refNow),
      DeviceConnectivityState.live,
    );
    expect(
      TimestampUtils.evaluateConnectivity(nowSec - 45, nowUtc: refNow),
      DeviceConnectivityState.stale,
    );
    expect(
      TimestampUtils.evaluateConnectivity(nowSec - 180, nowUtc: refNow),
      DeviceConnectivityState.offline,
    );
  });

  testWidgets(
      'Populated telemetry flows cleanly across Home, Devices, Details, Analytics, and Export',
      (WidgetTester tester) async {
    final provider = TelemetryProvider(autoConnect: false);
    final nowSec = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;

    final r1 = SensorReading.fromMap({
      'device_id': 'cow_014',
      'timestamp': nowSec - 10,
      'time_synced': true,
      'temperature': 27.1,
      'humidity': 54,
      'mq4_adc': 256,
      'mq4_voltage': 0.345,
      'methane_ppm': 79.6,
      'battery_pct': 97,
      'battery_v': 12.42,
      'cow_head_position': 'Head Up',
      'cow_side_tilt': 'Level',
      'cow_head_turning': 'Facing Forward',
      'cow_movement_status': 'Stationary',
      'imu': {'rel_pitch': 12.4, 'rel_roll': -1.2, 'gz': 0.01, 'az': 9.81},
    });
    final r2 = SensorReading.fromMap({
      'device_id': 'cow_014',
      'timestamp': nowSec - 5,
      'time_synced': true,
      'temperature': 27.4,
      'humidity': 55,
      'mq4_adc': 260,
      'mq4_voltage': 0.351,
      'methane_ppm': 81.2,
      'battery_pct': 97,
      'battery_v': 12.41,
      'cow_head_position': 'Head Up',
      'cow_side_tilt': 'Level',
      'cow_head_turning': 'Facing Forward',
      'cow_movement_status': 'Stationary',
    });

    provider.upsertDeviceData(
      deviceId: 'cow_014',
      reading: r2,
      history: [r1, r2],
      calibrationState: const CalibrationState(
        imuCalibrated: true,
        refCalibrated: true,
        status: 'Calibrated',
        refPitch: 11.5,
        refRoll: -0.8,
      ),
    );

    await tester.pumpWidget(
      ChangeNotifierProvider<TelemetryProvider>.value(
        value: provider,
        child: MaterialApp(
          theme: AppTheme.lightTheme(),
          home: const MainShell(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Home shows real readings instead of N/A
    expect(find.text('Active Device: cow_014'), findsOneWidget);
    expect(find.text('27.4'), findsOneWidget);
    expect(find.text('81.2'), findsOneWidget);

    // Navigate to Devices tab -> tap cow_014 to open CowDetailsScreen
    await tester.tap(find.text('Devices'));
    await tester.pumpAndSettle();
    expect(find.text('cow_014'), findsWidgets);

    await tester.tap(find.text('Last Reading: ${TimestampUtils.formatIst(r2.timestamp)}'));
    await tester.pumpAndSettle();
    expect(find.text('Device: cow_014'), findsOneWidget);
    expect(find.text('Clock: NTP Synchronized'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();

    // Navigate to Analytics tab -> LineCharts present
    await tester.tap(find.text('Analytics'));
    await tester.pumpAndSettle();
    expect(find.byType(LineChart), findsWidgets);

    // Navigate to Export tab -> loaded history button shows 2 rows
    await tester.tap(find.text('Export'));
    await tester.pumpAndSettle();
    expect(find.text('Export Loaded History (2 rows)'), findsOneWidget);

    provider.dispose();
  });

  testWidgets('Home and Cow Details card grids do not overflow on narrow scaled phones',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(340, 760);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final provider = TelemetryProvider(autoConnect: false);
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final reading = SensorReading.fromMap({
      'device_id': 'cow_014',
      'timestamp': nowSec - 2,
      'time_synced': true,
      'temperature': 24.5,
      'humidity': 60,
      'mq4_adc': 241,
      'mq4_voltage': 0.312,
      'methane_ppm': 53.5,
      'battery_pct': 95,
      'battery_v': 12.24,
      'cow_head_position': 'Head Level',
      'cow_side_tilt': 'Level',
      'cow_head_turning': 'Facing Forward',
      'cow_movement_status': 'Stationary',
      'imu': {'rel_pitch': 1.2, 'rel_roll': -0.8, 'gz': 0.01, 'az': 9.81},
    });
    provider.upsertDeviceData(
      deviceId: 'cow_014',
      reading: reading,
      history: [reading],
      calibrationState: const CalibrationState(
        imuCalibrated: true,
        refCalibrated: true,
        status: 'Calibrated',
        refPitch: 0.5,
        refRoll: 0.0,
      ),
    );

    await tester.pumpWidget(
      ChangeNotifierProvider<TelemetryProvider>.value(
        value: provider,
        child: MaterialApp(
          theme: AppTheme.lightTheme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(1.35),
            ),
            child: child!,
          ),
          home: const MainShell(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(PartnerLogosBadge), findsOneWidget);

    final homeScrollable = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(
      find.text('53.5'),
      200,
      scrollable: homeScrollable,
    );
    await tester.pumpAndSettle();
    expect(find.text('24.5'), findsOneWidget);
    expect(find.text('53.5'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Movement'),
      200,
      scrollable: homeScrollable,
    );
    await tester.pumpAndSettle();
    expect(find.text('Movement'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Active Device: cow_014'),
      -200,
      scrollable: homeScrollable,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Active Device: cow_014'));
    await tester.pumpAndSettle();
    expect(find.text('Device: cow_014'), findsOneWidget);
    expect(find.byType(PartnerLogosBadge), findsOneWidget);

    final detailsScrollable = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(
      find.text('DHT11 Ambient'),
      200,
      scrollable: detailsScrollable,
    );
    await tester.pumpAndSettle();
    expect(find.text('DHT11 Ambient'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Movement'),
      200,
      scrollable: detailsScrollable,
    );
    await tester.pumpAndSettle();
    expect(find.text('Movement'), findsOneWidget);

    provider.dispose();
  });
}
