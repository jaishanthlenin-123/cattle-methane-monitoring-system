/*
  ===============================================================
  ESP32 LIVESTOCK METHANE & COW ORIENTATION MONITORING SYSTEM
  ---------------------------------------------------------------
  Hardware Pinout:
    MQ-4:
      AO -> GPIO34 (ADC1_CH6 - analog)
      DO -> GPIO27 (digital threshold)

    DHT11:
      DATA -> GPIO4 (digital)

    MPU6050 (6-DoF IMU):
      SDA -> GPIO21 (I2C)
      SCL -> GPIO22 (I2C)

    Battery (3S Li-ion 11.1V - 12.6V via voltage divider):
      DIVIDER OUT -> GPIO35 (ADC1_CH7 - input only)
      R1 = 30k (pack side), R2 = 7.5k (GND side)

  Firebase RTDB:
    Host: cattle-moniter-default-rtdb.asia-southeast1.firebasedatabase.app
    Paths:
      /devices/cow_014/current   (PUT latest live state)
      /devices/cow_014/history   (POST time-series archive)

  WiFi & Connectivity Architecture (Dual AP+STA WebServer):
    1. Always-On ESP32 WebServer & Access Point:
       - On EVERY boot (even when no WiFi/Hotspot is available), ESP32 establishes
         its own SoftAP ("CattleMonitor_Setup" at http://192.168.4.1) + Captive Portal
         (DNSServer) + HTTP WebServer on port 80.
       - Connecting a phone/laptop to "CattleMonitor_Setup" opens the live dashboard,
         IMU calibration controls, and WiFi setup form immediately without blocking
         5-second LittleFS offline sensor logging.
    2. Auto-Connect & Background Reconnect to Saved WiFi / Personal Hotspot:
       - Saved SSID & Password are stored persistently in ESP32 NVS ("cattle_wifi").
       - On boot and in the background, ESP32 automatically connects to your saved
         hotspot, enables http://cattle-monitor.local (mDNS), pushes telemetry every
         5s to Firebase RTDB, and drains buffered offline LittleFS readings.
    3. Methane Gas Sensing:
       - Reads MQ-4 ADC, calibrated voltage, DO, and calculates approximate PPM.
       - Sends "mq4_adc", "mq4_voltage", "methane_ppm", and "mq4_do".
    4. MPU6050 Sensor Fusion:
       - Complementary filter estimates Roll (Side Tilt), Pitch (Head Tilt), Yaw (Turning).
    5. Offline Buffering in LittleFS:
       - Queues readings in /buffer.jsonl when offline; drains to /history when online.
  ===============================================================
*/

#include <Wire.h>
#include <DHT.h>
#include <Adafruit_MPU6050.h>
#include <Adafruit_Sensor.h>

#include <WiFi.h>
#include <WiFiClientSecure.h>
#include <HTTPClient.h>
#include <DNSServer.h>
#include <WebServer.h>
#include <ESPmDNS.h>

#include <ArduinoJson.h>
#include <LittleFS.h>
#include <Preferences.h>

#include <time.h>
#include <math.h>

// =====================================================
// ESP32 ACCESS POINT & WIFI CONFIGURATION
// =====================================================
#define AP_SSID               "CattleMonitor_Setup"
#define AP_PASSWORD           ""      // Open AP for instant phone access (192.168.4.1)
#define WIFI_BOOT_TIMEOUT_MS  12000   // Max boot wait (ms) while trying saved hotspot
#define WIFI_RETRY_INTERVAL   30000   // Background STA reconnect interval when offline (ms)

// =====================================================
// FIREBASE REALTIME DATABASE CONFIGURATION
// =====================================================
#define FIREBASE_HOST   "cattle-moniter-default-rtdb.asia-southeast1.firebasedatabase.app"
#define FIREBASE_AUTH   ""
#define DEVICE_ID       "cow_014"

// =====================================================
// TIMING INTERVALS (milliseconds)
// =====================================================
#define PUSH_PERIOD          5000     // Telemetry upload cadence: 5.0 seconds
#define DHT_INTERVAL         3000     // DHT11 sampling
#define MQ4_INTERVAL         1000     // MQ-4 sampling
#define IMU_FILTER_INTERVAL  50       // IMU filter loop (~20 Hz)
#define BATTERY_INTERVAL     5000     // Battery voltage check
#define NTP_RETRY_INTERVAL   30000    // NTP time sync retry interval

// =====================================================
// NTP CLOCK
// =====================================================
#define NTP_SERVER_1 "pool.ntp.org"
#define NTP_SERVER_2 "time.google.com"

bool timeSynced = false;
unsigned long lastNtpRetry = 0;
unsigned long lastWifiRetry = 0;

// =====================================================
// OFFLINE STORAGE (LittleFS)
// =====================================================
#define BUFFER_FILE         "/buffer.jsonl"
#define BUFFER_TMP_FILE     "/buffer.tmp"
#define MAX_BUFFERED_LINES  1000
#define DRAIN_PER_LOOP      3

// =====================================================
// SENSOR PINS & HARDWARE
// =====================================================
// DHT11
#define DHT_PIN  4
#define DHT_TYPE DHT11
DHT dht(DHT_PIN, DHT_TYPE);

// MQ-4 Methane Sensor
#define MQ4_AO   34   // ADC1_CH6
#define MQ4_DO   27   // Digital Output threshold
#define MQ4_RL   1.0  // Load resistance (kOhm)
#define MQ4_RO   4.4  // Sensor Ro in clean air (kOhm)

// Battery Divider (3S Li-ion pack on ADC1_CH7)
#define BATTERY_ADC_PIN         35
#define BATTERY_DIVIDER_R1_KOHM 30.0f
#define BATTERY_DIVIDER_R2_KOHM 7.5f
#define BATTERY_CAL_FACTOR      1.0f

// MPU6050 6-DoF Inertial Sensor
Adafruit_MPU6050 mpu;
bool mpuAvailable = false;

// =====================================================
// MPU6050 MOUNTING CONFIGURATION & THRESHOLDS
// =====================================================
// Mounting Reference (Default Muzzle/Halter Mounting):
//   X: forward along head/snout
//   Y: lateral across head
//   Z: upward normal to crown/halter
#define IMU_INVERT_PITCH_DEFAULT   false // Default pitch inversion
#define IMU_INVERT_ROLL_DEFAULT    false // Default roll inversion
#define IMU_INVERT_YAW_DEFAULT     false // Default yaw/turn inversion

// Calibration Parameters
#define IMU_CAL_SAMPLES            1000  // Required stationary samples for gyro/accel bias
#define REF_CAL_SAMPLES            50    // Samples for neutral muzzle reference capture
#define CALIB_POLL_INTERVAL        5000  // Poll Firebase calibration_command every 5s
#define GRAVITY_EARTH              9.80665f

// Orientation Thresholds with Hysteresis (relative to calibrated neutral reference)
#define THRESHOLD_HEAD_PITCH_UP      15.0f // Trigger Head Up (> +15°)
#define THRESHOLD_HEAD_PITCH_UP_REL  10.0f // Release back to Head Level (< +10°)
#define THRESHOLD_HEAD_PITCH_DOWN   -15.0f // Trigger Head Down (< -15°)
#define THRESHOLD_HEAD_PITCH_DN_REL -10.0f // Release back to Head Level (> -10°)

#define THRESHOLD_SIDE_ROLL_RIGHT    15.0f // Trigger Tilted Right (> +15°)
#define THRESHOLD_SIDE_ROLL_R_REL    10.0f // Release back to Level (< +10°)
#define THRESHOLD_SIDE_ROLL_LEFT    -15.0f // Trigger Tilted Left (< -15°)
#define THRESHOLD_SIDE_ROLL_L_REL   -10.0f // Release back to Level (> -10°)

#define THRESHOLD_GYRO_TURN_RATE     0.20f // Trigger Turning Left/Right (rad/s)
#define THRESHOLD_GYRO_TURN_REL      0.10f // Release back to Facing Forward (rad/s)

#define THRESHOLD_MOTION_ACCEL_DEV   1.8f  // Trigger Moving: |accelMag - 9.81| m/s²
#define THRESHOLD_MOTION_ACC_REL     1.0f  // Release back to Stationary
#define THRESHOLD_MOTION_GYRO_RATE   0.25f // Trigger Moving: total gyro rate (rad/s)
#define THRESHOLD_MOTION_GYRO_REL    0.12f // Release back to Stationary

// NVS Persistent Calibration State (Preferences)
Preferences imuPrefs;
bool imuCalibrated = false;
bool refCalibrated = false;

float gyroBiasX = 0.0f, gyroBiasY = 0.0f, gyroBiasZ = 0.0f;
float accBiasX  = 0.0f, accBiasY  = 0.0f, accBiasZ  = 0.0f;
float accScale  = 1.0f;

float refPitchDeg = 0.0f;
float refRollDeg  = 0.0f;

bool invertPitch = IMU_INVERT_PITCH_DEFAULT;
bool invertRoll  = IMU_INVERT_ROLL_DEFAULT;
bool invertYaw   = IMU_INVERT_YAW_DEFAULT;

String lastCalMessage = "Not Calibrated";
unsigned long lastProcessedCmdId = 0;
unsigned long lastCalibPoll = 0;
bool bootCalStatusPublished = false;

// Hysteresis-stabilized orientation states
String cowHeadState = "Head Level";
String cowSideState = "Level";
String cowTurnState = "Facing Forward";
String cowMoveState = "Stationary";

// =====================================================
// ESP32 WEB SERVER, CAPTIVE PORTAL DNS & WIFI NVS
// =====================================================
DNSServer dnsServer;
WebServer localServer(80);
bool webServerStarted = false;
bool apStarted = false;
bool mdnsStarted = false;

Preferences wifiPrefs;
String savedWifiSsid = "";
String savedWifiPass = "";

// =====================================================
// GLOBAL SENSOR TELEMETRY STATE
// =====================================================
float temperature = NAN;
float humidity = NAN;

