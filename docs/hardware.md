# Hardware Setup & Wiring

## Bill of Materials

| Component | Model / Specification | Purpose |
|---|---|---|
| **Microcontroller** | ESP32 DevKit V1 (`ESP32-WROOM-32`) | Wi-Fi/SoftAP connectivity, sensor acquisition, IMU fusion, LittleFS buffering |
| **Methane Gas Sensor** | MQ-4 Breakout Module | Analog/digital response to methane / combustible gases near muzzle |
| **Temperature & Humidity** | DHT11 Module | Ambient temperature (°C) and relative humidity (%) |
| **Inertial Sensor (IMU)** | MPU6050 6-DoF Module | 3-axis accelerometer + 3-axis gyroscope for head orientation & motion |
| **Power Supply** | 3S Li-ion Battery Pack (11.1 V nominal, 12.6 V max) | Wearable power source (voltage monitored via resistive divider) |
| **Voltage Divider** | `R1 = 30.0 kΩ`, `R2 = 7.5 kΩ` | Scales 3S pack voltage (up to 12.6 V $\rightarrow$ 2.52 V) safely within ESP32 3.3 V ADC limit |
| **Power Regulation** | 5 V Buck / Regulator + 3.3 V LDO (on DevKit) | Supplies stable 5 V for MQ-4 heater and 3.3 V logic/ESP32 |

> **Important Note on MQ-4 Voltage:** Standard MQ-4 sensor heaters require **5.0 V** on `VCC`. Because ESP32 ADC pins are **3.3 V maximum** (not 5 V tolerant), ensure your MQ-4 analog output (`AO`) stays within `0–3.3 V` (use a voltage divider if `AO` can exceed `3.3 V`).

## Verified GPIO Pin Mapping (`firmware/main/main.ino`)

| Peripheral | Pin / Signal | ESP32 GPIO | Notes |
|---|---|---|---|
| **MQ-4 Gas Sensor** | `AO` (Analog Out) | `GPIO34` (`ADC1_CH6`) | Input-only ADC1 pin (safe alongside Wi-Fi); 12-bit, `ADC_11db` attenuation |
| **MQ-4 Gas Sensor** | `DO` (Digital Out) | `GPIO27` | Comparator threshold output (`mq4_do`) |
| **DHT11 Sensor** | `DATA` | `GPIO4` | Single-wire digital sensor |
| **MPU6050 IMU** | `SDA` | `GPIO21` | Default ESP32 I2C SDA |
| **MPU6050 IMU** | `SCL` | `GPIO22` | Default ESP32 I2C SCL (supports `0x68` and `0x69`) |
| **Battery Monitor** | Divider Midpoint | `GPIO35` (`ADC1_CH7`) | Input-only ADC1 pin; `R1 = 30.0 kΩ` (pack +), `R2 = 7.5 kΩ` (GND) |

## Battery Voltage Calculation

From `readBattery()` in `firmware/main/main.ino`:

$$V_{\text{pack}} = V_{\text{ADC}} \times \frac{R_1 + R_2}{R_2} \times \text{BATTERY\_CAL\_FACTOR} = V_{\text{ADC}} \times \frac{30.0 + 7.5}{7.5} \times 1.0 = V_{\text{ADC}} \times 5.0$$

Per-cell voltage ($V_{\text{pack}} / 3$) is interpolated against an 11-point Li-ion discharge table (`4.20 V` = `100%` down to `3.20 V` = `0%`).

## Default IMU Mounting Coordinate Convention

The firmware defaults assume the MPU6050 enclosure is mounted on the crown/muzzle halter with:
- **$+X$**: Forward along the cow's head/snout
- **$+Y$**: Lateral across the head
- **$+Z$**: Upward normal to the crown/halter

If physical testing shows inverted pitch, roll, or turning direction, polarity flags (`invertPitch`, `invertRoll`, `invertYaw`) can be inverted from the dashboard and persisted in ESP32 NVS.
