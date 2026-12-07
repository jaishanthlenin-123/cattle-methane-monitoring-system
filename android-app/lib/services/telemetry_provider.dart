import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:material_ui/material_ui.dart';

import '../firebase/firebase_paths.dart';
import '../models/calibration_command.dart';
import '../models/calibration_state.dart';
import '../models/cattle_device.dart';
import '../models/sensor_reading.dart';
import '../utils/timestamp_utils.dart';
import 'firebase_service.dart';

/// Central reactive state manager using `Provider` (`ChangeNotifier`).
/// Manages Firebase Auth state, device discovery, live RTDB streams,
/// and periodic freshness ticks for Live / Stale / Offline badges.
class TelemetryProvider extends ChangeNotifier {
  TelemetryProvider({
    FirebaseService? firebaseService,
    String initialDeviceId = FirebasePaths.defaultDeviceId,
    bool autoConnect = false,
  })  : _firebaseService = firebaseService ?? FirebaseService(),
        _selectedDeviceId = initialDeviceId {
    if (autoConnect) {
      connect();
    }
  }

  final FirebaseService _firebaseService;

  String _selectedDeviceId;
  final Map<String, CattleDevice> _devices = {};
  final Set<String> _manualDeviceIds = {};

  bool _isLoading = false;
  bool _isFirebaseConnected = false;
  bool _isInitialized = false;
  String? _errorMessage;

  User? _currentUser;
  String? _userRole;
  bool _authBusy = false;
  CalibrationCommand? _latestCommand;
  bool _calibrationDispatching = false;

  StreamSubscription<bool>? _socketSub;
  StreamSubscription<User?>? _authSub;
  StreamSubscription<List<String>>? _directorySub;
  StreamSubscription<List<SensorReading>>? _historySub;
  StreamSubscription<CalibrationCommand?>? _calibCmdSub;
  final Map<String, List<StreamSubscription<dynamic>>> _deviceSubs = {};
  Timer? _freshnessTimer;

  String get selectedDeviceId => _selectedDeviceId;
  bool get isLoading => _isLoading;
  bool get isFirebaseConnected => _isFirebaseConnected;
  bool get isInitialized => _isInitialized;
  String? get errorMessage => _errorMessage;

  User? get currentUser => _currentUser;
  bool get isSignedIn => _currentUser != null;
  String? get authEmail => _currentUser?.email;
  String? get authUid => _currentUser?.uid;
  String? get userRole => _userRole;
  bool get authBusy => _authBusy;
  CalibrationCommand? get latestCalibrationCommand => _latestCommand;
  bool get calibrationDispatching => _calibrationDispatching;
  bool get canSendCalibration =>
      isSignedIn && (_userRole == 'admin' || _userRole == 'researcher');

  List<CattleDevice> get devices {
    final list = _devices.values.toList()
      ..sort((a, b) => a.deviceId.compareTo(b.deviceId));
    return List.unmodifiable(list);
  }

  CattleDevice? get selectedDevice => _devices[_selectedDeviceId];
  SensorReading? get latestReading => selectedDevice?.latestReading;
  CalibrationState get calibrationState =>
      selectedDevice?.calibrationState ?? const CalibrationState();
  List<SensorReading> get selectedHistory =>
      selectedDevice?.history ?? const [];

  int get totalDeviceCount => _devices.length;

  int get onlineDeviceCount => _devices.values
      .where((d) => d.connectivity == DeviceConnectivityState.live)
      .length;

  int get offlineDeviceCount => totalDeviceCount - onlineDeviceCount;