int mq4ADC = 0;
int mq4MilliVolts = 0;
float mq4Voltage = 0.0;
float mq4PPM = 0.0;
int mq4DO = 1;

float ax = 0.0, ay = 0.0, az = 0.0;
float gx = 0.0, gy = 0.0, gz = 0.0;

// Orientation angles via Complementary Filter (degrees)
float rollDeg = 0.0;
float pitchDeg = 0.0;
float yawDeg = 0.0;
unsigned long lastImuSampleTime = 0;
bool imuFilterInit = false;

float batteryVoltage = 0.0;
float batteryPercent = 0.0;

unsigned long lastDHT = 0;
unsigned long lastMQ4 = 0;
unsigned long lastImuFilter = 0;
unsigned long lastBattery = 0;
unsigned long lastPush = 0;

// Forward declaration
bool pushHistoryOnly(const String &json);

// =====================================================
// FIREBASE REST URL GENERATOR
// =====================================================
String firebaseUrl(const String &path)
{
  String url = "https://" + String(FIREBASE_HOST) + path + ".json";
  if (strlen(FIREBASE_AUTH) > 0)
  {
    url += "?auth=" + String(FIREBASE_AUTH);
  }
  return url;
}

// =====================================================
// MQ-4 METHANE PPM CALCULATION
// =====================================================
float calculateMQ4PPM(float voltage)
{
  if (voltage <= 0.01f || voltage >= 3.3f)
  {
    return 0.0f;
  }

  // Sensor resistance (kOhm)
  float RS = ((3.3f - voltage) / voltage) * MQ4_RL;
  if (RS <= 0.0f) return 0.0f;

  // Rs / Ro ratio
  float ratio = RS / MQ4_RO;
  if (ratio <= 0.0f) return 0.0f;

  // MQ-4 Methane characteristic curve: ppm = 10 ^ ((log10(ratio) - 2.0) / -0.9)
  float ppm = pow(10.0f, (log10(ratio) - 2.0f) / -0.9f);
  if (ppm < 0.0f) ppm = 0.0f;
  if (ppm > 10000.0f) ppm = 10000.0f;

  return ppm;
}

// =====================================================
// BATTERY MONITORING (3S Li-ion pack)
// =====================================================
float singleCellPercent(float cellVoltage)
{
  static const float V[] = {4.20f, 4.10f, 4.00f, 3.90f, 3.80f, 3.70f, 3.60f, 3.50f, 3.40f, 3.30f, 3.20f};
  static const float P[] = {100.0f, 95.0f, 85.0f, 75.0f, 62.0f, 50.0f, 35.0f, 20.0f, 12.0f, 5.0f, 0.0f};
  const int n = 11;

  if (cellVoltage >= V[0]) return 100.0f;
  if (cellVoltage <= V[n - 1]) return 0.0f;

  for (int i = 0; i < n - 1; i++)
  {
    if (cellVoltage <= V[i] && cellVoltage >= V[i + 1])
    {
      float span = V[i] - V[i + 1];
      float frac = (cellVoltage - V[i + 1]) / span;
      return P[i + 1] + frac * (P[i] - P[i + 1]);
    }
  }
  return 0.0f;
}

void readBattery()
{
  long totalmV = 0;
  for (int i = 0; i < 20; i++)
  {
    totalmV += analogReadMilliVolts(BATTERY_ADC_PIN);
    delay(2);
  }
  float vAdc = (totalmV / 20.0f) / 1000.0f;
  batteryVoltage = vAdc * (BATTERY_DIVIDER_R1_KOHM + BATTERY_DIVIDER_R2_KOHM) / BATTERY_DIVIDER_R2_KOHM;
  batteryVoltage *= BATTERY_CAL_FACTOR;

  float cellVoltage = batteryVoltage / 3.0f;
  batteryPercent = constrain(singleCellPercent(cellVoltage), 0.0f, 100.0f);
}

// =====================================================
// READ DHT11
// =====================================================
void readDHT()
{
  float t = dht.readTemperature();
  float h = dht.readHumidity();

  if (!isnan(t)) temperature = t;
  if (!isnan(h)) humidity = h;
}

// =====================================================
// READ MQ-4 SENSOR
// =====================================================
void readMQ4()
{
  long totalADC = 0;
  long totalmV = 0;

  for (int i = 0; i < 20; i++)
  {
    totalADC += analogRead(MQ4_AO);
    totalmV += analogReadMilliVolts(MQ4_AO);
    delay(2);
  }

  mq4ADC = totalADC / 20;
  mq4MilliVolts = totalmV / 20;
  mq4Voltage = mq4MilliVolts / 1000.0f;
  mq4PPM = calculateMQ4PPM(mq4Voltage);
  mq4DO = digitalRead(MQ4_DO);
}

// =====================================================
// NVS CALIBRATION PERSISTENCE (ESP32 Preferences)
// =====================================================
void loadCalibrationFromNVS()
{
  imuPrefs.begin("cattle_imu", false);
  imuCalibrated = imuPrefs.getBool("imu_cal", false);
  refCalibrated = imuPrefs.getBool("ref_cal", false);

  gyroBiasX = imuPrefs.getFloat("gx_bias", 0.0f);
  gyroBiasY = imuPrefs.getFloat("gy_bias", 0.0f);
  gyroBiasZ = imuPrefs.getFloat("gz_bias", 0.0f);

  accBiasX  = imuPrefs.getFloat("ax_bias", 0.0f);
  accBiasY  = imuPrefs.getFloat("ay_bias", 0.0f);
  accBiasZ  = imuPrefs.getFloat("az_bias", 0.0f);
  accScale  = imuPrefs.getFloat("acc_scale", 1.0f);

  refPitchDeg = imuPrefs.getFloat("ref_pitch", 0.0f);
  refRollDeg  = imuPrefs.getFloat("ref_roll", 0.0f);

  invertPitch = imuPrefs.getBool("inv_pitch", IMU_INVERT_PITCH_DEFAULT);
  invertRoll  = imuPrefs.getBool("inv_roll", IMU_INVERT_ROLL_DEFAULT);
  invertYaw   = imuPrefs.getBool("inv_yaw", IMU_INVERT_YAW_DEFAULT);

  lastCalMessage = imuPrefs.getString("last_msg", imuCalibrated ? "Loaded saved calibration from NVS" : "Not Calibrated");
  lastProcessedCmdId = imuPrefs.getULong("last_cmd", 0);
  imuPrefs.end();

  // Safety guard against corrupted NaN floats
  if (isnan(gyroBiasX) || isnan(gyroBiasY) || isnan(gyroBiasZ) ||
      isnan(accBiasX)  || isnan(accBiasY)  || isnan(accBiasZ)  ||
      isnan(accScale)  || accScale < 0.5f  || accScale > 1.5f)
  {
    gyroBiasX = gyroBiasY = gyroBiasZ = 0.0f;
    accBiasX  = accBiasY  = accBiasZ  = 0.0f;
    accScale  = 1.0f;
    imuCalibrated = false;
  }
  if (isnan(refPitchDeg) || isnan(refRollDeg))
  {
    refPitchDeg = 0.0f;
    refRollDeg = 0.0f;
    refCalibrated = false;
  }

  Serial.println("--- NVS Calibration Loaded ---");
  Serial.printf("IMU Calibrated: %s | Ref Calibrated: %s\n", imuCalibrated ? "YES" : "NO", refCalibrated ? "YES" : "NO");
  Serial.printf("Gyro Bias (rad/s): X=%.4f, Y=%.4f, Z=%.4f\n", gyroBiasX, gyroBiasY, gyroBiasZ);
  Serial.printf("Accel Bias (m/s^2): X=%.3f, Y=%.3f, Z=%.3f (Scale=%.4f)\n", accBiasX, accBiasY, accBiasZ, accScale);
  Serial.printf("Neutral Reference (deg): Pitch=%.2f, Roll=%.2f\n", refPitchDeg, refRollDeg);
}

void saveCalibrationToNVS()
{
  imuPrefs.begin("cattle_imu", false);
  imuPrefs.putBool("imu_cal", imuCalibrated);
  imuPrefs.putBool("ref_cal", refCalibrated);

  imuPrefs.putFloat("gx_bias", gyroBiasX);
  imuPrefs.putFloat("gy_bias", gyroBiasY);
  imuPrefs.putFloat("gz_bias", gyroBiasZ);

  imuPrefs.putFloat("ax_bias", accBiasX);
  imuPrefs.putFloat("ay_bias", accBiasY);
  imuPrefs.putFloat("az_bias", accBiasZ);
  imuPrefs.putFloat("acc_scale", accScale);

  imuPrefs.putFloat("ref_pitch", refPitchDeg);
  imuPrefs.putFloat("ref_roll", refRollDeg);

  imuPrefs.putBool("inv_pitch", invertPitch);
  imuPrefs.putBool("inv_roll", invertRoll);
  imuPrefs.putBool("inv_yaw", invertYaw);

  imuPrefs.putString("last_msg", lastCalMessage);
  imuPrefs.putULong("last_cmd", lastProcessedCmdId);
  imuPrefs.end();

  Serial.println("Calibration values saved to ESP32 NVS Preferences.");
}

