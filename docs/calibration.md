# MPU6050 Calibration & Orientation Classification

## Overview

The firmware implements a **two-stage persistent calibration system** stored in ESP32 NVS (`Preferences` namespace `"cattle_imu"`), ensuring biases and neutral head angles survive reboots without automatic reset.

---

## Stage 1: Stationary IMU Sensor Calibration (`calibrateIMU`)

**Purpose:** Remove fixed gyroscope zero-rate drift and accelerometer zero-$g$ bias without erasing the gravity vector needed for tilt estimation.

### Procedure
1. Place the wearable on a **flat, completely stationary surface**.
2. Trigger calibration via:
   - Dashboard button: **`Calibrate IMU`** (writes `{ action: "calibrate_imu" }` to Firebase `calibration_command`)
   - Local ESP32 web page: `http://192.168.4.1/calibrate-imu`
   - USB Serial Monitor (`115200` baud): send `cal_imu`
3. The ESP32 collects **1,000 samples** (~2.3 seconds) and runs Welford's online mean/variance + peak-to-peak range check:
   - **Motion Rejection:** Automatically rejects calibration (preserving prior valid NVS offsets) if any gyroscope axis range exceeds `0.25 rad/s` or std dev exceeds `0.05 rad/s`, if accelerometer magnitude spread exceeds `1.5 m/s²` (std dev `> 0.35 m/s²`), or if mean angular velocity exceeds `0.40 rad/s`.
4. **Bias Calculation:**
   - **Gyroscope:** $\text{bias}_{x,y,z} = \bar{g}_{x,y,z}$ subtracted from all future readings (`gx = rawGx - gyroBiasX`, etc.) so stationary outputs stay near `0 rad/s`.
   - **Accelerometer (Gravity-Preserving):**
     - If placed flat/axis-aligned (dominant axis $> 0.96 \times |\bar{\mathbf{a}}|$): removes lateral axis offsets and anchors the vertical gravity axis to $\pm 9.80665\text{ m/s}^2$ (`accBiasZ = meanAz - copysignf(9.80665f, meanAz)`).
     - If calibrated while mounted at a slope ($> 16^\circ$): sets `accBias = (0, 0, 0)` so gravity projections on X/Y are preserved, and normalizes magnitude via `accScale = constrain(9.80665f / meanMag, 0.85f, 1.15f)`.

---

## Stage 2: Muzzle Wearable Neutral Reference Calibration (`calibrateNeutralReference`)

**Purpose:** Record the physical mounting angle of the muzzle halter when the animal is standing comfortably with its head level.

### Procedure
1. Mount the wearable in its normal position on the cow's muzzle/halter.
2. Hold the cow's head in a comfortable neutral posture.
3. Trigger reference capture via:
   - Dashboard button: **`Set Neutral Reference`**
   - Local ESP32 web page: `http://192.168.4.1/calibrate-ref`
   - USB Serial Monitor: send `cal_ref`
4. The ESP32 averages `50` calibrated accelerometer samples (~250 ms, rejecting excessive rapid motion) to store `refPitchDeg` and `refRollDeg` in NVS.

---

## Orientation Classification & Hysteresis

Relative head angles are computed from the 20 Hz complementary filter (`alpha = 0.95`) against the saved neutral reference:

$$\text{relPitch} = s_p \cdot (\text{pitchDeg} - \text{refPitchDeg}), \quad \text{relRoll} = s_r \cdot (\text{rollDeg} - \text{refRollDeg})$$

| Parameter | Trigger Threshold | Release Threshold | Output Labels |
|---|---|---|---|
| **Head Position** (`relPitch`) | `> +15°` / `< -15°` | `< +10°` / `> -10°` | `Head Up`, `Head Level`, `Head Down` |
| **Side Tilt** (`relRoll`) | `> +15°` / `< -15°` | `< +10°` / `> -10°` | `Tilted Right`, `Level`, `Tilted Left` |
| **Head Turning** (`gzTurn`) | `> +0.20` / `< -0.20 rad/s` | `< +0.10` / `> -0.10 rad/s` | `Turning Left`, `Facing Forward`, `Turning Right` |
| **Movement** (`|mag - 9.81|`, `|g|`) | `> 1.8 m/s²` or `> 0.25 rad/s` | `< 1.0 m/s²` and `< 0.12 rad/s` | `Moving`, `Stationary` |

If valid IMU data is unavailable (`!mpuAvailable` or all-zero reading), all four fields report `Unknown`.

---

## Limitations & Physical Validation

- **No Magnetometer:** MPU6050 is a 6-DoF sensor (no compass); absolute heading cannot be maintained long-term from yaw integration alone, so turning uses instantaneous calibrated Z-axis angular velocity (`gz`).
- **Physical Testing Required:** Axis directions (`Head Up` vs `Head Down`, `Tilted Left` vs `Tilted Right`, `Turning Left` vs `Turning Right`) depend on how the enclosure is strapped to the muzzle and must be physically verified on the device using the **Mounting Axis Polarity** checkboxes before field trials.
