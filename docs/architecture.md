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
        FS["LittleFS Flash<br/>/buffer.jsonl (max 1,000)"]
        AP["Always-On SoftAP + WebServer<br/>192.168.4.1 / cattle-monitor.local"]

        MQ4 --> MCU
        DHT --> MCU
        IMU --> MCU
        BAT --> MCU
        MCU -->|Online: every 5s| STA["Wi-Fi STA"]
        MCU -->|Offline / Push Failed| FS
        FS -->|Auto-Drain 3/loop on Reconnect| STA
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

1. **Sensor Acquisition (`firmware/main/main.ino`):**
   - `DHT11` temperature and humidity sampled every **3 seconds** (`DHT_INTERVAL`).
   - `MQ-4` analog voltage and ADC sampled every **1 second** (`MQ4_INTERVAL`, 20-sample average).
   - `MPU6050` accelerometer and gyroscope sampled at **~20 Hz** (`IMU_FILTER_INTERVAL = 50 ms`) and fused through a complementary filter (`alpha = 0.95`) using calibration biases and neutral head reference angles loaded from ESP32 NVS (`Preferences`).
   - `Battery` pack voltage sampled every **5 seconds** (`BATTERY_INTERVAL`) across a 30 kΩ / 7.5 kΩ divider.
2. **Telemetry Transmission (5-Second Cadence):**
   - Every `5,000 ms` (`PUSH_PERIOD`), `loop()` serializes a JSON document containing sensor values, orientation states, calibration flags, and timestamp.
   - When `WiFi.status() == WL_CONNECTED`, `pushToFirebase()` performs an HTTPS `PUT` to `/devices/<DEVICE_ID>/current.json` and an HTTPS `POST` to `/devices/<DEVICE_ID>/history.json`.
   - When offline or if either HTTP write fails (`!= 200`), `appendToBuffer()` writes the JSON line to `/buffer.jsonl` in LittleFS.
3. **Dual AP+STA Connectivity & Local WebServer:**
   - The ESP32 initializes `WIFI_AP_STA` unconditionally on boot (`CattleMonitor_Setup` SoftAP at `192.168.4.1`, DNS captive portal on port 53, HTTP WebServer on port 80, and `cattle-monitor.local` mDNS).
   - If Wi-Fi credentials are saved in NVS (`"cattle_wifi"`), the ESP32 connects at boot (up to `12,000 ms` non-blocking wait) and retries in the background every `30,000 ms` if disconnected.
   - Even when completely offline from external routers, users can connect to `CattleMonitor_Setup` (`http://192.168.4.1`) to view `/api/telemetry` updates every 2 seconds, calibrate the IMU, or update Wi-Fi credentials.
4. **Offline Buffer Recovery (`drainBufferToFirebase`):**
   - Upon Wi-Fi reconnection, `loop()` reads up to `DRAIN_PER_LOOP = 3` oldest lines from `/buffer.jsonl` per iteration (`peekOldestLine()`), `POST`s each to `/devices/<DEVICE_ID>/history.json`, and removes the line (`trimOldestLines(1)`) only after receiving HTTP `200`.
   - If `/buffer.jsonl` reaches `MAX_BUFFERED_LINES = 1000` while offline, `appendToBuffer()` trims the oldest record(s) to preserve the newest 1,000 entries (~83 minutes at 5 s/reading).
5. **Firebase Security Architecture:**
   - Production deployments should replace expired test-mode rules with `firebase/database.rules.json` and enable Firebase Authentication / device credentials so each device can write only to `/devices/<DEVICE_ID>/...`.