// =====================================================
// IMU SAMPLING & SENSOR FUSION (Complementary Filter)
// =====================================================
void updateImuFilter()
{
  if (!mpuAvailable) return;

  sensors_event_t a, g, temp;
  mpu.getEvent(&a, &g, &temp);

  // Apply calibrated accelerometer bias & scale (gravity vector ~9.81 m/s² preserved)
  ax = (a.acceleration.x - accBiasX) * accScale;
  ay = (a.acceleration.y - accBiasY) * accScale;
  az = (a.acceleration.z - accBiasZ) * accScale;

  // Subtract calibrated stationary gyroscope biases (stationary readings -> ~0 rad/s)
  gx = g.gyro.x - gyroBiasX;
  gy = g.gyro.y - gyroBiasY;
  gz = g.gyro.z - gyroBiasZ;

  unsigned long now = millis();
  float dt = (lastImuSampleTime > 0) ? (now - lastImuSampleTime) / 1000.0f : 0.05f;
  if (dt <= 0.0f || dt > 1.0f) dt = 0.05f;
  lastImuSampleTime = now;

  // Accelerometer tilt calculation relative to Earth's gravity vector (degrees)
  float rollAcc = atan2(ay, az) * 180.0f / PI;
  float pitchAcc = atan2(-ax, sqrt(ay * ay + az * az)) * 180.0f / PI;

  if (!imuFilterInit)
  {
    rollDeg = rollAcc;
    pitchDeg = pitchAcc;
    yawDeg = 0.0f;
    imuFilterInit = true;
  }
  else
  {
    const float alpha = 0.95f;
    rollDeg = alpha * (rollDeg + (gx * 180.0f / PI) * dt) + (1.0f - alpha) * rollAcc;
    pitchDeg = alpha * (pitchDeg + (gy * 180.0f / PI) * dt) + (1.0f - alpha) * pitchAcc;
    yawDeg += (gz * 180.0f / PI) * dt;

    if (yawDeg > 180.0f) yawDeg -= 360.0f;
    else if (yawDeg < -180.0f) yawDeg += 360.0f;
  }
}

// =====================================================
// STAGE 1: STATIONARY GYROSCOPE & ACCELEROMETER CALIBRATION
// =====================================================
// - Collects 1,000 samples while sensor is kept stationary.
// - Rejects calibration if movement/vibration/rotation is detected.
// - Computes average gyroscope bias (X, Y, Z).
// - Corrects accelerometer offsets while preserving gravity (~9.81 m/s²).
bool calibrateIMU(String &outMsg)
{
  if (!mpuAvailable)
  {
    outMsg = "Rejected: MPU6050 sensor not detected";
    lastCalMessage = outMsg;
    return false;
  }

  Serial.println("Starting Stage 1 IMU Calibration (1000 samples) - KEEP STATIONARY...");

  double sumAx = 0.0, sumAy = 0.0, sumAz = 0.0;
  double meanGx = 0.0, meanGy = 0.0, meanGz = 0.0, meanMag = 0.0;
  double m2Gx = 0.0, m2Gy = 0.0, m2Gz = 0.0, m2Mag = 0.0;

  float minGx =  1e6f, maxGx = -1e6f;
  float minGy =  1e6f, maxGy = -1e6f;
  float minGz =  1e6f, maxGz = -1e6f;
  float minMag = 1e6f, maxMag = -1e6f;

  for (int i = 1; i <= IMU_CAL_SAMPLES; i++)
  {
    sensors_event_t a, g, temp;
    mpu.getEvent(&a, &g, &temp);

    float rawAx = a.acceleration.x;
    float rawAy = a.acceleration.y;
    float rawAz = a.acceleration.z;
    float rawGx = g.gyro.x;
    float rawGy = g.gyro.y;
    float rawGz = g.gyro.z;

    if (isnan(rawAx) || isnan(rawAy) || isnan(rawAz) ||
        isnan(rawGx) || isnan(rawGy) || isnan(rawGz))
    {
      outMsg = "Rejected: Invalid NaN reading from MPU6050";
      lastCalMessage = outMsg;
      return false;
    }

    float mag = sqrt(rawAx * rawAx + rawAy * rawAy + rawAz * rawAz);

    sumAx += rawAx;
    sumAy += rawAy;
    sumAz += rawAz;

    // Welford online mean & variance for motion detection
    double dGx = rawGx - meanGx; meanGx += dGx / i; m2Gx += dGx * (rawGx - meanGx);
    double dGy = rawGy - meanGy; meanGy += dGy / i; m2Gy += dGy * (rawGy - meanGy);
    double dGz = rawGz - meanGz; meanGz += dGz / i; m2Gz += dGz * (rawGz - meanGz);
    double dMg = mag   - meanMag; meanMag += dMg / i; m2Mag += dMg * (mag - meanMag);

    if (rawGx < minGx) minGx = rawGx; if (rawGx > maxGx) maxGx = rawGx;
    if (rawGy < minGy) minGy = rawGy; if (rawGy > maxGy) maxGy = rawGy;
    if (rawGz < minGz) minGz = rawGz; if (rawGz > maxGz) maxGz = rawGz;
    if (mag   < minMag) minMag = mag; if (mag   > maxMag) maxMag = mag;

    if (i % 50 == 0)
    {
      yield();
      if (apStarted) dnsServer.processNextRequest();
      if (webServerStarted) localServer.handleClient();
    }
    delay(2);
  }

  float rangeGx = maxGx - minGx;
  float rangeGy = maxGy - minGy;
  float rangeGz = maxGz - minGz;
  float rangeMag = maxMag - minMag;

  float stdGx = sqrt(m2Gx / IMU_CAL_SAMPLES);
  float stdGy = sqrt(m2Gy / IMU_CAL_SAMPLES);
  float stdGz = sqrt(m2Gz / IMU_CAL_SAMPLES);
  float stdMag = sqrt(m2Mag / IMU_CAL_SAMPLES);

  // Reject if sensor moved significantly during the 1000-sample capture
  if (rangeGx > 0.25f || rangeGy > 0.25f || rangeGz > 0.25f ||
      stdGx > 0.05f   || stdGy > 0.05f   || stdGz > 0.05f)
  {
    outMsg = "Rejected: Gyroscope moved during calibration (keep wearable stationary)";
    Serial.println(outMsg);
    lastCalMessage = outMsg;
    return false;
  }

  if (rangeMag > 1.5f || stdMag > 0.35f)
  {
    outMsg = "Rejected: Accelerometer vibration/motion detected during calibration";
    Serial.println(outMsg);
    lastCalMessage = outMsg;
    return false;
  }

  if (fabs((float)meanGx) > 0.40f || fabs((float)meanGy) > 0.40f || fabs((float)meanGz) > 0.40f)
  {
    outMsg = "Rejected: Continuous rotation detected during calibration";
    Serial.println(outMsg);
    lastCalMessage = outMsg;
    return false;
  }

  if (meanMag < 2.0 || meanMag > 25.0)
  {
    outMsg = "Rejected: Gravity magnitude out of range";
    Serial.println(outMsg);
    lastCalMessage = outMsg;
    return false;
  }

  // Apply gyroscope biases
  gyroBiasX = (float)meanGx;
  gyroBiasY = (float)meanGy;
  gyroBiasZ = (float)meanGz;

  // Apply accelerometer calibration while preserving gravity (~9.80665 m/s²)
  float meanAx = (float)(sumAx / IMU_CAL_SAMPLES);
  float meanAy = (float)(sumAy / IMU_CAL_SAMPLES);
  float meanAz = (float)(sumAz / IMU_CAL_SAMPLES);
  float fMeanMag = (float)meanMag;

  if (fabs(meanAz) > 0.96f * fMeanMag)
  {
    // Placed flat (Z-axis vertical): remove horizontal bias, preserve +-9.81 m/s² on Z
    accBiasX = meanAx;
    accBiasY = meanAy;
    accBiasZ = meanAz - copysignf(GRAVITY_EARTH, meanAz);
    accScale = 1.0f;
    outMsg = "IMU Calibrated (1000 samples, flat Z gravity preserved)";
  }
  else if (fabs(meanAx) > 0.96f * fMeanMag)
  {
    // X-axis vertical: preserve +-9.81 m/s² on X
    accBiasX = meanAx - copysignf(GRAVITY_EARTH, meanAx);
    accBiasY = meanAy;
    accBiasZ = meanAz;
    accScale = 1.0f;
    outMsg = "IMU Calibrated (1000 samples, X gravity preserved)";
  }
  else if (fabs(meanAy) > 0.96f * fMeanMag)
  {
    // Y-axis vertical: preserve +-9.81 m/s² on Y
    accBiasX = meanAx;
    accBiasY = meanAy - copysignf(GRAVITY_EARTH, meanAy);
    accBiasZ = meanAz;
    accScale = 1.0f;
    outMsg = "IMU Calibrated (1000 samples, Y gravity preserved)";
  }
  else
  {
    // Tilted mounting angle (>16°): preserve gravity direction, normalize magnitude to 9.81 m/s²
    accBiasX = 0.0f;
    accBiasY = 0.0f;
    accBiasZ = 0.0f;
    accScale = constrain(GRAVITY_EARTH / fMeanMag, 0.85f, 1.15f);
    outMsg = "IMU Calibrated (1000 samples, tilted gravity vector preserved)";
  }

  imuCalibrated = true;
  imuFilterInit = false;
  updateImuFilter();

  lastCalMessage = outMsg;
  saveCalibrationToNVS();

  Serial.println(outMsg);
  Serial.printf("Saved Gyro Bias: X=%.4f Y=%.4f Z=%.4f rad/s\n", gyroBiasX, gyroBiasY, gyroBiasZ);
  Serial.printf("Saved Accel Bias: X=%.3f Y=%.3f Z=%.3f m/s^2 (Scale=%.4f)\n", accBiasX, accBiasY, accBiasZ, accScale);
  return true;
}

