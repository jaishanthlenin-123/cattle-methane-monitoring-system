# System Architecture

## End-to-End Architecture

The wearable cattle monitoring prototype bridges edge sensing on an ESP32 microcontroller with cloud telemetry in Firebase Realtime Database and a browser-based research/farmer dashboard.

```mermaid
flowchart LR
    subgraph Edge["Edge Wearable (ESP32 DevKit V1)"]
        MQ4["MQ-4 Gas Sensor<br/>(GPIO34 AO / GPIO27 DO)"]
        DHT["DHT11 Sensor<br/>(GPIO4)"]
        IMU["MPU6050 6-DoF IMU<br/>(I2C GPIO21/22)"]
        BAT["3S Li-ion Divider<br/>(GPIO35)"]
        MCU["ESP32 Firmware<br/>20 Hz Filter + NVS Cal"]
        FS["LittleFS Flash<br/>Segmented JSONL FIFO (max 3,000)"]
        AP["Always-On SoftAP + WebServer<br/>192.168.4.1 / cattle-monitor.local"]

        MQ4 --> MCU
        DHT --> MCU
        IMU --> MCU
        BAT --> MCU
        MCU -->|Online: every 1.5s| STA["Wi-Fi STA"]
        MCU -->|Offline / Push Failed| FS
        FS -->|Chronological Drain 4/cycle on Reconnect| STA
        MCU --> AP
    end

    subgraph Cloud["Firebase Cloud"]
        RTDB["Firebase Realtime Database<br/>(asia-southeast1)"]
        HOST["Firebase Hosting<br/>(dashboard/index.html)"]
    end

    subgraph Client["User Interfaces"]
        WEB["Web Dashboard<br/>(Researcher & Farmer Views)"]
        LOCAL["Phone / Laptop Local Browser"]
    end

    STA -->|HTTPS PUT /current & POST /history| RTDB
    RTDB -->|GET/PUT calibration_command & calibration_status| STA
    HOST --> WEB
    RTDB <-->|Live onValue + Calibration Commands| WEB
    AP <-->|Captive Portal / HTTP JSON API| LOCAL
```

## Communication & Data Flow

1. **Sensor Acquisition (`firmware/main/main.ino`, Core 1):**
   - `MQ-4`, `DHT11`, and `Battery` voltage divider sampled coherently every **1.5 seconds** (`TELEMETRY_INTERVAL = 1500 ms`).
   - `MPU6050` accelerometer and gyroscope sampled continuously at **~20 Hz** (`IMU_FILTER_INTERVAL = 50 ms`) and fused through a complementary filter (`alpha = 0.95`) using calibration biases and neutral head reference angles loaded from ESP32 NVS (`Preferences`).
2. **Telemetry Transmission (1.5-Second Option A Cadence, Dual-Core):**
   - Every `1,500 ms`, Core 1 builds a JSON document with a strictly unique sample timestamp, orientation states, and calibration flags, and enqueues it into a mutex-protected `16`-slot RAM queue (`enqueueTelemetry()`).
   - A dedicated Core 0 uploader task (`firebaseWorkerTask`) reuses a TLS-verified `WiFiClientSecure` socket (`GOOGLE_TRUST_ROOT_CA`) to push `PUT /devices/<DEVICE_ID>/current.json` and `POST /devices/<DEVICE_ID>/history.json` without blocking Core 1 sampling.
   - When offline, or if `POST /history` fails (`!= 200`), or when a backlog already exists in flash, the record is queued cleanly into LittleFS JSONL chunks.
3. **Dual AP+STA Connectivity & Local WebServer:**
   - The ESP32 initializes `WIFI_AP_STA` unconditionally on boot (`CattleMonitor_Setup` SoftAP at `192.168.4.1`, DNS captive portal on port 53, HTTP WebServer on port 80, and `cattle-monitor.local` mDNS).
   - If Wi-Fi credentials are saved in NVS (`"cattle_wifi"`), the ESP32 connects at boot (up to `12,000 ms`) and retries in the background every `30,000 ms` if disconnected.
   - Even when completely offline from external routers, users can connect to `CattleMonitor_Setup` (`http://192.168.4.1`) to view `/api/telemetry` updates every 1.5 seconds, calibrate the IMU, or update Wi-Fi credentials.
4. **Offline Buffer Recovery (`No OTA` 1.875 MiB LittleFS Partition):**
   - Upon Wi-Fi reconnection, Core 0 reads up to `DRAIN_PER_LOOP = 4` oldest lines chronologically (`peekOldestBufferedLine()`), `POST`s each to `/devices/<DEVICE_ID>/history.json`, and advances the cursor / removes finished chunk files (`popOldestBufferedLine()`) only after receiving HTTP `200`.
   - Maximum **`MAX_BUFFERED_LINES = 3000`** entries (**~75 minutes** offline at `1.5 s/reading`). Under the preserve-oldest overflow policy, when `3,000` lines or the `8 KiB` LittleFS free-space floor is reached, older unsent records are preserved and overflow counts are logged to Serial rather than deleting old data.
5. **Firebase Security Architecture:**
   - Production deployments should replace expired test-mode rules with `firebase/database.rules.json` and enable Firebase Authentication / device credentials so each device can write only to `/devices/<DEVICE_ID>/...`.
