# Telemetry Data Format & Firebase Paths

## Firebase Realtime Database Structure

Every device writes and reads under `/devices/<DEVICE_ID>` (default `DEVICE_ID = "cow_014"`):

| Firebase Path | Producer | Consumer | Purpose |
|---|---|---|---|
| `/devices/<id>/current` | ESP32 (`PUT` every 5 s) | Dashboard (`onValue`) | Latest sensor snapshot |
| `/devices/<id>/history/<pushKey>` | ESP32 (`POST` every 5 s & drain) | Dashboard (`limitToLast(60)` / full export) | Time-series historical archive |
| `/devices/<id>/ai_analysis` | External AI service (optional) | Dashboard (`onValue`) | Health/anomaly follow-up analysis |
| `/devices/<id>/calibration_status` | ESP32 (`PUT` on boot & calibration) | Dashboard (`onValue`) | Saved NVS biases, neutral ref, status message |
| `/devices/<id>/calibration_command` | Dashboard (`set`) / ESP32 (`GET`/`PUT`) | Both | Remote calibration trigger & execution result |

## Telemetry JSON Payload (ESP32 -> Firebase & `/buffer.jsonl`)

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

## Field Reference

| Field | Type | Unit / Values | Source |
|---|---|---|---|
| `device_id` | string | e.g., `"cow_014"` | Firmware constant `DEVICE_ID` |
| `timestamp` | integer | Unix seconds (NTP) or uptime seconds (`time_synced: false`) | `getTimestampSeconds()` |
| `time_synced` | boolean | `true` / `false` | NTP status |
| `temperature` | float | °C | DHT11 (`GPIO4`) |
| `humidity` | float | % RH | DHT11 (`GPIO4`) |
| `mq4_adc` | integer | `0–4095` (12-bit ADC) | `analogRead(MQ4_AO)` (`GPIO34`) |
| `mq4_voltage` | float | Volts (`0.0–3.3 V`) | `analogReadMilliVolts(MQ4_AO) / 1000.0` |
| `methane_ppm` | float | Approximate PPM (uncalibrated) | `calculateMQ4PPM()` |
| `mq4_do` | integer | `0` or `1` | `digitalRead(MQ4_DO)` (`GPIO27`) |
| `battery_v` | float | Volts (3S pack) | Voltage divider on `GPIO35` |
| `battery_pct` | float | `0–100` % | Single-cell discharge LUT |
| `imu.ax`, `ay`, `az` | float | m/s² (calibrated) | MPU6050 accelerometer |
| `imu.gx`, `gy`, `gz` | float | rad/s (bias-subtracted) | MPU6050 gyroscope |
| `imu.roll`, `pitch`, `yaw` | float | Degrees | Complementary filter (`alpha = 0.95`) |
| `imu.rel_roll`, `rel_pitch` | float | Degrees | Relative to saved NVS neutral reference |
| `cow_head_position` | string | `Head Up` / `Head Level` / `Head Down` / `Unknown` | `evaluateCowOrientation()` |
| `cow_side_tilt` | string | `Tilted Left` / `Level` / `Tilted Right` / `Unknown` | `evaluateCowOrientation()` |
| `cow_head_turning` | string | `Turning Left` / `Facing Forward` / `Turning Right` / `Unknown` | `evaluateCowOrientation()` |
| `cow_movement_status` | string | `Moving` / `Stationary` / `Unknown` | `evaluateCowOrientation()` |

## Timestamp & Excel / CSV Export Handling (`dashboard/index.html`)

- **CSV Export Columns (24 total):**
  `timestamp`, `timestamp_ist`, `device_id`, `temperature`, `humidity`, `mq4_adc`, `mq4_voltage`, `mq4DO`, `methane_ppm`, `battery_v`, `battery_pct`, `imu.ax`, `imu.ay`, `imu.az`, `imu.gx`, `imu.gy`, `imu.gz`, `imu.roll`, `imu.pitch`, `imu.yaw`, `cow_head_position`, `cow_side_tilt`, `cow_head_turning`, `cow_movement_status`.
- **IST Conversion (`formatIST()`):** Safely distinguishes Unix seconds (`< 1e11`) vs. milliseconds (`> 1e11`), flags pre-NTP boot timestamps (`< 1e12 ms`) as `Uptime: <n>s (Unsynced)`, and formats synced records in **Asia/Kolkata (UTC+05:30)** as `DD-MM-YYYY HH:MM:SS AM/PM`.
- Exported files include a UTF-8 BOM (`\uFEFF`) so Excel opens Unicode headers and formatting cleanly.