// =====================================================
// STAGE 2: MUZZLE WEARABLE NEUTRAL REFERENCE CALIBRATION
// =====================================================
// - Mount wearable normally and keep cow head in comfortable neutral posture.
// - Records current orientation as neutral baseline (refPitchDeg, refRollDeg).
// - Persists in NVS across reboots without automatic reset.
bool calibrateNeutralReference(String &outMsg)
{
  if (!mpuAvailable)
  {
    outMsg = "Rejected: MPU6050 sensor not detected";
    lastCalMessage = outMsg;
    return false;
  }

  Serial.println("Starting Stage 2 Neutral Reference Calibration...");

  double sumAx = 0.0, sumAy = 0.0, sumAz = 0.0;
  float minMag = 1e6f, maxMag = -1e6f;
  float maxGyro = 0.0f;

  for (int i = 0; i < REF_CAL_SAMPLES; i++)
  {
    sensors_event_t a, g, temp;
    mpu.getEvent(&a, &g, &temp);

    float cAx = (a.acceleration.x - accBiasX) * accScale;
    float cAy = (a.acceleration.y - accBiasY) * accScale;
    float cAz = (a.acceleration.z - accBiasZ) * accScale;

    float cGx = g.gyro.x - gyroBiasX;
    float cGy = g.gyro.y - gyroBiasY;
    float cGz = g.gyro.z - gyroBiasZ;

    float mag = sqrt(cAx * cAx + cAy * cAy + cAz * cAz);
    float gMag = sqrt(cGx * cGx + cGy * cGy + cGz * cGz);

    if (mag < minMag) minMag = mag;
    if (mag > maxMag) maxMag = mag;
    if (gMag > maxGyro) maxGyro = gMag;

    sumAx += cAx;
    sumAy += cAy;
    sumAz += cAz;
    delay(5);
  }

  if ((maxMag - minMag) > 2.2f || maxGyro > 0.60f)
  {
    outMsg = "Rejected: Head moved too quickly during neutral reference capture";
    Serial.println(outMsg);
    lastCalMessage = outMsg;
    return false;
  }

  float mAx = (float)(sumAx / REF_CAL_SAMPLES);
  float mAy = (float)(sumAy / REF_CAL_SAMPLES);
  float mAz = (float)(sumAz / REF_CAL_SAMPLES);

  float neutralRoll  = atan2(mAy, mAz) * 180.0f / PI;
  float neutralPitch = atan2(-mAx, sqrt(mAy * mAy + mAz * mAz)) * 180.0f / PI;

  refRollDeg  = neutralRoll;
  refPitchDeg = neutralPitch;
  rollDeg     = neutralRoll;
  pitchDeg    = neutralPitch;
  refCalibrated = true;

  cowHeadState = "Head Level";
  cowSideState = "Level";

  outMsg = "Neutral Reference Saved (Pitch=" + String(refPitchDeg, 1) + " deg, Roll=" + String(refRollDeg, 1) + " deg)";
  lastCalMessage = outMsg;
  saveCalibrationToNVS();

  Serial.println(outMsg);
  return true;
}

void resetCalibration(String &outMsg)
{
  imuCalibrated = false;
  refCalibrated = false;
  gyroBiasX = gyroBiasY = gyroBiasZ = 0.0f;
  accBiasX  = accBiasY  = accBiasZ  = 0.0f;
  accScale  = 1.0f;
  refPitchDeg = 0.0f;
  refRollDeg  = 0.0f;
  invertPitch = IMU_INVERT_PITCH_DEFAULT;
  invertRoll  = IMU_INVERT_ROLL_DEFAULT;
  invertYaw   = IMU_INVERT_YAW_DEFAULT;
  imuFilterInit = false;
  outMsg = "Calibration reset to factory defaults (Recalibrate IMU recommended)";
  lastCalMessage = outMsg;
  saveCalibrationToNVS();
  Serial.println(outMsg);
}

// Computes relative angles & updates hysteresis-stabilized cow head orientation labels
void evaluateCowOrientation(float &relPitchOut, float &relRollOut)
{
  if (!mpuAvailable || isnan(ax) || isnan(ay) || isnan(az) || (ax == 0.0f && ay == 0.0f && az == 0.0f))
  {
    relPitchOut = 0.0f;
    relRollOut  = 0.0f;
    cowHeadState = "Unknown";
    cowSideState = "Unknown";
    cowTurnState = "Unknown";
    cowMoveState = "Unknown";
    return;
  }

  float relPitch = (invertPitch ? -1.0f : 1.0f) * (pitchDeg - refPitchDeg);
  float relRoll  = (invertRoll  ? -1.0f : 1.0f) * (rollDeg  - refRollDeg);
  float gzTurn   = (invertYaw   ? -1.0f : 1.0f) * gz;

  relPitchOut = relPitch;
  relRollOut  = relRoll;

  // 1. Head Position with hysteresis
  if (cowHeadState == "Head Down") {
    if (relPitch > THRESHOLD_HEAD_PITCH_DN_REL) cowHeadState = "Head Level";
  } else if (cowHeadState == "Head Up") {
    if (relPitch < THRESHOLD_HEAD_PITCH_UP_REL) cowHeadState = "Head Level";
  } else {
    if (relPitch > THRESHOLD_HEAD_PITCH_UP) cowHeadState = "Head Up";
    else if (relPitch < THRESHOLD_HEAD_PITCH_DOWN) cowHeadState = "Head Down";
    else cowHeadState = "Head Level";
  }

  // 2. Side Tilt with hysteresis
  if (cowSideState == "Tilted Right") {
    if (relRoll < THRESHOLD_SIDE_ROLL_R_REL) cowSideState = "Level";
  } else if (cowSideState == "Tilted Left") {
    if (relRoll > THRESHOLD_SIDE_ROLL_L_REL) cowSideState = "Level";
  } else {
    if (relRoll > THRESHOLD_SIDE_ROLL_RIGHT) cowSideState = "Tilted Right";
    else if (relRoll < THRESHOLD_SIDE_ROLL_LEFT) cowSideState = "Tilted Left";
    else cowSideState = "Level";
  }

  // 3. Head Turning from calibrated Gyroscope Z-rate with hysteresis
  if (cowTurnState == "Turning Left") {
    if (gzTurn < THRESHOLD_GYRO_TURN_REL) cowTurnState = "Facing Forward";
  } else if (cowTurnState == "Turning Right") {
    if (gzTurn > -THRESHOLD_GYRO_TURN_REL) cowTurnState = "Facing Forward";
  } else {
    if (gzTurn > THRESHOLD_GYRO_TURN_RATE) cowTurnState = "Turning Left";
    else if (gzTurn < -THRESHOLD_GYRO_TURN_RATE) cowTurnState = "Turning Right";
    else cowTurnState = "Facing Forward";
  }

  // 4. Movement Status from calibrated Accel & Gyro with hysteresis
  float accelMag = sqrt(ax * ax + ay * ay + az * az);
  float accelDelta = fabs(accelMag - GRAVITY_EARTH);
  float gyroMag = sqrt(gx * gx + gy * gy + gz * gz);

  if (cowMoveState == "Moving") {
    if (accelDelta < THRESHOLD_MOTION_ACC_REL && gyroMag < THRESHOLD_MOTION_GYRO_REL) {
      cowMoveState = "Stationary";
    }
  } else {
    if (accelDelta > THRESHOLD_MOTION_ACCEL_DEV || gyroMag > THRESHOLD_MOTION_GYRO_RATE) {
      cowMoveState = "Moving";
    } else {
      cowMoveState = "Stationary";
    }
  }
}

// =====================================================
// NTP TIME SYNCHRONIZATION
// =====================================================
void trySyncTime()
{
  configTime(0, 0, NTP_SERVER_1, NTP_SERVER_2);
  struct tm timeinfo;
  if (getLocalTime(&timeinfo, 5000))
  {
    timeSynced = true;
    Serial.println("NTP time synchronized successfully.");
  }
  else
  {
    Serial.println("NTP synchronization failed.");
  }
}

unsigned long getTimestampSeconds()
{
  if (timeSynced)
  {
    time_t now;
    time(&now);
    return (unsigned long)now;
  }
  return (unsigned long)(millis() / 1000);
}

// =====================================================
// LITTLEFS OFFLINE BUFFER
// =====================================================
int countBufferedLines()
{
  if (!LittleFS.exists(BUFFER_FILE)) return 0;
  File f = LittleFS.open(BUFFER_FILE, "r");
  if (!f) return 0;

  int count = 0;
  while (f.available())
  {
    String line = f.readStringUntil('\n');
    if (line.length() > 0) count++;
  }
  f.close();
  return count;
}

void trimOldestLines(int numToRemove)
{
  if (numToRemove <= 0 || !LittleFS.exists(BUFFER_FILE)) return;

  File src = LittleFS.open(BUFFER_FILE, "r");
  if (!src) return;

  File tmp = LittleFS.open(BUFFER_TMP_FILE, "w");
  if (!tmp) { src.close(); return; }

  int skipped = 0;
  while (src.available())
  {
    String line = src.readStringUntil('\n');
    if (line.length() == 0) continue;
    if (skipped < numToRemove) { skipped++; continue; }
    tmp.println(line);
  }
  src.close();
  tmp.close();

  LittleFS.remove(BUFFER_FILE);
  LittleFS.rename(BUFFER_TMP_FILE, BUFFER_FILE);
}

void appendToBuffer(const String &json)
{
  int currentLines = countBufferedLines();
  if (currentLines >= MAX_BUFFERED_LINES)
  {
    trimOldestLines(currentLines - MAX_BUFFERED_LINES + 1);
  }

  File f = LittleFS.open(BUFFER_FILE, "a");
  if (!f)
  {
    Serial.println("ERROR opening LittleFS buffer.");
    return;
  }
  f.println(json);
  f.close();
}

String peekOldestLine()
{
  if (!LittleFS.exists(BUFFER_FILE)) return "";
  File f = LittleFS.open(BUFFER_FILE, "r");
  if (!f) return "";

  String line = "";
  if (f.available())
  {
    line = f.readStringUntil('\n');
  }
  f.close();
  return line;
}

// =====================================================
// FIREBASE PUSH (Live Current + History Archive)
// =====================================================
bool pushToFirebase(const String &json)
{
  bool currentOk = false;
  bool historyOk = false;

  // 1. PUT /current
  {
    WiFiClientSecure client;
    client.setInsecure();
    HTTPClient http;

    String currentUrl = firebaseUrl("/devices/" + String(DEVICE_ID) + "/current");
    http.begin(client, currentUrl);
    http.addHeader("Content-Type", "application/json");

    int putCode = http.PUT(json);
    Serial.print("PUT /current -> ");
    Serial.println(putCode);
    currentOk = (putCode == 200);
    http.end();
  }

  // 2. POST /history
  historyOk = pushHistoryOnly(json);

  return (currentOk && historyOk);
}

