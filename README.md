# Wearable Methane Monitoring System for Livestock – An IoT-Based Smart Monitoring Solution

> **Status:** Engineering Proof-of-Concept Prototype (Hardware & Cloud Software Implemented; Field Validation Pending)

An end-to-end, wearable, muzzle-mounted IoT monitoring system designed to collect preliminary gas-sensor responses, microclimate telemetry, and head-orientation dynamics from cattle using an **ESP32 DevKit V1**, **MQ-4**, **DHT11**, **MPU6050**, **Firebase Realtime Database**, and a multilingual **Web Dashboard**.

---

## Table of Contents

- [Project Overview](#project-overview)
- [Key Features](#key-features)
- [Dashboard Screenshots](#dashboard-screenshots)
- [System Architecture](#system-architecture)
- [Hardware Requirements](#hardware-requirements)
- [Software Requirements](#software-requirements)
- [Firmware Setup](#firmware-setup)
- [Firebase Setup](#firebase-setup)
- [Dashboard Setup](#dashboard-setup)
- [Sensor Data Format](#sensor-data-format)
- [Data Collection Methodology](#data-collection-methodology)
- [Offline Storage and Recovery](#offline-storage-and-recovery)
- [MPU6050 Calibration](#mpu6050-calibration)
- [Repository Structure](#repository-structure)
- [Security Considerations](#security-considerations)
- [Limitations](#limitations)
- [Future Improvements](#future-improvements)
- [Team](#team)
- [License and Intellectual Property](#license-and-intellectual-property)

---

## Project Overview

Enteric fermentation in ruminant livestock (such as cattle) is a major agricultural source of methane ($\text{CH}_4$), a potent greenhouse gas. Understanding how methane concentration near the animal's breathing zone fluctuates across feeding cycles, environmental conditions, and head posture is valuable for livestock nutrition studies and agricultural emissions research.

This **proof-of-concept prototype** is a compact wearable telemetry unit intended to be mounted near the cow's muzzle/halter to log:
- Preliminary MQ-4 gas-sensor responses (`ADC`, `voltage`, and unvalidated approximate PPM estimate)
- Ambient temperature and relative humidity (`DHT11`)
- Wearable head posture, side tilt, turning motion, and kinematic activity (`MPU6050`)
- 3S Li-ion battery pack voltage and state-of-charge percentage

The intended experimental workflow collects structured sensor readings **before and after feeding** (morning, lunch, and dinner) to observe post-feeding gas-response trends relative to pre-feeding baselines, with resilient offline flash buffering when stable barn/pasture Wi-Fi is unavailable.

---

## Key Features

Every feature listed below is implemented directly in [firmware/main/main.ino](firmware/main/main.ino) and [dashboard/index.html](dashboard/index.html):

- **ESP32 Sensor Data Acquisition:** Coherent non-blocking sampling every **1.5 seconds (`1500 ms`)** for MQ-4, DHT11, and 3S Li-ion battery divider, paired with a continuous `~20 Hz` MPU6050 complementary filter (`50 ms`).
- **MQ-4 Gas Sensor Telemetry:** Averages 20 ADC samples (`analogRead` and `analogReadMilliVolts`), logs digital comparator state (`DO`), and calculates a preliminary power-law PPM estimate.
- **Temperature & Humidity Monitoring:** Ambient microclimate logging via DHT11.
- **MPU6050 Cow Head Orientation Monitoring:** 20 Hz complementary filter (`alpha = 0.95`) with hysteresis classification into **Head Position** (`Head Up` / `Head Level` / `Head Down`), **Side Tilt** (`Tilted Left` / `Level` / `Tilted Right`), **Head Turning** (`Turning Left` / `Facing Forward` / `Turning Right`), and **Movement** (`Moving` / `Stationary`), falling back cleanly to `Unknown` when IMU data is missing.
- **Two-Stage MPU6050 Calibration (NVS Persistent):**
  - **Stage 1:** 1,000-sample stationary gyroscope bias removal and gravity-preserving accelerometer calibration with automatic motion rejection.
  - **Stage 2:** Muzzle neutral-head reference capture (`refPitch`, `refRoll`) saved in ESP32 NVS (`Preferences`) so offsets persist across reboots.
- **Remote & Local Calibration Controls:** Trigger calibration from the protected management portal (`/admin/` via Firebase `calibration_command` using Email/Password auth), the ESP32 local portal (`http://192.168.4.1` or `http://cattle-monitor.local`), or USB Serial (`115200` baud). Public visitors on `/` see live `calibration_status` read-only.
- **Always-On ESP32 Access Point & Captive Portal:** Runs in `WIFI_AP_STA` mode (`CattleMonitor_Setup` at `192.168.4.1` with `DNSServer` captive portal and HTTP JSON `/api/telemetry`), allowing direct phone onboarding, live sensor viewing, and Wi-Fi scanning/saving even when no router or internet is available.
- **Auto-Reconnect & Firebase RTDB Integration:** Dedicated background uploader task pushes live snapshots (`/devices/<id>/current`) and time-series history (`/devices/<id>/history`) every **1.5 seconds (`1500 ms`)** over persistent TLS HTTPS (`GOOGLE_TRUST_ROOT_CA`), with non-blocking `1500 ms` sensor sampling and automatic 30-second background Wi-Fi reconnection.
- **LittleFS Offline Data Buffering:** Segmented JSONL FIFO queue (`/buf_*.jsonl` chunks + `/buffer.meta`, with automatic legacy `/buffer.jsonl` drain) storing up to **`3,000` readings** (**~75 minutes** offline at `1.5 s`), draining chronologically to Firebase `/history` on reconnect and preserving oldest unsent records on full.
- **Multilingual Live Web Dashboard:** Built with **Researcher Dashboard** (8-card Live Readings grid, Cow Head Orientation panel with Artificial Horizon tilt visualizer, Chart.js history plots, Methane Alert modal, AI Health follow-up listener) and **Farmer View**, translated across **English**, **Tamil**, and **Hindi**.
- **CSV / Excel Data Export:** One-click UTF-8 BOM CSV downloads (`Last 60 Readings` and `Complete History`) with 9 monitoring columns including IST timestamps (`timestamp_ist`, `DD-MM-YYYY HH:MM:SS AM/PM`), gas/microclimate values, and orientation labels.

---

## Dashboard Screenshots

The screenshots below show the existing web dashboard of the cattle methane monitoring system, illustrating live telemetry cards, orientation tracking, two-stage IMU calibration controls, sensor charts, and CSV export tools.

### Main Dashboard, Live Sensor Readings & Data Export

Displays the main Researcher Dashboard view (`cow_014`), including the multilingual selector (`English`), device connection bar (`Connect` / `Disconnect` and connection status), view toggle (`Researcher Dashboard` / `Farmer View`), the 8-card **Live Readings** grid (Temperature, Humidity, Methane, Battery, Head Position, Side Tilt, Head Turning, and Movement), the **Methane Alert** threshold configuration (`300 ppm`), and the **Download Data** export buttons (`Last 60 Readings` and `Complete History`).

![Main Dashboard, Live Sensor Readings, and Data Export](assets/screenshots/Dashboard.png)

### Cow Orientation Monitoring & Calibration Interface

Shows the **Cow Head Orientation** panel backed by the MPU6050 IMU (`Head Position`, `Side Tilt`, `Head Turning`, and `Movement` cards with live angles and activity values), the **IMU & Muzzle Reference Calibration** interface (`Calibrate IMU`, `Set Neutral Reference`, and `Recalibrate / Reset` controls with saved bias and neutral reference readouts), the **Wearable Tilt Indicator** artificial horizon visualizer, and the **Animal Posture & Behavioral Context** summary.

![Cow Orientation Monitoring and Calibration Interface](assets/screenshots/IMU.png)

### Historical Data and Analytics

Shows the **Sensor Charts** section with four multi-point time-series plots tracking **Temperature & Humidity**, **Methane** concentration estimates (`ppm`), 3-axis **Acceleration** (`Accel X`, `Accel Y`, `Accel Z`), and 3-axis **Gyroscope** angular velocity (`Gyro X`, `Gyro Y`, `Gyro Z`).

![Historical Data and Sensor Charts](assets/screenshots/GRAPHS.png)

---

## System Architecture

```mermaid
flowchart LR
    S["Sensors: MQ-4 + DHT11 + MPU6050 + 3S Battery"] --> ESP["ESP32 DevKit V1<br/>(1.5s Sampling + 20 Hz Filter + NVS Cal)"]
    ESP -->|"Every 1.5s (Wi-Fi Online)"| WIFI["Wi-Fi Router / Phone Hotspot"]
    ESP -->|"Every 1.5s (Offline / Failed Push)"| LFS["LittleFS Segmented JSONL FIFO<br/>(Max 3,000 Records / 75 min)"]
    LFS -->|"Auto-Drain (4 records/cycle on reconnect)"| WIFI
    ESP <-->|"Always-On SoftAP (192.168.4.1)<br/>Captive Portal + Local UI"| PHONE["Local Phone / Laptop Browser"]
    WIFI <-->|"HTTPS REST PUT/POST/GET"| RTDB["Firebase Realtime Database<br/>(/current, /history, /calibration_*)"]
    RTDB <-->|"Real-time onValue + Commands"| DASH["Web Dashboard<br/>(Firebase Hosting)"]
```

- When **Wi-Fi is connected**, the ESP32 syncs NTP time, pushes telemetry to `/devices/<DEVICE_ID>/current` and `/devices/<DEVICE_ID>/history` every **1.5 seconds (`1500 ms`)** via its dedicated background Core 0 worker task, and drains queued LittleFS records chronologically.
- When **Wi-Fi is unavailable**, the ESP32 continues reading sensors every **1.5 seconds** on Core 1 without blocking, buffers each JSON record to LittleFS up to `3,000` entries (~75 minutes offline), retries the saved Wi-Fi network in the background every 30 seconds, and keeps its SoftAP web server (`http://192.168.4.1`) accessible locally.

For deeper architectural details, see [docs/architecture.md](docs/architecture.md).

---

## Hardware Requirements

| Component | Details |
|---|---|
| **ESP32 DevKit V1 (`ESP32-WROOM-32`)** | Dual-core Wi-Fi MCU with internal flash (LittleFS + NVS) |
| **MQ-4 Gas Sensor Module** | Semiconductor $\text{CH}_4$ / combustible gas sensor (requires 5 V heater supply; ADC input capped at $\le 3.3\text{ V}$) |
| **DHT11 Sensor** | Digital temperature and humidity sensor |
| **MPU6050 6-DoF IMU** | 3-axis accelerometer + 3-axis gyroscope over I2C (`0x68` / `0x69`) |
| **Battery & Power Supply** | 3S Li-ion pack (11.1 V–12.6 V), 5 V regulator for MQ-4, jumper wires, voltage divider (`30 kΩ` + `7.5 kΩ`) |

### GPIO Pin Assignments (Verified from `firmware/main/main.ino`)

| Signal | ESP32 Pin | Notes |
|---|---|---|
| MQ-4 Analog Out (`AO`) | `GPIO34` | `ADC1_CH6` (12-bit, `ADC_11db`) |
| MQ-4 Digital Out (`DO`) | `GPIO27` | Threshold digital input |
| DHT11 `DATA` | `GPIO4` | Digital temperature & humidity |
| MPU6050 `SDA` | `GPIO21` | I2C Data |
| MPU6050 `SCL` | `GPIO22` | I2C Clock |
| 3S Battery Divider | `GPIO35` | `ADC1_CH7` (`R1 = 30.0 kΩ`, `R2 = 7.5 kΩ`) |

Full wiring notes and voltage divider formulas are documented in [docs/hardware.md](docs/hardware.md).

---

## Software Requirements

### Firmware Dependencies
- **Arduino IDE** (v2.x recommended) with **ESP32 Board Support** (`esp32` by Espressif Systems)
- **Built-in ESP32 Core Libraries:** `Wire`, `WiFi`, `WiFiClientSecure`, `HTTPClient`, `DNSServer`, `WebServer`, `ESPmDNS`, `LittleFS`, `Preferences`, `time`, `math`
- **Install via Arduino Library Manager:**
  - `DHT sensor library` (by Adafruit)
  - `Adafruit Unified Sensor` (by Adafruit)
  - `Adafruit MPU6050` (by Adafruit, with `Adafruit BusIO`)
  - `ArduinoJson` (v7.x)

### Web & Cloud Stack
- **Frontend:** Vanilla HTML5, CSS3, JavaScript (ES Modules), Chart.js `4.4.1`, Firebase JS SDK `10.12.2`
- **Cloud:** Firebase Realtime Database (`asia-southeast1`) and Firebase Hosting
- **Validation (Optional):** Python 3 + Node.js (`scripts/validate_repo.py`)

See [docs/software.md](docs/software.md) for module-by-module implementation details.

---

## Firmware Setup

1. Install **Arduino IDE** and add the **ESP32 by Espressif Systems** board package via **Boards Manager**.
2. Install the required libraries via **Library Manager**:
   - `Adafruit MPU6050`, `Adafruit Unified Sensor`, `DHT sensor library`, and `ArduinoJson` (v7+).
3. Open [`firmware/main/main.ino`](firmware/main/main.ino) in Arduino IDE *(the parent folder must remain named `main` to match `main.ino`)*.
4. Create a gitignored `firmware/main/secrets.h` file using [`firmware/main/config.example.h`](firmware/main/config.example.h) as a template (do **not** commit real secrets to Git):
   - Set `FIREBASE_API_KEY` (the ESP32-dedicated API key restricted to Identity Toolkit & Token Service APIs), `DEVICE_AUTH_EMAIL`, and `DEVICE_AUTH_PASSWORD`.
   - Optionally set `AP_PASSWORD` (`>= 8` characters) to enable WPA2 protection on the `CattleMonitor_Setup` local configuration AP (leave empty/placeholder for open local AP).
   - Review `FIREBASE_HOST` and `DEVICE_ID` (default `"cow_014"`) in `firmware/main/main.ino`.
5. Select **Board:** `ESP32 Dev Module` (`esp32:esp32:esp32`, used for `DOIT ESP32 DEVKIT V1` hardware so partition menus are exposed) with **Partition Scheme:** **`No OTA (2MB APP/2MB SPIFFS)`** (`no_ota.csv`, `0x1E0000` = `1.875 MiB` LittleFS). *(Note: `DOIT ESP32 DEVKIT V1` defaults to `Default 4MB with spiffs` `1.375 MiB`, which cannot hold all `3,000` JSONL readings requiring ~`1.42–1.54 MiB`.)*
6. Click **Verify / Compile** (`Ctrl+R`) and then **Upload** (`Ctrl+U`) over the ESP32 **COM Port**.
7. Open **Serial Monitor** (`115200` baud) to confirm LittleFS mount, NVS calibration load, MPU6050 detection, SoftAP startup (`192.168.4.1`), NTP sync, and Firebase device authentication (`HTTP 200` pushes).
8. Connect your phone/laptop to Wi-Fi **`CattleMonitor_Setup`** (using `AP_PASSWORD` if configured), open `http://192.168.4.1`, scan/select your Wi-Fi or personal hotspot, enter the password, and click **Save & Connect WiFi**. Credentials persist in ESP32 NVS across reboots.

---

## Firebase Setup

1. Create a Firebase project in the [Firebase Console](https://console.firebase.google.com/).
2. Enable **Realtime Database** (this project uses region `asia-southeast1`).
3. **Configure Authentication, API Keys & Security Rules (Spark Free Plan):**
   - Enable **Email/Password** under **Firebase Console → Authentication → Sign-in method**.
   - Create separate Email/Password accounts for Administrator(s), Researcher(s), and each ESP32 device (e.g., `cow_014@devices.cattle-monitor.internal`).
   - Seed `/user_roles/{admin_uid}: "admin"`, `/registered_devices/cow_014`, `/device_uids/{device_uid}: "cow_014"`, and researcher assignments (`/device_access` + `/user_devices`).
   - In **Google Cloud Console → APIs & Services → Credentials**, restrict the browser Web API key by **HTTP referrers** (`https://cattle-moniter.web.app/*`, `https://cattle-moniter.firebaseapp.com/*`) + required Web SDK APIs, and create a separate ESP32 API key restricted strictly to **Identity Toolkit API** and **Token Service API** (without HTTP referrer restrictions).
   - Never deploy public `.read: true` / `.write: true` rules in production. Test [`firebase/database.rules.json`](firebase/database.rules.json) with the Firebase Local Emulator Suite (`firebase emulators:exec --only auth,database ...`) before deploying.
4. **Configure Local Firebase CLI Binding:**
   Copy [`firebase/.firebaserc.example`](firebase/.firebaserc.example) to `.firebaserc` at the repository root and replace `your-firebase-project-id` with your Firebase Project ID (`.firebaserc` is excluded via `.gitignore`).
5. **Safe Deployment Sequence (Zero Downtime):**
   1. Configure Google Cloud API key restrictions and Firebase Auth accounts/mappings while permissive rules are temporarily active.
   2. Flash `firmware/main/main.ino` + local `secrets.h` to `cow_014` and verify `HTTP 200` authenticated uploads in Serial Monitor.
   3. Deploy Hosting (`firebase deploy --only hosting`) to publish `/` (public read-only) and `/admin/` (Email/Password protected).
   4. Back up existing live RTDB rules, then deploy [`firebase/database.rules.json`](firebase/database.rules.json) (`firebase deploy --only database`).

---

## Dashboard Setup

### Run Locally
Because `dashboard/index.html` uses ES `<script type="module">` imports, serve the `dashboard/` folder over a local HTTP server rather than `file://`:

```bash
# Option 1: Using Python
python -m http.server 8080 --directory dashboard

# Option 2: Using Firebase CLI emulator/hosting server
firebase serve --only hosting
```

Then open `http://localhost:8080` (or `http://localhost:5000`), enter your Device ID (default `cow_014`), and click **Connect**.

### Public Dashboard (`/`) vs. Management Portal (`/admin/`)
- **Public Dashboard (`https://cattle-moniter.web.app/`):** Opens directly with no login screen and displays live sensor readings, charts, AI follow-up summaries, CSV exports, and read-only `calibration_status`. Public visitors cannot write to Firebase or trigger calibration.
- **Management Portal (`https://cattle-moniter.web.app/admin/`):** Requires Firebase Email/Password login. Administrators can register devices and assign/revoke researcher access; assigned researchers and administrators can trigger IMU calibration, neutral reference capture, reset, and axis polarity updates.

### Deploy to Firebase Hosting & Database Rules
`firebase.json` is configured with `"public": "dashboard"` and `"database.rules": "firebase/database.rules.json"`:

```bash
python scripts/validate_repo.py
firebase login
firebase deploy --only hosting
# Only after ESP32 auth is verified on hardware:
firebase deploy --only database
```

---

## Sensor Data Format

Every 5 seconds, the firmware uploads a JSON payload to `/devices/<DEVICE_ID>/current` (via `PUT`) and appends an archive entry to `/devices/<DEVICE_ID>/history` (via `POST`):

```json
{
  "device_id": "cow_014",
  "timestamp": 1796030733,
  "time_synced": true,
  "temperature": 23.8,
  "humidity": 45.0,
  "mq4_adc": 3,
  "mq4_voltage": 0.144,
  "methane_ppm": 28.02,
  "mq4_do": 1,
  "battery_v": 11.85,
  "battery_pct": 78,
  "imu": {
    "ax": 0.01,
    "ay": -0.02,
    "az": 9.81,
    "gx": 0.001,
    "gy": -0.001,
    "gz": 0.000,
    "roll": 0.1,
    "pitch": -0.1,
    "yaw": 0.0,
    "rel_roll": 0.0,
    "rel_pitch": 0.0
  },
  "imu_calibrated": true,
  "ref_calibrated": true,
  "cow_head_position": "Head Level",
  "cow_side_tilt": "Level",
  "cow_head_turning": "Facing Forward",
  "cow_movement_status": "Stationary"
}
```

For full field definitions, Firebase paths (`/current`, `/history`, `/ai_analysis`, `/calibration_status`, `/calibration_command`), and IST CSV column specs, see [docs/data-format.md](docs/data-format.md).

---

## Data Collection Methodology

### Intended Experimental Protocol (Field Research Workflow)
The planned livestock evaluation workflow schedules two structured recording windows around each daily feeding (**Morning**, **Lunch**, and **Dinner**):
- **Pre-feeding session:** `6 minutes` before feeding
- **Post-feeding session:** `6 minutes` after feeding
- **Sampling interval:** `1.5 seconds` (`TELEMETRY_INTERVAL = 1500 ms`)

### Calculated Readings per Session and Day
- **Per 6-minute session:** $\frac{6 \times 60\text{ s}}{1.5\text{ s}} = 240\text{ readings}$ (`40 readings/min`)
- **Per feeding cycle (12-minute before + after):** $240 \times 2 = 480\text{ readings}$
- **Per day (3 feeding cycles):** $480 \times 3 = 1,440\text{ readings/day}$ (`57,600 readings/day` if sampled continuously for 24 hours)

> **Implementation Distinction:** The **1.5-second continuous sampling loop** (`TELEMETRY_INTERVAL = 1500`), LittleFS offline buffering (`3,000` readings), and timestamped Firebase/CSV logging are automated in the firmware. Feeding-window scheduling (starting/stopping 6-minute pre/post feeding trials and labeling feeding periods) is currently performed manually by the operator rather than automated in firmware.

---

## Offline Storage and Recovery

Implemented directly in `firmware/main/main.ino`:
- **Storage Engine:** ESP32 internal flash via **LittleFS** using a segmented JSONL FIFO (`/buf_XXXXXX.jsonl` chunks of `150` lines + `/buffer.meta` cursor; legacy `/buffer.jsonl` files are also drained automatically) requiring the **`No OTA (2MB APP/2MB SPIFFS)`** (`1.875 MiB` LittleFS) partition scheme (`~1.42–1.54 MiB` for `3,000` JSONL lines + free-block headroom).
- **When Buffering Triggers:** Whenever `WiFi.status() != WL_CONNECTED`, live `POST /history` fails to receive HTTP `200`, or the `16`-slot RAM queue spills while offline, `appendToBuffer()` writes the JSONL entry safely without blocking sensor sampling.
- **Buffer Capacity & Preserve-Oldest Overflow Policy:** Maximum **`MAX_BUFFERED_LINES = 3000`** records (**~75 minutes** of continuous `1.5`-second sampling; requires at least `8 KiB` free LittleFS safety margin). When full (`3,000` lines or insufficient LittleFS space), old unsent readings are **preserved cleanly without overwriting or deleting**; the firmware logs the overflow condition to Serial (`[BUFFER FULL]` / `[LITTLEFS FULL]`) and tracks `buffer_dropped`.
- **Chronological Recovery & Duplicate Prevention:** Once Wi-Fi reconnects, the Core 0 uploader drains up to **`DRAIN_PER_CYCLE = 4`** oldest entries per pass to `/devices/<DEVICE_ID>/history` (routing new `/history` writes through the FIFO tail while a backlog exists so insertion order stays strictly chronological), advancing the cursor / freeing completed chunks **only after HTTP `200` succeeds**.

---

## MPU6050 Calibration

The firmware and dashboard implement a two-stage persistent calibration system stored in ESP32 NVS (`Preferences` namespace `"cattle_imu"`):

1. **Stage 1 — Sensor IMU Calibration (`Calibrate IMU`):**
   - Place the wearable flat and stationary; ESP32 collects **1,000 samples** and computes average gyroscope bias (`gx, gy, gz`) and accelerometer offsets while preserving the $\approx 9.81\text{ m/s}^2$ gravity vector.
   - Automatically **rejects** calibration if significant motion, vibration, or rotation is detected during sampling.
2. **Stage 2 — Muzzle Wearable Reference Calibration (`Set Neutral Reference`):**
   - Mount the wearable on the animal's muzzle with the head in a comfortable neutral posture; ESP32 captures 50 calibrated samples to record `refPitchDeg` and `refRollDeg` as the `Head Level` / `Level` zero baseline.
   - Neutral reference values **persist across reboots** and are never automatically wiped on restart.
3. **Control Interfaces:** Trigger via dashboard buttons, local ESP32 portal (`http://192.168.4.1`), or Serial Monitor commands (`cal_imu`, `cal_ref`, `cal_reset`, `cal_status`).

Detailed equations, thresholds, and physical verification steps are documented in [docs/calibration.md](docs/calibration.md).

---

## Repository Structure

```text
cattle-methane-monitoring-system/
├── README.md                        # Project overview, setup guides, and limitations
├── .gitignore                       # Excludes build outputs, secrets, temp files, .firebaserc
├── firebase.json                    # Root Firebase Hosting + RTDB rules configuration
├── firmware/
│   └── main/
│       ├── main.ino                 # ESP32 firmware (sensors, AP/STA WebServer, TLS+Auth, LittleFS)
│       └── config.example.h         # Placeholder configuration & secrets.h reference template
├── dashboard/
│   ├── index.html                   # Public read-only Multilingual Researcher & Farmer dashboard
│   ├── admin/
│   │   └── index.html               # Protected Email/Password Admin & Calibration portal (/admin/)
│   └── 404.html                     # Firebase Hosting fallback page
├── firebase/
│   ├── .firebaserc.example          # Template for Firebase project ID binding
│   ├── firebase.json.example        # Hosting + RTDB rules config example
│   └── database.rules.json          # Recommended non-public RTDB security rules
├── scripts/
│   └── validate_repo.py             # Delimiter, HTML, JS syntax, and Firebase path checker
├── docs/
│   ├── architecture.md              # Architecture, data flow, and offline recovery
│   ├── hardware.md                  # BOM, GPIO pinout, and battery divider equations
│   ├── software.md                  # Firmware/dashboard modules and MQ-4 formula notes
│   ├── calibration.md               # Two-stage MPU6050 calibration and hysteresis rules
│   ├── data-format.md               # JSON payload schema, Firebase paths, CSV columns
│   └── presentation-slide.html      # Printable project overview slide template
└── assets/
    └── screenshots/                 # Project screenshots and hardware photos
```

---

## Security Considerations

- **Wi-Fi Credentials:** Never hardcoded in source code; configured via the ESP32 captive portal (`192.168.4.1`) and stored locally in ESP32 NVS.
- **Firebase Auth & Database Rules:** Device credentials live in gitignored `firmware/main/secrets.h` and `.firebaserc` is gitignored. The public dashboard at `/` is strictly read-only with no login wall, while privileged calibration commands and role/device management live on `/admin/` behind Firebase Email/Password authentication and [`firebase/database.rules.json`](firebase/database.rules.json). Note that because the public dashboard does not require login, readings displayed on `/` are publicly readable to anyone with the RTDB URL; security rules protect all database **writes** and management nodes.

---

## Android Application

**Android App – Functional**

The Cattle Monitor Android application is built using Flutter and Dart. The application is functional, with its core screens, navigation, telemetry interface, analytics, data export and calibration interface implemented. Automated tests have passed, and both debug and release APK builds have completed successfully.

- **Framework & Language:** Flutter / Dart (`pubspec.yaml` Dart SDK `^3.14.2`)
- **App Source Directory:** [`android-app/`](android-app/) (detailed guide in [`android-app/README.md`](android-app/README.md))
- **Verification & Build Summary:**
  - **Automated tests:** `9/9` passed (`flutter test`)
  - **Static analysis:** No issues found (`flutter analyze`)
  - **Debug APK:** Successfully built (`flutter build apk --debug`)
  - **Release APK:** Successfully built (`flutter build apk --release`)
  - **Physical app testing:** Confirmed functional by the project developer *(local installation/testing only; not published on Google Play Store)*

### Technology Stack

- **UI & State:** Flutter Material 3, `material_ui`, `provider` (`ChangeNotifier` telemetry store)
- **Firebase Integration:** `firebase_core`, `firebase_database`, `firebase_auth` connected to `cattle-moniter` RTDB (`https://cattle-moniter-default-rtdb.asia-southeast1.firebasedatabase.app`)
- **Charts, Dates & Export:** `fl_chart`, `intl` (IST formatting & freshness windows), `csv`, `path_provider`, `share_plus`

### Implemented Features

- **Home Dashboard & Live Telemetry Monitoring:** Herd overview (`Total Devices`, `Online`, `Offline` counts), active device selector, DHT11 temperature & humidity, MQ-4 response (`PPM*` / `V` / `ADC`), 3S battery percentage & voltage, and IST update timestamps (`N/A` / `Unknown` shown cleanly when unavailable).
- **Device Orientation Information:** Four live posture/kinematic cards (`Head Position`, `Side Tilt`, `Head Turning`, `Movement`) displaying relative pitch, relative roll, yaw rate (`gz`), and movement state.
- **Device Listing & Individual Cow Details:** Discovers cattle devices from `/registered_devices` (admin), `/user_devices/<uid>` (researcher), or public probing (`cow_014`), shows connectivity freshness badges (`Live` / `Stale` / `Offline`), NTP vs. uptime clock status, IMU diagnostics (`Rel Pitch`, `Rel Roll`, `Abs Yaw`, `Accel Z`), and the latest 20 historical rows.
- **Historical Analytics & Trend Charts:** Interactive `fl_chart` line charts for MQ-4 response, temperature (°C), and humidity (%) with min/avg/max/latest metrics, touch tooltips in IST, time-of-day filters (`All`, `Morning`, `Lunch`, `Dinner`), sample windows (`Latest 30`, `Latest 60`, `All`), and on-demand full-archive loading.
- **CSV Data Export:** Generates UTF-8 BOM 24-column CSV datasets (raw Unix `timestamp` and formatted `timestamp_ist` matching the web dashboard schema) for either loaded rows or the complete Firebase history, shared via the Android Share Sheet.
- **Calibration Interface & Firebase Integration:** Displays live `/devices/<id>/calibration_status`, includes a Firebase Email/Password sign-in sheet (`Researcher` / `Admin`), and provides confirmation-gated dispatch (`calibrate_imu`, `calibrate_reference`, `set_axes` axis polarity toggles, `reset_calibration`) to `/devices/<id>/calibration_command` with live pending/completed/rejected feedback.

### Android Project Folder Structure

```text
android-app/
├── README.md
├── pubspec.yaml
├── analysis_options.yaml
├── android/                        # Android Gradle config, AndroidManifest, resources (google-services.json gitignored)
├── lib/
│   ├── main.dart                   # App entrypoint & MultiProvider root
│   ├── firebase_options.example.dart # Template for local FirebaseOptions (firebase_options.dart gitignored)
│   ├── firebase/
│   │   └── firebase_paths.dart     # Verified RTDB URL and node paths
│   ├── models/                     # SensorReading, ImuData, CattleDevice, CalibrationState, CalibrationCommand
│   ├── services/                   # FirebaseService, TelemetryProvider, CsvExportService
│   ├── screens/                    # Home, Devices, Details, Analytics, Export, Calibration, MainShell
│   ├── widgets/                    # SensorCard, OrientationCard, StatusBadge, TelemetryTrendChart, AuthSheet
│   ├── theme/                      # Material 3 agricultural IoT theme
│   └── utils/                      # IST timestamp conversion & staleness logic
└── test/
    └── widget_test.dart            # 9 unit & widget tests
```

### Setup, Run, Test & APK Build

**Prerequisites:** Flutter SDK (tested with `3.50.2` / Dart `3.14.2`), Android SDK & JDK 17, and local gitignored Firebase config files (`android-app/android/app/google-services.json` and `android-app/lib/firebase_options.dart` copied/generated from `android-app/lib/firebase_options.example.dart`).

```powershell
cd android-app
flutter pub get
flutter analyze
flutter test
flutter run
flutter build apk --debug
flutter build apk --release
```

---

## Limitations

- **Preliminary MQ-4 Responses Only:** The MQ-4 sensor outputs unvalidated analog voltage responses to reducing/combustible gases (and cross-sensitivity to humidity, temperature, and other gases).
- **Uncalibrated PPM Estimate:** The firmware's `calculateMQ4PPM()` function currently uses placeholder curve constants (`MQ4_RO = 4.4`, `MQ4_RL = 1.0`, `3.3 V` reference, slope `-0.9`) and has **not** been calibrated against a certified reference methane gas standard or laboratory analyzer.
- **No Claim of Emission Quantification or Reduction:** This prototype does **not** measure calibrated absolute methane concentrations, volumetric methane emission rates ($\text{g/day}$), or enteric methane reduction.
- **Physical Cattle Validation Pending:** MPU6050 posture labels (`Head Up`, `Head Level`, `Head Down`, `Tilted Left/Right`) reflect wearable enclosure tilt relative to calibrated neutral offsets and **require physical bench and live-animal validation** before behavioral conclusions are drawn.
- **No Magnetometer:** The 6-DoF MPU6050 lacks a compass; turning is detected via instantaneous gyroscope angular rate rather than drift-free absolute heading.
- **Further Testing Required:** Controlled calibration trials, waterproof enclosure hardening, and endurance testing on livestock remain to be conducted.

---

## Future Improvements

- Calibrate the MQ-4 (or upgrade to an NDIR/laser $\text{CH}_4$ sensor) against certified reference methane gases with temperature and humidity compensation.
- Conduct controlled feeding and respiration-chamber/reference-analyzer validation trials on cattle.
- Design a ruggedized, weatherproof, lightweight muzzle/halter enclosure for multi-day pasture deployment.
- Expand multi-animal fleet support, authentication tokens per ESP32 device, and long-range connectivity options (e.g., LoRa / cellular backhaul).
- Integrate validated anomaly/feeding-event analytics across multi-cattle time-series datasets.

---

## Team

- **Jaishanth**
- **Kishore**
- **Harish Kumaran**
- **Santhosh**

---

### License and Intellectual Property

This project is developed under Microcosm. Licensing, intellectual property ownership and contribution permissions are subject to the applicable organizational policies. The licensing terms are yet to be confirmed.
