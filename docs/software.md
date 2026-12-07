# Software Architecture & Modules

## 1. Firmware (`firmware/main/main.ino`)

Written in Arduino C++ for the **ESP32 Arduino Core**:

### Core Libraries Used
- **ESP32 Built-in Core Libraries:** `Wire.h`, `WiFi.h`, `WiFiClientSecure.h`, `HTTPClient.h`, `DNSServer.h`, `WebServer.h`, `ESPmDNS.h`, `LittleFS.h`, `Preferences.h`, `time.h`, `math.h`
- **External Arduino Libraries Required:**
  - `DHT sensor library` (by Adafruit) + `Adafruit Unified Sensor`
  - `Adafruit MPU6050` (by Adafruit) + `Adafruit BusIO`
  - `ArduinoJson` (v7.x syntax: `JsonDocument` and `.to<JsonObject>()`)

### Execution Schedule (`loop()`)
- **HTTP & Captive Portal (`every iteration`):** `dnsServer.processNextRequest()` and `localServer.handleClient()` keep `http://192.168.4.1` and `http://cattle-monitor.local` responsive continuously.
- **Background Wi-Fi Reconnect (`30,000 ms`):** If credentials exist in `"cattle_wifi"` NVS and `WiFi.status() != WL_CONNECTED`, calls `WiFi.begin(savedWifiSsid, savedWifiPass)` without disabling SoftAP.
- **NTP Time Sync (`30,000 ms` until synced):** Queries `pool.ntp.org` and `time.google.com`.
- **Sensor Sampling:** MQ-4 (`1,000 ms`), DHT11 (`3,000 ms`), MPU6050 complementary filter (`50 ms` / ~20 Hz), Battery (`5,000 ms`).
- **Telemetry Push / Buffering (`5,000 ms`):** Publishes JSON via HTTPS `PUT /current` + `POST /history`, or appends to `/buffer.jsonl` when offline.
- **Offline Buffer Drain & Remote Calibration (`loop()` / `5,000 ms`):** Drains up to `3` buffered lines per loop when online and polls `/calibration_command`.
- **Serial Console Diagnostics:** Supports `cal_imu`, `cal_ref`, `cal_reset`, and `cal_status` commands at `115200` baud.

## 2. Web Dashboard (`dashboard/index.html`)

Single-file dark-themed responsive web application using:
- **Firebase JS SDK v10.12.2** (`firebase-app.js`, `firebase-database.js`) loaded via ES module CDN.
- **Chart.js v4.4.1** for live/historical multi-series charts (`envChart`, `methaneChart`, `accelChart`, `gyroChart`, `allSensorsChart`, and click-to-expand `modalChart`).
- **Google Fonts:** `IBM Plex Sans` and `IBM Plex Mono`.

### Dashboard Capabilities
- **Two Views:**
  - **Researcher Dashboard:** Simplified 8-card **Live Readings** grid (`Temperature`, `Humidity`, `Methane`, `Battery`, `Head Position`, `Side Tilt`, `Head Turning`, `Movement`), configurable Methane Alert threshold + High Methane warning modal + AI Follow-Up diagnostic modal (`/ai_analysis`), CSV downloads, **Cow Head Orientation** panel with Artificial Horizon Tilt Indicator and Calibration Controls, and expandable 6-DoF raw telemetry.
  - **Farmer View:** Simplified green/yellow status cards (`Temperature`, `Methane`, `Activity & Head Posture`, `Overall Status`) and AI Health card.
- **Multilingual UI:** Real-time switching across English (`en`), Tamil (`ta`), and Hindi (`hi`).
- **Device Watchdog & Freshness:** Detects live (5 s cadence), stale, or offline/stored states using the reading timestamp (`OFFLINE_AFTER_MS = 15000`).
- **Dynamic Fallbacks & CSV Export:** Computes fallback `methane_ppm` and orientation labels for legacy history records lacking precomputed fields, and exports UTF-8 BOM `.csv` files (`Last 60 Readings` and `Complete History`) with IST timestamps (`timestamp_ist`).

## 3. MQ-4 Methane Estimation Formula

Currently both firmware and dashboard compute an approximate PPM estimate from analog voltage $V$ (`RL = 1.0 kΩ`, `RO = 4.4 kΩ`):

$$R_s = \left(\frac{3.3 - V}{V}\right) \times R_L, \quad \text{PPM} = 10^{\frac{\log_{10}(R_s / R_0) - 2.0}{-0.9}}$$

> **Technical Caveat:** As documented in `README.md`, these constants are preliminary estimates—not yet calibrated against a certified $\text{CH}_4$ gas standard or corrected for 5 V vs. 3.3 V heater/divider scaling.