bool pushHistoryOnly(const String &json)
{
  WiFiClientSecure client;
  client.setInsecure();
  HTTPClient http;

  String historyUrl = firebaseUrl("/devices/" + String(DEVICE_ID) + "/history");
  http.begin(client, historyUrl);
  http.addHeader("Content-Type", "application/json");

  int postCode = http.POST(json);
  Serial.print("POST /history -> ");
  Serial.println(postCode);
  http.end();

  return (postCode == 200);
}

void drainBufferToFirebase()
{
  for (int i = 0; i < DRAIN_PER_LOOP; i++)
  {
    String line = peekOldestLine();
    if (line.length() == 0) break;

    bool ok = pushHistoryOnly(line);
    if (ok)
    {
      trimOldestLines(1);
      Serial.println("Buffered reading synced to Firebase history.");
    }
    else
    {
      break;
    }
  }
}

// =====================================================
// FIREBASE CALIBRATION STATUS & REMOTE COMMAND SYNC
// =====================================================
void publishCalibrationStatusToFirebase()
{
  if (WiFi.status() != WL_CONNECTED) return;

  JsonDocument calDoc;
  calDoc["imu_calibrated"] = imuCalibrated;
  calDoc["ref_calibrated"] = refCalibrated;
  calDoc["status"] = (imuCalibrated && refCalibrated) ? "Calibrated" :
                     (imuCalibrated ? "IMU Calibrated (Ref Needed)" : "Not Calibrated");
  calDoc["gx_bias"] = round(gyroBiasX * 10000.0f) / 10000.0f;
  calDoc["gy_bias"] = round(gyroBiasY * 10000.0f) / 10000.0f;
  calDoc["gz_bias"] = round(gyroBiasZ * 10000.0f) / 10000.0f;
  calDoc["ax_bias"] = round(accBiasX * 1000.0f) / 1000.0f;
  calDoc["ay_bias"] = round(accBiasY * 1000.0f) / 1000.0f;
  calDoc["az_bias"] = round(accBiasZ * 1000.0f) / 1000.0f;
  calDoc["acc_scale"] = round(accScale * 10000.0f) / 10000.0f;
  calDoc["ref_pitch"] = round(refPitchDeg * 10.0f) / 10.0f;
  calDoc["ref_roll"]  = round(refRollDeg * 10.0f) / 10.0f;
  calDoc["invert_pitch"] = invertPitch;
  calDoc["invert_roll"]  = invertRoll;
  calDoc["invert_yaw"]   = invertYaw;
  calDoc["message"] = lastCalMessage;
  calDoc["timestamp"] = getTimestampSeconds();

  String payload;
  serializeJson(calDoc, payload);

  WiFiClientSecure client;
  client.setInsecure();
  HTTPClient http;
  String url = firebaseUrl("/devices/" + String(DEVICE_ID) + "/calibration_status");
  http.begin(client, url);
  http.addHeader("Content-Type", "application/json");
  int code = http.PUT(payload);
  http.end();

  if (code == 200) bootCalStatusPublished = true;
  Serial.printf("PUT /calibration_status -> %d\n", code);
}

void updateFirebaseCommandResult(unsigned long cmdId, const String &action, const String &statusStr, const String &msg)
{
  if (WiFi.status() != WL_CONNECTED) return;

  JsonDocument resDoc;
  resDoc["command_id"] = cmdId;
  resDoc["action"] = action;
  resDoc["status"] = statusStr;
  resDoc["message"] = msg;
  resDoc["timestamp"] = getTimestampSeconds();

  String payload;
  serializeJson(resDoc, payload);

  WiFiClientSecure client;
  client.setInsecure();
  HTTPClient http;
  String url = firebaseUrl("/devices/" + String(DEVICE_ID) + "/calibration_command");
  http.begin(client, url);
  http.addHeader("Content-Type", "application/json");
  http.PUT(payload);
  http.end();
}

void pollFirebaseCalibrationCommand()
{
  if (WiFi.status() != WL_CONNECTED) return;

  WiFiClientSecure client;
  client.setInsecure();
  HTTPClient http;
  String url = firebaseUrl("/devices/" + String(DEVICE_ID) + "/calibration_command");
  http.begin(client, url);
  int code = http.GET();
  if (code != 200)
  {
    http.end();
    return;
  }

  String body = http.getString();
  http.end();

  if (body == "null" || body.length() < 4) return;

  JsonDocument cmdDoc;
  DeserializationError err = deserializeJson(cmdDoc, body);
  if (err) return;

  String status = cmdDoc["status"] | "";
  unsigned long cmdId = cmdDoc["command_id"] | 0UL;
  String action = cmdDoc["action"] | "";

  if (status != "pending" || cmdId == 0 || cmdId == lastProcessedCmdId) return;

  lastProcessedCmdId = cmdId;
  String resultMsg;
  bool ok = false;

  if (action == "calibrate_imu")
  {
    ok = calibrateIMU(resultMsg);
  }
  else if (action == "calibrate_reference")
  {
    ok = calibrateNeutralReference(resultMsg);
  }
  else if (action == "reset_calibration")
  {
    resetCalibration(resultMsg);
    ok = true;
  }
  else if (action == "set_axes")
  {
    if (cmdDoc["invert_pitch"].is<bool>()) invertPitch = cmdDoc["invert_pitch"].as<bool>();
    if (cmdDoc["invert_roll"].is<bool>())  invertRoll  = cmdDoc["invert_roll"].as<bool>();
    if (cmdDoc["invert_yaw"].is<bool>())   invertYaw   = cmdDoc["invert_yaw"].as<bool>();
    resultMsg = "Axis mounting polarity updated in NVS";
    lastCalMessage = resultMsg;
    saveCalibrationToNVS();
    ok = true;
  }
  else
  {
    resultMsg = "Unknown calibration command: " + action;
  }

  updateFirebaseCommandResult(cmdId, action, ok ? "completed" : "rejected", resultMsg);
  publishCalibrationStatusToFirebase();
}

// =====================================================
// ESP32 WEB SERVER HANDLERS (Always-On AP + Hotspot STA)
// =====================================================
void loadWiFiFromNVS()
{
  wifiPrefs.begin("cattle_wifi", false);
  savedWifiSsid = wifiPrefs.getString("ssid", "");
  savedWifiPass = wifiPrefs.getString("pass", "");
  wifiPrefs.end();

  // Backward compatibility: if NVS custom namespace is empty, check ESP32 WiFi SDK stored SSID
  if (savedWifiSsid.length() == 0 && WiFi.SSID().length() > 0)
  {
    savedWifiSsid = WiFi.SSID();
    savedWifiPass = WiFi.psk();
    if (savedWifiSsid.length() > 0)
    {
      wifiPrefs.begin("cattle_wifi", false);
      wifiPrefs.putString("ssid", savedWifiSsid);
      wifiPrefs.putString("pass", savedWifiPass);
      wifiPrefs.end();
    }
  }
}

void saveWiFiToNVS(const String &ssid, const String &pass)
{
  savedWifiSsid = ssid;
  savedWifiPass = pass;
  wifiPrefs.begin("cattle_wifi", false);
  wifiPrefs.putString("ssid", ssid);
  wifiPrefs.putString("pass", pass);
  wifiPrefs.end();
}

void clearWiFiNVS()
{
  savedWifiSsid = "";
  savedWifiPass = "";
  wifiPrefs.begin("cattle_wifi", false);
  wifiPrefs.clear();
  wifiPrefs.end();
  WiFi.disconnect(false, true);
}

void handleApiTelemetry()
{
  float relP = 0.0f, relR = 0.0f;
  evaluateCowOrientation(relP, relR);
  float aMag = sqrt(ax * ax + ay * ay + az * az);

  JsonDocument j;
  j["device_id"] = DEVICE_ID;
  j["wifi_connected"] = (WiFi.status() == WL_CONNECTED);
  j["wifi_ssid"] = (WiFi.status() == WL_CONNECTED) ? WiFi.SSID() : savedWifiSsid;
  j["sta_ip"] = (WiFi.status() == WL_CONNECTED) ? WiFi.localIP().toString() : "Offline";
  j["ap_ip"] = WiFi.softAPIP().toString();
  j["rssi"] = (WiFi.status() == WL_CONNECTED) ? WiFi.RSSI() : 0;
  j["time_synced"] = timeSynced;

  j["methane_ppm"] = round(mq4PPM * 10.0f) / 10.0f;
  j["mq4_voltage"] = round(mq4Voltage * 100.0f) / 100.0f;
  j["mq4_adc"] = mq4ADC;
  j["temperature"] = isnan(temperature) ? 0.0f : round(temperature * 10.0f) / 10.0f;
  j["temp_valid"] = !isnan(temperature);
  j["humidity"] = isnan(humidity) ? 0.0f : round(humidity * 10.0f) / 10.0f;
  j["hum_valid"] = !isnan(humidity);

  j["imu_calibrated"] = imuCalibrated;
  j["ref_calibrated"] = refCalibrated;
  j["cal_status"] = (imuCalibrated && refCalibrated) ? "Calibrated" :
                    (imuCalibrated ? "IMU Calibrated (Ref Pending)" : "Not Calibrated");
  j["head_position"] = cowHeadState;
  j["side_tilt"] = cowSideState;
  j["head_turning"] = cowTurnState;
  j["movement"] = cowMoveState;
  j["rel_pitch"] = round(relP * 10.0f) / 10.0f;
  j["rel_roll"] = round(relR * 10.0f) / 10.0f;
  j["gravity_mag"] = round(aMag * 100.0f) / 100.0f;
  j["ref_pitch"] = round(refPitchDeg * 10.0f) / 10.0f;
  j["ref_roll"] = round(refRollDeg * 10.0f) / 10.0f;

  j["battery_v"] = round(batteryVoltage * 100.0f) / 100.0f;
  j["battery_pct"] = round(batteryPercent);
  j["buffered_count"] = countBufferedLines();

  String out;
  serializeJson(j, out);
  localServer.send(200, "application/json", out);
}

