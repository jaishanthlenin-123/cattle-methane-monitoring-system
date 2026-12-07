import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart';

import '../firebase/firebase_paths.dart';
import '../firebase_options.dart';
import '../models/calibration_command.dart';
import '../models/calibration_state.dart';
import '../models/sensor_reading.dart';

/// Encapsulates Firebase Core, Firebase Auth, and Firebase Realtime Database
/// operations against the existing `cattle-moniter` backend.
class FirebaseService {
  FirebaseService({
    FirebaseAuth? auth,
    FirebaseDatabase? database,
  })  : _authOverride = auth,
        _databaseOverride = database;

  final FirebaseAuth? _authOverride;
  final FirebaseDatabase? _databaseOverride;

  bool _initialized = false;

  Future<void> ensureInitialized() async {
    if (_initialized) return;
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp(
        options: DefaultFirebaseOptions.currentPlatform,
      );
    }
    _initialized = true;
  }

  FirebaseAuth get auth => _authOverride ?? FirebaseAuth.instance;

  FirebaseDatabase get database {
    if (_databaseOverride != null) return _databaseOverride;
    return FirebaseDatabase.instanceFor(
      app: Firebase.app(),
      databaseURL: FirebasePaths.databaseUrl,
    );
  }

  Stream<User?> authStateChanges() => auth.authStateChanges();

  User? get currentUser => auth.currentUser;

  Future<UserCredential> signInWithEmailPassword({
    required String email,
    required String password,
  }) async {
    await ensureInitialized();
    return auth.signInWithEmailAndPassword(
      email: email.trim(),
      password: password,
    );
  }

  Future<void> signOut() async {
    await ensureInitialized();
    await auth.signOut();
  }

  Future<String?> fetchUserRole(String uid) async {
    final snapshot = await database.ref(FirebasePaths.userRole(uid)).get();
    final value = snapshot.value;
    if (value is String && value.trim().isNotEmpty) {
      return value.trim();
    }
    return null;
  }

  /// Watches RTDB `.info/connected` so the UI knows whether Firebase socket is online.
  Stream<bool> watchSocketConnected() {
    return database.ref('.info/connected').onValue.map((event) {
      return event.snapshot.value == true;
    });
  }

  /// Admin-only stream of `/registered_devices` IDs.
  Stream<List<String>> watchRegisteredDeviceIds() {
    return database.ref(FirebasePaths.registeredDevicesRoot).onValue.map((event) {
      final raw = toStringKeyedMap(event.snapshot.value);
      if (raw == null) return const [];
      final ids = raw.keys.where((k) => k.trim().isNotEmpty).toList()..sort();
      return ids;
    });
  }

  /// Researcher/assigned-user stream of `/user_devices/<uid>` IDs where value == true.
  Stream<List<String>> watchUserDeviceIds(String uid) {
    return database.ref(FirebasePaths.userDevices(uid)).onValue.map((event) {
      final raw = toStringKeyedMap(event.snapshot.value);
      if (raw == null) return const [];
      final ids = raw.entries
          .where((e) => e.value == true && e.key.trim().isNotEmpty)
          .map((e) => e.key)
          .toList()
        ..sort();
      return ids;
    });
  }

  /// Live stream of `/devices/<id>/calibration_command` (requires authorized role).
  Stream<CalibrationCommand?> watchCalibrationCommand(String deviceId) {
    return database
        .ref(FirebasePaths.calibrationCommand(deviceId))
        .onValue
        .map((event) {
      final map = toStringKeyedMap(event.snapshot.value);
      if (map == null) return null;
      return CalibrationCommand.fromMap(map);
    });
  }

  /// Writes a pending calibration command to `/devices/<id>/calibration_command`.
  Future<void> sendCalibrationCommand({
    required String deviceId,
    required String action,
    required String requestedByUid,
    bool? invertPitch,
    bool? invertRoll,
    bool? invertYaw,
  }) async {
    await ensureInitialized();
    final cmdId = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final payload = CalibrationCommand.buildPayload(
      action: action,
      commandId: cmdId,
      requestedBy: requestedByUid,
      invertPitch: invertPitch,
      invertRoll: invertRoll,
      invertYaw: invertYaw,
    );
    await database
        .ref(FirebasePaths.calibrationCommand(deviceId))
        .set(payload);
  }

  /// One-shot check whether a public `/devices/<id>/current` node exists.
  Future<SensorReading?> fetchCurrentOnce(String deviceId) async {
    final snap = await database.ref(FirebasePaths.current(deviceId)).get();
    final map = toStringKeyedMap(snap.value);
    if (map == null) return null;
    return SensorReading.fromMap(map);
  }

  /// Live stream of `/devices/<id>/current`.
  Stream<SensorReading?> watchCurrent(String deviceId) {
    return database.ref(FirebasePaths.current(deviceId)).onValue.map((event) {
      final map = toStringKeyedMap(event.snapshot.value);
      if (map == null) return null;
      return SensorReading.fromMap(map);
    });
  }

  /// Live stream of `/devices/<id>/calibration_status`.
  Stream<CalibrationState?> watchCalibrationStatus(String deviceId) {
    return database
        .ref(FirebasePaths.calibrationStatus(deviceId))
        .onValue
        .map((event) {
      final map = toStringKeyedMap(event.snapshot.value);
      if (map == null) return null;
      return CalibrationState.fromMap(map);
    });
  }

  /// Live stream of recent `/devices/<id>/history` ordered by `timestamp`.
  Stream<List<SensorReading>> watchHistory(
    String deviceId, {
    int limit = 120,
  }) {
    final query = database
        .ref(FirebasePaths.history(deviceId))
        .orderByChild('timestamp')
        .limitToLast(limit);

    return query.onValue.map((event) {
      final raw = toStringKeyedMap(event.snapshot.value);
      if (raw == null || raw.isEmpty) return const [];

      final readings = <SensorReading>[];
      for (final entry in raw.entries) {
        final itemMap = toStringKeyedMap(entry.value);
        if (itemMap != null) {
          readings.add(SensorReading.fromMap(itemMap));
        }
      }
      readings.sort((a, b) => (a.timestamp ?? 0).compareTo(b.timestamp ?? 0));
      return readings;
    });
  }

  /// One-shot fetch of complete `/devices/<id>/history` ordered by `timestamp`
  /// for full-dataset CSV export.
  Future<List<SensorReading>> fetchCompleteHistory(String deviceId) async {
    await ensureInitialized();
    final snap = await database
        .ref(FirebasePaths.history(deviceId))
        .orderByChild('timestamp')
        .get();
    final raw = toStringKeyedMap(snap.value);
    if (raw == null || raw.isEmpty) return const [];

    final readings = <SensorReading>[];
    for (final entry in raw.entries) {
      final itemMap = toStringKeyedMap(entry.value);
      if (itemMap != null) {
        readings.add(SensorReading.fromMap(itemMap));
      }
    }
    readings.sort((a, b) => (a.timestamp ?? 0).compareTo(b.timestamp ?? 0));
    return readings;
  }

  /// Recursively converts Firebase's `Map<Object?, Object?>` snapshots into `Map<String, dynamic>`.
  static Map<String, dynamic>? toStringKeyedMap(Object? raw) {
    if (raw is! Map) return null;
    final out = <String, dynamic>{};
    raw.forEach((key, value) {
      if (key == null) return;
      out[key.toString()] = _normalizeValue(value);
    });
    return out;
  }

  static dynamic _normalizeValue(Object? value) {
    if (value is Map) {
      return toStringKeyedMap(value);
    }
    if (value is List) {
      return value.map(_normalizeValue).toList();
    }
    return value;
  }
}