  /// Initializes Firebase and begins listening to auth, socket, and device streams.
  Future<void> connect() async {
    if (_isInitialized) return;
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      await _firebaseService.ensureInitialized();
      _isInitialized = true;

      _socketSub?.cancel();
      _socketSub = _firebaseService.watchSocketConnected().listen(
        (connected) {
          _isFirebaseConnected = connected;
          notifyListeners();
        },
        onError: (Object err) {
          _errorMessage = 'Connection error: $err';
          notifyListeners();
        },
      );

      _startFreshnessTicker();

      _authSub?.cancel();
      _authSub = _firebaseService.authStateChanges().listen(
        (user) {
          _handleAuthChange(user);
        },
        onError: (Object err) {
          _errorMessage = 'Auth stream error: $err';
          notifyListeners();
        },
      );

      await _handleAuthChange(_firebaseService.currentUser);
    } catch (e) {
      _errorMessage = 'Failed to initialize Firebase: $e';
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Refreshes active device discovery and selected device telemetry.
  Future<void> refresh() async {
    if (!_isInitialized) {
      await connect();
      return;
    }
    await _handleAuthChange(_firebaseService.currentUser);
  }

  /// Fetches complete archived `/devices/<id>/history` on demand for CSV export.
  Future<List<SensorReading>> fetchCompleteHistory(String deviceId) async {
    if (!_isInitialized) await connect();
    return _firebaseService.fetchCompleteHistory(deviceId);
  }

  Future<String?> signIn({
    required String email,
    required String password,
  }) async {
    _authBusy = true;
    _errorMessage = null;
    notifyListeners();
    try {
      await _firebaseService.signInWithEmailPassword(
        email: email,
        password: password,
      );
      return null;
    } on FirebaseAuthException catch (e) {
      return e.message ?? 'Sign in failed (${e.code}).';
    } catch (e) {
      return 'Sign in failed: $e';
    } finally {
      _authBusy = false;
      notifyListeners();
    }
  }

  Future<void> signOut() async {
    _authBusy = true;
    notifyListeners();
    try {
      await _firebaseService.signOut();
    } finally {
      _authBusy = false;
      notifyListeners();
    }
  }

  void selectDevice(String deviceId) {
    final trimmed = deviceId.trim();
    if (trimmed.isEmpty || trimmed == _selectedDeviceId) return;
    _selectedDeviceId = trimmed;
    if (_isInitialized) {
      _subscribeSelectedHistory(trimmed);
      _subscribeCalibrationCommand(trimmed);
    }
    notifyListeners();
  }

  /// Sends a calibration command to `/devices/<selectedDeviceId>/calibration_command`.
  /// Returns `null` on success or an error string on auth/RTDB failure.
  Future<String?> sendCalibrationCommand({
    required String action,
    bool? invertPitch,
    bool? invertRoll,
    bool? invertYaw,
  }) async {
    if (!canSendCalibration || _currentUser == null) {
      return 'Researcher or admin Firebase sign-in is required to dispatch calibration commands.';
    }
    _calibrationDispatching = true;
    notifyListeners();
    try {
      await _firebaseService.sendCalibrationCommand(
        deviceId: _selectedDeviceId,
        action: action,
        requestedByUid: _currentUser!.uid,
        invertPitch: invertPitch,
        invertRoll: invertRoll,
        invertYaw: invertYaw,
      );
      return null;
    } on FirebaseException catch (e) {
      return e.message ?? 'Calibration command rejected (${e.code}).';
    } catch (e) {
      return 'Calibration command failed: $e';
    } finally {
      _calibrationDispatching = false;
      notifyListeners();
    }
  }

  /// Probes Firebase for a public device ID and attaches listeners only if telemetry exists.
  Future<bool> probeAndAddDevice(String deviceId) async {
    final trimmed = deviceId.trim();
    if (trimmed.isEmpty) return false;
    if (!_isInitialized) await connect();

    final existing = await _firebaseService.fetchCurrentOnce(trimmed);
    if (existing == null) {
      return false;
    }
    _manualDeviceIds.add(trimmed);
    _attachDeviceListeners(trimmed, seedReading: existing);
    selectDevice(trimmed);
    return true;
  }

  /// Allows tests or in-memory updates to seed or refresh a device slot cleanly.
  void upsertDeviceData({
    required String deviceId,
    SensorReading? reading,
    CalibrationState? calibrationState,
    List<SensorReading>? history,
  }) {
    final existing = _devices[deviceId] ?? CattleDevice(deviceId: deviceId);
    _devices[deviceId] = existing.copyWith(
      latestReading: reading,
      calibrationState: calibrationState,
      history: history,
    );
    notifyListeners();
  }

  Future<void> _handleAuthChange(User? user) async {
    _currentUser = user;
    _directorySub?.cancel();
    _directorySub = null;

    if (user != null) {
      try {
        _userRole = await _firebaseService.fetchUserRole(user.uid);
      } catch (_) {
        _userRole = null;
      }

      if (_userRole == 'admin') {
        _directorySub = _firebaseService.watchRegisteredDeviceIds().listen(
          (ids) => _syncDiscoveredDevices(ids),
          onError: (Object err) {
            _errorMessage = 'Could not load registered devices: $err';
            notifyListeners();
          },
        );
        return;
      }

      if (_userRole == 'researcher') {
        _directorySub =
            _firebaseService.watchUserDeviceIds(user.uid).listen(
          (ids) => _syncDiscoveredDevices(ids),
          onError: (Object err) {
            _errorMessage = 'Could not load assigned devices: $err';
            notifyListeners();
          },
        );
        return;
      }
    } else {
      _userRole = null;
    }

    // Public telemetry mode: probe default device `cow_014` and any verified manual IDs
    // instead of reading `/devices` root (which database.rules.json restricts).
    final candidates = <String>{
      FirebasePaths.defaultDeviceId,
      ..._manualDeviceIds,
    }.toList();

    final foundIds = <String>[];
    for (final id in candidates) {
      try {
        final reading = await _firebaseService.fetchCurrentOnce(id);
        if (reading != null) {
          foundIds.add(id);
          _attachDeviceListeners(id, seedReading: reading);
        }
      } catch (e) {
        _errorMessage = 'Failed reading $id telemetry: $e';
      }
    }
    _syncDiscoveredDevices(foundIds);
  }

  Future<void> _syncDiscoveredDevices(List<String> discoveredIds) async {
    final targetIds = <String>{
      ...discoveredIds,
      ..._manualDeviceIds,
    };

    // If an admin or researcher has no entries in `/registered_devices` or
    // `/user_devices` yet, fall back to probing default public `cow_014`.
    if (targetIds.isEmpty) {
      try {
        final defaultReading = await _firebaseService
            .fetchCurrentOnce(FirebasePaths.defaultDeviceId);
        if (defaultReading != null) {
          targetIds.add(FirebasePaths.defaultDeviceId);
        }
      } catch (_) {}
    }

    // Remove stale devices no longer in scope
    final removed =
        _deviceSubs.keys.where((id) => !targetIds.contains(id)).toList();
    for (final id in removed) {
      await _cancelDeviceListeners(id);
      _devices.remove(id);
    }

    for (final id in targetIds) {
      _attachDeviceListeners(id);
    }

    if (targetIds.isNotEmpty && !targetIds.contains(_selectedDeviceId)) {
      _selectedDeviceId = targetIds.first;
    }

    if (targetIds.contains(_selectedDeviceId)) {
      _subscribeSelectedHistory(_selectedDeviceId);
      _subscribeCalibrationCommand(_selectedDeviceId);
    } else {
      await _historySub?.cancel();
      _historySub = null;
      await _calibCmdSub?.cancel();
      _calibCmdSub = null;
      _latestCommand = null;
    }

    notifyListeners();
  }

  void _attachDeviceListeners(String deviceId, {SensorReading? seedReading}) {
    if (seedReading != null) {
      final existing = _devices[deviceId] ?? CattleDevice(deviceId: deviceId);
      _devices[deviceId] = existing.copyWith(latestReading: seedReading);
    } else if (!_devices.containsKey(deviceId)) {
      _devices[deviceId] = CattleDevice(deviceId: deviceId);
    }

    if (_deviceSubs.containsKey(deviceId)) return;

    final subs = <StreamSubscription<dynamic>>[];

    subs.add(
      _firebaseService.watchCurrent(deviceId).listen(
        (reading) {
          if (reading == null) return;
          final current = _devices[deviceId] ?? CattleDevice(deviceId: deviceId);
          _devices[deviceId] = current.copyWith(latestReading: reading);
          _errorMessage = null;
          notifyListeners();
        },
        onError: (Object err) {
          _errorMessage = 'Telemetry error ($deviceId): $err';
          notifyListeners();
        },
      ),
    );

    subs.add(
      _firebaseService.watchCalibrationStatus(deviceId).listen(
        (calState) {
          if (calState == null) return;
          final current = _devices[deviceId] ?? CattleDevice(deviceId: deviceId);
          _devices[deviceId] = current.copyWith(calibrationState: calState);
          notifyListeners();
        },
        onError: (_) {},
      ),
    );

    _deviceSubs[deviceId] = subs;
  }

  void _subscribeSelectedHistory(String deviceId) {
    _historySub?.cancel();
    _historySub = _firebaseService.watchHistory(deviceId, limit: 120).listen(
      (history) {
        final current = _devices[deviceId] ?? CattleDevice(deviceId: deviceId);
        _devices[deviceId] = current.copyWith(history: history);
        notifyListeners();
      },
      onError: (_) {},
    );
  }

  void _subscribeCalibrationCommand(String deviceId) {
    _calibCmdSub?.cancel();
    _calibCmdSub = null;
    _latestCommand = null;
    if (!canSendCalibration) return;

    _calibCmdSub = _firebaseService.watchCalibrationCommand(deviceId).listen(
      (cmd) {
        _latestCommand = cmd;
        notifyListeners();
      },
      onError: (_) {
        _latestCommand = null;
        notifyListeners();
      },
    );
  }

  Future<void> _cancelDeviceListeners(String deviceId) async {
    final subs = _deviceSubs.remove(deviceId);
    if (subs == null) return;
    for (final s in subs) {
      await s.cancel();
    }
  }

  void _startFreshnessTicker() {
    _freshnessTimer?.cancel();
    _freshnessTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (_devices.isNotEmpty) {
        notifyListeners();
      }
    });
  }

  @override
  void dispose() {
    _freshnessTimer?.cancel();
    _socketSub?.cancel();
    _authSub?.cancel();
    _directorySub?.cancel();
    _historySub?.cancel();
    _calibCmdSub?.cancel();
    for (final subs in _deviceSubs.values) {
      for (final s in subs) {
        s.cancel();
      }
    }
    _deviceSubs.clear();
    super.dispose();
  }
}