void handleScanWiFi()
{
  int n = WiFi.scanNetworks();
  JsonDocument doc;
  JsonArray arr = doc.to<JsonArray>();
  for (int i = 0; i < n && i < 15; i++)
  {
    JsonObject net = arr.add<JsonObject>();
    net["ssid"] = WiFi.SSID(i);
    net["rssi"] = WiFi.RSSI(i);
    net["open"] = (WiFi.encryptionType(i) == WIFI_AUTH_OPEN);
  }
  WiFi.scanDelete();
  String out;
  serializeJson(doc, out);
  localServer.send(200, "application/json", out);
}

void handleSaveWiFi()
{
  String ssid = localServer.arg("ssid");
  String pass = localServer.arg("pass");
  ssid.trim();

  if (ssid.length() == 0)
  {
    localServer.send(400, "text/html", "<html><body style='background:#0d1117;color:#fff;font-family:sans-serif;text-align:center;padding:40px;'><h2>SSID cannot be empty</h2><a href='/' style='color:#58a6ff;'>Back</a></body></html>");
    return;
  }

  saveWiFiToNVS(ssid, pass);

  String msg = "<!DOCTYPE html><html><head><meta charset='utf-8'><meta name='viewport' content='width=device-width,initial-scale=1'><title>Connecting WiFi</title></head>";
  msg += "<body style='font-family:sans-serif;background:#0d1117;color:#c9d1d9;text-align:center;padding:30px;'>";
  msg += "<div style='max-width:420px;margin:auto;background:#161b22;border:1px solid #30363d;border-radius:10px;padding:20px;'>";
  msg += "<h2 style='color:#3fb950;'>WiFi Credentials Saved</h2>";
  msg += "<p>ESP32 is connecting to <b>" + ssid + "</b>...</p>";
  msg += "<p style='font-size:12px;color:#8b949e;'>Once connected, you can access this page via your hotspot at <b>http://cattle-monitor.local</b> or continue using <b>http://192.168.4.1</b>.</p>";
  msg += "<a href='/' style='display:inline-block;margin-top:12px;padding:10px 18px;background:#238636;color:#fff;text-decoration:none;border-radius:6px;font-weight:bold;'>Back to Live Monitor</a>";
  msg += "</div></body></html>";
  localServer.send(200, "text/html", msg);

  delay(200);
  WiFi.disconnect(false, false);
  WiFi.begin(savedWifiSsid.c_str(), savedWifiPass.c_str());
}

void handleLocalRoot()
{
  float relP = 0.0f, relR = 0.0f;
  evaluateCowOrientation(relP, relR);
  String calStatusStr = (imuCalibrated && refCalibrated) ? "Calibrated" :
                        (imuCalibrated ? "IMU Calibrated (Ref Pending)" : "Not Calibrated");
  float aMag = sqrt(ax * ax + ay * ay + az * az);
  bool staOk = (WiFi.status() == WL_CONNECTED);

  String html = "<!DOCTYPE html><html><head><meta charset='utf-8'>";
  html += "<meta name='viewport' content='width=device-width,initial-scale=1'>";
  html += "<title>Cattle Monitor - " + String(DEVICE_ID) + "</title><style>";
  html += "body{font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,sans-serif;background:#0d1117;color:#c9d1d9;padding:14px;margin:0;}";
  html += ".card{background:#161b22;border:1px solid #30363d;border-radius:10px;padding:16px;margin:10px auto;max-width:440px;box-shadow:0 8px 24px rgba(0,0,0,0.45);}";
  html += "h2{color:#3fb950;margin:0 0 4px 0;font-size:20px;text-align:center;}";
  html += "h3{color:#e6edf3;margin:0 0 10px 0;font-size:15px;}";
  html += ".subtitle{color:#8b949e;font-size:12px;text-align:center;margin-bottom:14px;}";
  html += ".row{display:flex;justify-content:space-between;align-items:center;padding:8px 0;border-bottom:1px solid #21262d;font-size:13px;}";
  html += ".val{font-weight:700;color:#58a6ff;}";
  html += ".pill{padding:3px 9px;border-radius:12px;font-size:11px;font-weight:bold;background:rgba(46,160,67,0.2);color:#3fb950;}";
  html += ".pill-warn{background:rgba(210,153,34,0.2);color:#f1b636;}";
  html += ".btn{display:block;width:100%;padding:11px;margin-top:10px;background:#238636;color:#fff;text-align:center;text-decoration:none;border-radius:6px;font-weight:700;font-size:13px;box-sizing:border-box;border:none;cursor:pointer;}";
  html += ".btn-blue{background:#1f6feb;} .btn-purple{background:#8957e5;} .btn-gray{background:#30363d;} .btn-danger{background:#da3633;}";
  html += "input{width:100%;padding:9px;margin:6px 0 10px;background:#0d1117;border:1px solid #30363d;color:#fff;border-radius:6px;box-sizing:border-box;font-size:13px;}";
  html += ".net-item{padding:7px 9px;background:#0d1117;border:1px solid #30363d;border-radius:5px;margin-bottom:5px;cursor:pointer;display:flex;justify-content:space-between;font-size:12px;}";
  html += "</style></head><body>";

  html += "<div class='card'>";
  html += "<h2>🐄 ESP32 Cattle Monitor</h2>";
  html += "<div class='subtitle'>Device: " + String(DEVICE_ID) + " &bull; Standalone AP &amp; Live WebServer</div>";
  html += "<div class='row'><span>Cloud WiFi</span><span id='v_wifi' class='pill " + String(staOk ? "" : "pill-warn") + "'>" + String(staOk ? "ONLINE (" + WiFi.SSID() + ")" : "OFFLINE (AP MODE)") + "</span></div>";
  html += "<div class='row'><span>Hotspot IP / mDNS</span><span id='v_ip' class='val'>" + (staOk ? WiFi.localIP().toString() + " (cattle-monitor.local)" : "Offline") + "</span></div>";
  html += "<div class='row'><span>ESP32 Direct AP</span><span class='val'>" + String(AP_SSID) + " (" + WiFi.softAPIP().toString() + ")</span></div>";
  html += "<div class='row'><span>Methane</span><span id='v_ppm' class='val' style='color:#f1b636;font-size:15px;'>" + String(mq4PPM, 1) + " ppm</span></div>";
  html += "<div class='row'><span>Temperature</span><span id='v_temp' class='val'>" + (isnan(temperature) ? "--" : String(temperature, 1) + " °C") + "</span></div>";
  html += "<div class='row'><span>Humidity</span><span id='v_hum' class='val'>" + (isnan(humidity) ? "--" : String(humidity, 1) + " %") + "</span></div>";
  html += "<div class='row'><span>Calibration Status</span><span id='v_cal' class='pill " + String((imuCalibrated && refCalibrated) ? "" : "pill-warn") + "'>" + calStatusStr + "</span></div>";
  html += "<div class='row'><span>Head Position</span><span id='v_head' class='val'>" + cowHeadState + " (" + String(relP, 1) + "°)</span></div>";
  html += "<div class='row'><span>Side Tilt</span><span id='v_side' class='val'>" + cowSideState + " (" + String(relR, 1) + "°)</span></div>";
  html += "<div class='row'><span>Head Turning</span><span id='v_turn' class='val'>" + cowTurnState + "</span></div>";
  html += "<div class='row'><span>Movement</span><span id='v_move' class='val'>" + cowMoveState + "</span></div>";
  html += "<div class='row'><span>Gravity Magnitude</span><span id='v_grav' class='val'>" + String(aMag, 2) + " m/s²</span></div>";
  html += "<div class='row'><span>Battery</span><span id='v_bat' class='val'>" + String(batteryVoltage, 2) + " V (" + String(batteryPercent, 0) + "%)</span></div>";
  html += "<div class='row'><span>Offline Buffer</span><span id='v_buf' class='val'>" + String(countBufferedLines()) + " queued</span></div>";
  html += "</div>";

  html += "<div class='card'>";
  html += "<h3>🎯 IMU &amp; Muzzle Calibration</h3>";
  html += "<div style='font-size:11px;color:#8b949e;margin-bottom:4px;'>1. Keep wearable completely stationary on flat surface (1,000 samples):</div>";
  html += "<a href='/calibrate-imu' class='btn btn-blue'>Calibrate IMU</a>";
  html += "<div style='font-size:11px;color:#8b949e;margin:10px 0 4px;'>2. Mount on muzzle with head in neutral position:</div>";
  html += "<a href='/calibrate-ref' class='btn btn-purple'>Set Neutral Reference</a>";
  html += "<a href='/reset-calibration' class='btn btn-gray' onclick='return confirm(\"Reset saved IMU & reference calibration?\");'>Reset Calibration</a>";
  html += "</div>";

  html += "<div class='card'>";
  html += "<h3>📶 Connect to WiFi / Personal Hotspot</h3>";
  html += "<button type='button' class='btn btn-gray' style='margin-top:0;margin-bottom:10px;' onclick='scanWifi()'>🔍 Scan Available WiFi Networks</button>";
  html += "<div id='wifiList'></div>";
  html += "<form method='POST' action='/save-wifi'>";
  html += "<label style='font-size:12px;color:#8b949e;'>WiFi / Hotspot Name (SSID):</label>";
  html += "<input id='ssidInput' name='ssid' type='text' value='" + savedWifiSsid + "' placeholder='Enter phone hotspot SSID' required>";
  html += "<label style='font-size:12px;color:#8b949e;'>Password (leave empty if open):</label>";
  html += "<input name='pass' type='password' placeholder='Enter hotspot password'>";
  html += "<button type='submit' class='btn'>Save &amp; Connect WiFi</button>";
  html += "</form>";
  html += "<a href='https://cattle-moniter.web.app' class='btn btn-blue' target='_blank'>Open Cloud Dashboard</a>";
  html += "<a href='/reset-wifi' class='btn btn-danger' onclick='return confirm(\"Clear saved WiFi credentials?\");'>Clear Saved WiFi</a>";
  html += "</div>";

  html += "<script>";
  html += "async function refreshData(){try{const r=await fetch('/api/telemetry');const d=await r.json();";
  html += "document.getElementById('v_wifi').textContent=d.wifi_connected?'ONLINE ('+d.wifi_ssid+')':'OFFLINE (AP MODE)';";
  html += "document.getElementById('v_wifi').className='pill '+(d.wifi_connected?'':'pill-warn');";
  html += "document.getElementById('v_ip').textContent=d.wifi_connected?(d.sta_ip+' (cattle-monitor.local)'):'Offline';";
  html += "document.getElementById('v_ppm').textContent=d.methane_ppm.toFixed(1)+' ppm';";
  html += "document.getElementById('v_temp').textContent=d.temp_valid?(d.temperature.toFixed(1)+' °C'):'--';";
  html += "document.getElementById('v_hum').textContent=d.hum_valid?(d.humidity.toFixed(1)+' %'):'--';";
  html += "document.getElementById('v_cal').textContent=d.cal_status;";
  html += "document.getElementById('v_cal').className='pill '+((d.imu_calibrated&&d.ref_calibrated)?'':'pill-warn');";
  html += "document.getElementById('v_head').textContent=d.head_position+' ('+d.rel_pitch.toFixed(1)+'°)';";
  html += "document.getElementById('v_side').textContent=d.side_tilt+' ('+d.rel_roll.toFixed(1)+'°)';";
  html += "document.getElementById('v_turn').textContent=d.head_turning;";
  html += "document.getElementById('v_move').textContent=d.movement;";
  html += "document.getElementById('v_grav').textContent=d.gravity_mag.toFixed(2)+' m/s²';";
  html += "document.getElementById('v_bat').textContent=d.battery_v.toFixed(2)+' V ('+Math.round(d.battery_pct)+'%)';";
  html += "document.getElementById('v_buf').textContent=d.buffered_count+' queued';";
  html += "}catch(e){}} setInterval(refreshData,2000);";
  html += "async function scanWifi(){const l=document.getElementById('wifiList');l.innerHTML='<div style=\"font-size:12px;color:#8b949e;margin-bottom:8px;\">Scanning...</div>';";
  html += "try{const r=await fetch('/scan-wifi');const arr=await r.json();l.innerHTML='';";
  html += "arr.forEach(n=>{const d=document.createElement('div');d.className='net-item';d.innerHTML='<span>'+n.ssid+'</span><span>'+n.rssi+' dBm</span>';";
  html += "d.onclick=()=>{document.getElementById('ssidInput').value=n.ssid;};l.appendChild(d);});";
  html += "}catch(e){l.innerHTML='Scan failed';}}";
  html += "</script></body></html>";

  localServer.send(200, "text/html", html);
}

