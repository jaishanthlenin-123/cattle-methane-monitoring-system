# Cattle Monitor Android App (Flutter)

**Status: Android App – Functional** *(verified via automated tests, debug/release APK builds, and physical developer testing; not published on Google Play Store)*

Android mobile companion application for the **Wearable Methane Monitoring System for Livestock** (`E:\cattle`), connected directly to the existing `cattle-moniter` Firebase Realtime Database and Firebase Authentication backend used by the ESP32 firmware and web dashboard.

## Features Implemented

- **Live Home Dashboard**: Registered device counts (Total, Online, Offline), active device header, IST timestamp formatting, DHT11 temperature & humidity, MQ-4 gas sensor response (`PPM*` / `V` / `ADC`), battery voltage/percentage, and 4 cow head orientation cards (`Head Position`, `Side Tilt`, `Head Turning`, `Movement`). Missing or stale readings display `N/A` or `Unknown` rather than dummy values.
- **Cattle Device Monitoring**: Lists devices discovered from Firebase (`/registered_devices` for admins, `/user_devices/<uid>` for researchers, or verified public device IDs such as `cow_014`), connectivity badges (`Live` ≤ 15s, `Stale` ≤ 2 min, `Offline` > 2 min), and pull-to-refresh.
- **Individual Cow Details**: Dedicated device screen showing live readings, NTP vs. uptime clock indicator, orientation angles (`Rel Pitch`, `Rel Roll`, `Abs Yaw`, `Accel Z`), `fl_chart` trend curves, and the latest 20 archived readings.
- **Interactive Analytics (`fl_chart`)**: Time-series trends for MQ-4 response, Temperature (°C), and Humidity (%) with touch tooltips, IST session filters (`All`, `Morning`, `Lunch`, `Dinner`), sample window filters, and full-archive Firebase fetch.
- **24-Column CSV Export**: Generates UTF-8 BOM CSV datasets matching the web dashboard schema (both raw `timestamp` and formatted `timestamp_ist`) and shares via the Android Share Sheet (`csv`, `path_provider`, `share_plus`).
- **Role-Gated IMU Calibration**: Displays `/devices/<id>/calibration_status`, signs in researchers/admins via Firebase Email/Password (`firebase_auth`), and dispatches confirmation-gated commands (`calibrate_imu`, `calibrate_reference`, `set_axes`, `reset_calibration`) to `/devices/<id>/calibration_command`.

## Project Structure

```text
android-app/
├── android/                        # Android Gradle & Manifest configuration
├── lib/
│   ├── main.dart                   # App entrypoint & Provider root
│   ├── firebase_options.example.dart
│   ├── firebase/
│   │   └── firebase_paths.dart     # Verified RTDB endpoint and node paths
│   ├── models/                     # SensorReading, ImuData, CattleDevice, Calibration*
│   ├── services/                   # FirebaseService, TelemetryProvider, CsvExportService
│   ├── screens/                    # Home, Devices, Details, Analytics, Export, Calibration
│   ├── widgets/                    # Reusable sensor cards, orientation cards, charts, auth sheet
│   ├── theme/                      # Material 3 agricultural IoT theme
│   └── utils/                      # IST timestamp conversion & staleness helpers
├── test/
│   └── widget_test.dart            # Unit and widget verification suite
└── pubspec.yaml
```

## Firebase Backend Integration

- **Project ID:** `cattle-moniter`
- **Database URL:** `https://cattle-moniter-default-rtdb.asia-southeast1.firebasedatabase.app`
- **Public Read Paths (`firebase/database.rules.json`):**
  - `/devices/<deviceId>/current`
  - `/devices/<deviceId>/history` (indexed on `timestamp`)
  - `/devices/<deviceId>/ai_analysis`
  - `/devices/<deviceId>/calibration_status`
- **Authenticated Paths (Firebase Email/Password):**
  - `/user_roles/<uid>` (`admin` or `researcher`)
  - `/registered_devices` (admin device directory)
  - `/user_devices/<uid>` (researcher assigned devices)
  - `/devices/<deviceId>/calibration_command` (role-gated read/write)

## Setup & Build Instructions

### Prerequisites

- Flutter SDK (`>= 3.x`, tested on `3.50.2` / Dart `3.14.2`)
- Android SDK & JDK 17
- Firebase Android configuration files (gitignored for security):
  - `android/app/google-services.json` (download via `firebase apps:sdkconfig ANDROID <appId> --project cattle-moniter`)
  - `lib/firebase_options.dart` (generate via FlutterFire or copy from `lib/firebase_options.example.dart`)

### Verify, Run & Build APK

```powershell
cd android-app
flutter pub get
flutter analyze
flutter test
flutter run
flutter build apk --debug
```

To build a release APK (configure Android release signing in `android/key.properties` before external distribution):

```powershell
flutter build apk --release
```
