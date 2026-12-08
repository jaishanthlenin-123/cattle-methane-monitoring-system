# Software Architecture & Modules

## 1. Firmware (`firmware/main/main.ino`)

Written in Arduino C++ for the **ESP32 Arduino Core**:

### Core Libraries Used
- **ESP32 Built-in Core Libraries:** `Wire.h`, `WiFi.h`, `WiFiClientSecure.h`, `HTTPClient.h`, `DNSServer.h`, `WebServer.h`, `ESPmDNS.h`, `LittleFS.h`, `Preferences.h`, `time.h`, `math.h`
- **External Arduino Libraries Required:**
  - `DHT sensor library` (by Adafruit) + `Adafruit Unified Sensor`
  - `Adafruit MPU6050` (by Adafruit) + `Adafruit BusIO`
  - `ArduinoJson` (v7.x syntax: `JsonDocument` and `.to<JsonObject>()`)

### Execution Schedule (`loop()`) & Security
- **HTTP & Captive Portal (`every iteration`):** `dnsServer.processNextRequest()` and `localServer.handleClient()` keep `http://192.168.4.1` and `http://cattle-monitor.local` responsive continuously (`AP_PASSWORD` in gitignored `secrets.h` enables optional WPA2 protection).
- **Verified TLS & Device Auth:** All Firebase requests use `WiFiClientSecure::setCACert(GOOGLE_TRUST_ROOT_CA)` (`GTS Root R1` + `GTS Root R4`) after NTP clock sync (`trySyncTime()`). `ensureFirebaseAuth()` authenticates via `accounts:signInWithPassword` and proactively refreshes ID tokens via `securetoken.googleapis.com/v1/token` (with automatic `HTTP 401` retry).
- **Background Wi-Fi Reconnect (`30,000 ms`):** If credentials exist in `"cattle_wifi"` NVS and `WiFi.status() != WL_CONNECTED`, calls `WiFi.begin(savedWifiSsid, savedWifiPass)` without disabling SoftAP.
- **NTP Time Sync (`30,000 ms` until synced):** Queries `pool.ntp.org` and `time.google.com`.
- **Sensor Sampling:** Coherent **1,500 ms** (`TELEMETRY_INTERVAL`) sampling of MQ-4, DHT11, and Battery divider paired with continuous **50 ms** (~20 Hz) MPU6050 complementary filter on Core 1.
- **Telemetry Push / Buffering (`1,500 ms` Option A):** Core 1 enqueues serialized telemetry into a `16`-slot RAM queue (`ramQueue`) with strictly unique sample timestamps; a dedicated Core 0 background task (`firebaseWorkerTask`) publishes authenticated HTTPS `PUT /current` + `POST /history` (persistent TLS keep-alive) or appends to LittleFS segmented JSONL storage (up to `3,000` readings / ~75 min offline; preserve-oldest overflow policy).
- **Offline Buffer Drain & Remote Calibration:** Drains up to `4` oldest buffered lines chronologically per worker cycle when online (without blocking Core 1 sampling) and polls `/calibration_command` every `5,000 ms`, handing I2C calibration execution back to Core 1 safely.
- **Serial Console Diagnostics:** Supports `cal_imu`, `cal_ref`, `cal_reset`, and `cal_status` commands at `115200` baud.

## 2. Web Dashboard (`dashboard/index.html`) & Management Portal (`dashboard/admin/index.html`)

Single-file dark-themed responsive web applications using:
- **Firebase JS SDK v10.12.2** (`firebase-app.js`, `firebase-database.js` on `/`; plus `firebase-auth.js` on `/admin/`) loaded via ES module CDN.
- **Chart.js v4.4.1** for live/historical multi-series charts (`envChart`, `methaneChart`, `accelChart`, `gyroChart`, `allSensorsChart`, and click-to-expand `modalChart`).
- **Google Fonts:** `IBM Plex Sans` and `IBM Plex Mono`.

### Public Dashboard (`/`) vs. Protected Management Portal (`/admin/`)
- **Public Dashboard (`dashboard/index.html`):** Opens directly with no login screen and performs **zero** Firebase writes; displays all live telemetry, charts, AI follow-up summaries, CSV exports, and read-only `calibration_status`.
- **Management & Calibration Portal (`dashboard/admin/index.html`):** Requires Firebase Email/Password authentication. Administrators can manage `/registered_devices` and assign/revoke researchers across `/device_access` and `/user_devices`, while assigned researchers and admins can dispatch calibration commands (`Calibrate IMU`, `Set Neutral Reference`, `Reset Calibration`, and axis polarity) to `/devices/<id>/calibration_command`.

### Dashboard Capabilities
- **Two Views:**
  - **Researcher Dashboard:** Simplified 8-card **Live Readings** grid (`Temperature`, `Humidity`, `Methane`, `Battery`, `Head Position`, `Side Tilt`, `Head Turning`, `Movement`), configurable Methane Alert threshold + High Methane warning modal + AI Follow-Up diagnostic modal (`/ai_analysis`), CSV downloads, **Cow Head Orientation** panel with Artificial Horizon Tilt Indicator and Calibration Controls, and expandable 6-DoF raw telemetry.
  - **Farmer View:** Simplified green/yellow status cards (`Temperature`, `Methane`, `Activity & Head Posture`, `Overall Status`) and AI Health card.
- **Multilingual UI:** Real-time switching across English (`en`), Tamil (`ta`), and Hindi (`hi`).
- **Device Watchdog & Freshness:** Detects live (`1.5 s` cadence; `<= 10 s` / `OFFLINE_AFTER_MS = 10000`), delayed/stale (`11–30 s`), or offline (`> 30 s`) states using reading timestamps and packet arrival time.
- **Dynamic Fallbacks & CSV Export:** Computes fallback `methane_ppm` and orientation labels for legacy history records lacking precomputed fields, and exports UTF-8 BOM `.csv` files (`Last 60 Readings` and `Complete History`) with IST timestamps (`timestamp_ist`).

## 3. MQ-4 Methane Estimation Formula

Currently both firmware and dashboard compute an approximate PPM estimate from analog voltage $V$ (`RL = 1.0 kΩ`, `RO = 4.4 kΩ`):

$$R_s = \left(\frac{3.3 - V}{V}\right) \times R_L, \quad \text{PPM} = 10^{\frac{\log_{10}(R_s / R_0) - 2.0}{-0.9}}$$

> **Technical Caveat:** As documented in `README.md`, these constants are preliminary estimates—not yet calibrated against a certified $\text{CH}_4$ gas standard or corrected for 5 V vs. 3.3 V heater/divider scaling.