void handleCaptiveRedirect()
{
  String host = localServer.hostHeader();
  String apIp = WiFi.softAPIP().toString();
  String staIp = (WiFi.status() == WL_CONNECTED) ? WiFi.localIP().toString() : "";

  if (host != apIp && host != staIp && !host.equalsIgnoreCase("cattle-monitor.local"))
  {
    localServer.sendHeader("Location", String("http://") + apIp + "/", true);
    localServer.send(302, "text/plain", "");
    return;
  }
  handleLocalRoot();
}

void sendCalibResponsePage(const String &title, const String &msg, bool success)
{
  String h = "<!DOCTYPE html><html><head><meta charset='utf-8'><meta name='viewport' content='width=device-width,initial-scale=1'><title>" + title + "</title></head>";
  h += "<body style='font-family:sans-serif;background:#0d1117;color:#c9d1d9;text-align:center;padding:30px;'>";
  h += "<div style='max-width:420px;margin:auto;background:#161b22;border:1px solid #30363d;border-radius:10px;padding:20px;'>";
  h += "<h2 style='color:" + String(success ? "#3fb950" : "#f85149") + ";'>" + title + "</h2>";
  h += "<p>" + msg + "</p>";
  h += "<p style='font-size:12px;color:#8b949e;'>Gyro Bias: X=" + String(gyroBiasX, 4) + ", Y=" + String(gyroBiasY, 4) + ", Z=" + String(gyroBiasZ, 4) + " rad/s</p>";
  h += "<p style='font-size:12px;color:#8b949e;'>Accel Bias: X=" + String(accBiasX, 3) + ", Y=" + String(accBiasY, 3) + ", Z=" + String(accBiasZ, 3) + " m/s&sup2; (Scale=" + String(accScale, 4) + ")</p>";
  h += "<p style='font-size:12px;color:#8b949e;'>Neutral Ref: Pitch=" + String(refPitchDeg, 1) + "&deg;, Roll=" + String(refRollDeg, 1) + "&deg;</p>";
  h += "<a href='/' style='display:inline-block;margin-top:12px;padding:10px 18px;background:#238636;color:#fff;text-decoration:none;border-radius:6px;font-weight:bold;'>Back to Monitor</a>";
  h += "</div></body></html>";
  localServer.send(200, "text/html", h);
}

void handleCalibrateImu()
{
  String msg;
  bool ok = calibrateIMU(msg);
  publishCalibrationStatusToFirebase();
  sendCalibResponsePage(ok ? "IMU Calibration Complete" : "IMU Calibration Rejected", msg, ok);
}

void handleCalibrateRef()
{
  String msg;
  bool ok = calibrateNeutralReference(msg);
  publishCalibrationStatusToFirebase();
  sendCalibResponsePage(ok ? "Neutral Reference Saved" : "Reference Calibration Rejected", msg, ok);
}

void handleResetCalibration()
{
  String msg;
  resetCalibration(msg);
  publishCalibrationStatusToFirebase();
  sendCalibResponsePage("Calibration Reset", msg, true);
}

void handleResetWiFi()
{
  clearWiFiNVS();
  String msg = "<!DOCTYPE html><html><head><meta charset='utf-8'><meta name='viewport' content='width=device-width,initial-scale=1'><title>WiFi Cleared</title></head>";
  msg += "<body style='font-family:sans-serif;background:#0d1117;color:#c9d1d9;text-align:center;padding:40px;'>";
  msg += "<h2>Saved WiFi Cleared</h2>";
  msg += "<p>ESP32 remains active in Access Point mode: <b>" + String(AP_SSID) + "</b> (192.168.4.1)</p>";
  msg += "<a href='/' style='display:inline-block;margin-top:12px;padding:10px 18px;background:#238636;color:#fff;text-decoration:none;border-radius:6px;font-weight:bold;'>Back to Monitor</a>";
  msg += "</body></html>";
  localServer.send(200, "text/html", msg);
}

// =====================================================
// DUAL AP+STA WIFI & ALWAYS-ON WEBSERVER SETUP
// =====================================================
void startWebServerAndAP()
{
  WiFi.mode(WIFI_AP_STA);
  WiFi.softAPConfig(IPAddress(192, 168, 4, 1), IPAddress(192, 168, 4, 1), IPAddress(255, 255, 255, 0));

  bool apOk = false;
  if (strlen(AP_PASSWORD) >= 8)
  {
    apOk = WiFi.softAP(AP_SSID, AP_PASSWORD);
  }
  else
  {
    apOk = WiFi.softAP(AP_SSID);
  }

  if (apOk)
  {
    apStarted = true;
    dnsServer.setErrorReplyCode(DNSReplyCode::NoError);
    dnsServer.start(53, "*", WiFi.softAPIP());
    Serial.print("ESP32 SoftAP started! SSID: ");
    Serial.print(AP_SSID);
    Serial.print(" | WebServer URL: http://");
    Serial.println(WiFi.softAPIP());
  }

  localServer.on("/", handleLocalRoot);
  localServer.on("/api/telemetry", handleApiTelemetry);
  localServer.on("/scan-wifi", handleScanWiFi);
  localServer.on("/save-wifi", HTTP_POST, handleSaveWiFi);
  localServer.on("/calibrate-imu", handleCalibrateImu);
  localServer.on("/calibrate-ref", handleCalibrateRef);
  localServer.on("/reset-calibration", handleResetCalibration);
  localServer.on("/reset-wifi", handleResetWiFi);
  localServer.onNotFound(handleCaptiveRedirect);
  localServer.begin();
  webServerStarted = true;
  Serial.println("ESP32 HTTP WebServer started unconditionally on port 80.");

  if (MDNS.begin("cattle-monitor"))
  {
    mdnsStarted = true;
    Serial.println("mDNS responder started: http://cattle-monitor.local");
  }
}

void setupWiFi()
{
  Serial.println();
  Serial.println("========================================");
  Serial.println("   ALWAYS-ON WEBSERVER + WIFI SETUP");
  Serial.println("========================================");

  startWebServerAndAP();
  loadWiFiFromNVS();

  if (savedWifiSsid.length() > 0)
  {
    Serial.print("Connecting to saved WiFi/Hotspot: ");
    Serial.println(savedWifiSsid);
    WiFi.begin(savedWifiSsid.c_str(), savedWifiPass.c_str());

    unsigned long startMs = millis();
    while (WiFi.status() != WL_CONNECTED && (millis() - startMs) < WIFI_BOOT_TIMEOUT_MS)
    {
      dnsServer.processNextRequest();
      localServer.handleClient();
      delay(20);
    }

    if (WiFi.status() == WL_CONNECTED)
    {
      Serial.print("WiFi Connected! IP: ");
      Serial.println(WiFi.localIP());
      trySyncTime();
    }
    else
    {
      Serial.println("Saved WiFi unavailable. Staying online on AP WebServer (192.168.4.1) + LittleFS offline buffer.");
    }
  }
  else
  {
    Serial.println("No saved WiFi credentials. Running standalone AP WebServer (192.168.4.1) + LittleFS offline buffer.");
  }
}

// =====================================================
// SETUP
// =====================================================
void setup()
{
  Serial.begin(115200);
  delay(1000);

  Serial.println();
  Serial.println("========================================");
  Serial.println("     ESP32 CATTLE MONITOR (cow_014)");
  Serial.println("     DHT11 + MQ-4 + MPU6050 + BATTERY");
  Serial.println("========================================");

  // 1. Establish Always-On AP + WebServer & connect to saved WiFi if available
  setupWiFi();

  // 3. DHT11
  dht.begin();
  delay(1000);

  // 4. MQ-4 Methane Sensor
  pinMode(MQ4_AO, INPUT);
  pinMode(MQ4_DO, INPUT);
  analogReadResolution(12);
  analogSetPinAttenuation(MQ4_AO, ADC_11db);
  Serial.println("MQ-4 Sensor initialized (AO: GPIO34, DO: GPIO27)");

  // 5. Battery Divider
  pinMode(BATTERY_ADC_PIN, INPUT);
  analogSetPinAttenuation(BATTERY_ADC_PIN, ADC_11db);
  Serial.println("Battery divider initialized (GPIO35)");

  // 6. Load saved NVS calibration offsets & initialize MPU6050 IMU
  loadCalibrationFromNVS();
  Wire.begin(21, 22);
  Serial.println("Initializing MPU6050...");
  if (mpu.begin(0x68) || mpu.begin(0x69))
  {
    mpuAvailable = true;
    mpu.setAccelerometerRange(MPU6050_RANGE_8_G);
    mpu.setGyroRange(MPU6050_RANGE_500_DEG);
    mpu.setFilterBandwidth(MPU6050_BAND_21_HZ);
    Serial.println("MPU6050 initialized successfully.");
  }
  else
  {
    mpuAvailable = false;
    Serial.println("WARNING: MPU6050 not detected. Continuing with default orientation.");
  }

  // 7. LittleFS Flash Buffer
  if (!LittleFS.begin(true))
  {
    Serial.println("LittleFS mount FAILED.");
  }
  else
  {
    Serial.print("LittleFS mounted. Buffered readings: ");
    Serial.println(countBufferedLines());
  }

  if (WiFi.status() == WL_CONNECTED)
  {
    publishCalibrationStatusToFirebase();
  }

  Serial.println("Serial Calibration Commands: cal_imu | cal_ref | cal_reset | cal_status");
  Serial.println("========================================");
  Serial.println("         SYSTEM INITIALIZED");
  Serial.println("========================================");
}

// =====================================================
// MAIN LOOP
// =====================================================
void loop()
{
  unsigned long now = millis();

  // 1. Handle Captive Portal DNS & HTTP WebServer (always active, online or offline)
  if (apStarted)
  {
    dnsServer.processNextRequest();
  }
  if (webServerStarted)
  {
    localServer.handleClient();
  }

  // 2. WiFi Auto-Reconnect in background (only if credentials are saved)
  if (savedWifiSsid.length() > 0 && WiFi.status() != WL_CONNECTED && now - lastWifiRetry >= WIFI_RETRY_INTERVAL)
  {
    lastWifiRetry = now;
    Serial.println("WiFi unavailable. Retrying saved network in background...");
    WiFi.disconnect(false, false);
    WiFi.begin(savedWifiSsid.c_str(), savedWifiPass.c_str());
  }

  // Ensure mDNS is started if STA just joined
  if (WiFi.status() == WL_CONNECTED && !mdnsStarted)
  {
    if (MDNS.begin("cattle-monitor"))
    {
      mdnsStarted = true;
      Serial.println("mDNS started: http://cattle-monitor.local");
    }
  }

  // 3. NTP Retry
  if (WiFi.status() == WL_CONNECTED && !timeSynced && now - lastNtpRetry >= NTP_RETRY_INTERVAL)
  {
    lastNtpRetry = now;
    trySyncTime();
  }

  // 4. Sample DHT11
  if (now - lastDHT >= DHT_INTERVAL)
  {
    lastDHT = now;
    readDHT();
  }

  // 5. Sample MQ-4
  if (now - lastMQ4 >= MQ4_INTERVAL)
  {
    lastMQ4 = now;
    readMQ4();
  }

  // 6. Update IMU Filter (~20 Hz for smooth orientation estimation)
  if (now - lastImuFilter >= IMU_FILTER_INTERVAL)
  {
    lastImuFilter = now;
    updateImuFilter();
  }

  // 7. Sample Battery
  if (now - lastBattery >= BATTERY_INTERVAL)
  {
    lastBattery = now;
    readBattery();
  }

  // 8. Create and Push Telemetry (every PUSH_PERIOD)
  if (now - lastPush >= PUSH_PERIOD)
  {
    lastPush = now;

    JsonDocument doc;

    doc["device_id"] = DEVICE_ID;
    doc["timestamp"] = getTimestampSeconds();
    doc["time_synced"] = timeSynced;

    if (!isnan(temperature)) doc["temperature"] = round(temperature * 10.0f) / 10.0f;
    if (!isnan(humidity)) doc["humidity"] = round(humidity * 10.0f) / 10.0f;

    // MQ-4 Methane Telemetry
    doc["mq4_adc"] = mq4ADC;
    doc["mq4_voltage"] = round(mq4Voltage * 1000.0f) / 1000.0f;
    doc["methane_ppm"] = round(mq4PPM * 100.0f) / 100.0f;
    doc["mq4_do"] = mq4DO;

    // Battery Telemetry
    doc["battery_v"] = round(batteryVoltage * 100.0f) / 100.0f;
    doc["battery_pct"] = round(batteryPercent);

    // MPU6050 Inertial & Physical Orientation Telemetry
    JsonObject imu = doc["imu"].to<JsonObject>();
    imu["ax"] = round(ax * 100.0f) / 100.0f;
    imu["ay"] = round(ay * 100.0f) / 100.0f;
    imu["az"] = round(az * 100.0f) / 100.0f;
    imu["gx"] = round(gx * 1000.0f) / 1000.0f;
    imu["gy"] = round(gy * 1000.0f) / 1000.0f;
    imu["gz"] = round(gz * 1000.0f) / 1000.0f;

    doc["imu_calibrated"] = imuCalibrated;
    doc["ref_calibrated"] = refCalibrated;

    float relPitch = 0.0f, relRoll = 0.0f;
    evaluateCowOrientation(relPitch, relRoll);

    if (mpuAvailable && !isnan(ax) && !isnan(ay) && !isnan(az) && (ax != 0.0f || ay != 0.0f || az != 0.0f))
    {
      imu["roll"]      = round(rollDeg * 10.0f) / 10.0f;
      imu["pitch"]     = round(pitchDeg * 10.0f) / 10.0f;
      imu["yaw"]       = round(yawDeg * 10.0f) / 10.0f;
      imu["rel_roll"]  = round(relRoll * 10.0f) / 10.0f;
      imu["rel_pitch"] = round(relPitch * 10.0f) / 10.0f;

      doc["cow_head_position"]   = cowHeadState;
      doc["cow_side_tilt"]       = cowSideState;
      doc["cow_head_turning"]    = cowTurnState;
      doc["cow_movement_status"] = cowMoveState;
    }
    else
    {
      doc["cow_head_position"]   = "Unknown";
      doc["cow_side_tilt"]       = "Unknown";
      doc["cow_head_turning"]    = "Unknown";
      doc["cow_movement_status"] = "Unknown";
    }

    String json;
    serializeJson(doc, json);

    Serial.println();
    Serial.println("===== FIREBASE TELEMETRY =====");
    Serial.println(json);
    Serial.println("==============================");

    if (WiFi.status() == WL_CONNECTED)
    {
      bool sentLive = pushToFirebase(json);
      if (sentLive)
      {
        Serial.println("Reading sent live to Firebase (/current + /history).");
      }
      else
      {
        Serial.println("Live push failed - buffering to LittleFS.");
        appendToBuffer(json);
      }
    }
    else
    {
      appendToBuffer(json);
      Serial.println("Offline - reading buffered locally.");
    }
  }

  // 9. Drain Buffered Readings to Firebase History
  if (WiFi.status() == WL_CONNECTED)
  {
    drainBufferToFirebase();

    if (!bootCalStatusPublished)
    {
      publishCalibrationStatusToFirebase();
    }

    // 10. Poll Firebase for Dashboard Calibration Commands
    if (now - lastCalibPoll >= CALIB_POLL_INTERVAL)
    {
      lastCalibPoll = now;
      pollFirebaseCalibrationCommand();
    }
  }

  // 11. Handle Serial Bench Calibration Commands
  if (Serial.available())
  {
    String cmd = Serial.readStringUntil('\n');
    cmd.trim();
    String msg;
    if (cmd == "cal_imu")
    {
      calibrateIMU(msg);
      publishCalibrationStatusToFirebase();
    }
    else if (cmd == "cal_ref")
    {
      calibrateNeutralReference(msg);
      publishCalibrationStatusToFirebase();
    }
    else if (cmd == "cal_reset")
    {
      resetCalibration(msg);
      publishCalibrationStatusToFirebase();
    }
    else if (cmd == "cal_status")
    {
      float rP = 0.0f, rR = 0.0f;
      evaluateCowOrientation(rP, rR);
      float aMag = sqrt(ax * ax + ay * ay + az * az);
      Serial.printf("Status: IMU=%s, Ref=%s\n", imuCalibrated ? "YES" : "NO", refCalibrated ? "YES" : "NO");
      Serial.printf("Gyro (rad/s): gx=%.4f gy=%.4f gz=%.4f\n", gx, gy, gz);
      Serial.printf("Accel (m/s^2): ax=%.2f ay=%.2f az=%.2f (mag=%.2f)\n", ax, ay, az, aMag);
      Serial.printf("Rel Angles: Pitch=%.1f Roll=%.1f -> [%s | %s | %s | %s]\n",
                    rP, rR, cowHeadState.c_str(), cowSideState.c_str(), cowTurnState.c_str(), cowMoveState.c_str());
    }
  }

  delay(5);
}
