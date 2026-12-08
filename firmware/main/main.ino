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

  WiFi & Connectivity Architecture:
    1. WiFiManager with autoConnect:
       - On boot, attempts to connect to previously saved WiFi / Personal Hotspot.
       - If hotspot is ON, connects automatically in 2-3 seconds without opening portal!
       - ONLY if connection fails (or first boot), opens setup portal hotspot:
         SSID: "CattleMonitor_Setup" (Open AP, IP: 192.168.4.1)
         Captive portal automatically pops up on your phone.
    2. Local Web Server on Personal Hotspot:
       - When connected to your phone's personal hotspot, ESP32 hosts a web page on port 80.
       - Accessible via: http://cattle-monitor.local or the ESP32 IP address.
       - Displays live Methane, Temperature, Humidity, Posture, and Battery.
       - Includes direct button to Reset WiFi / change hotspot without reflashing.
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
#include <WiFiManager.h>
#include <WebServer.h>
#include <ESPmDNS.h>

#include <ArduinoJson.h>
#include <LittleFS.h>
#include <Preferences.h>

#include <time.h>
#include <math.h>

// =====================================================
// WIFI SETUP PORTAL CONFIGURATION
// =====================================================
#define WM_AP_NAME            "CattleMonitor_Setup"
#define WM_AP_PASSWORD        ""      // Open hotspot for easy phone onboarding
#define WM_PORTAL_TIMEOUT_SEC 120     // Fall back to offline buffering if not configured

// =====================================================
// FIREBASE REALTIME DATABASE CONFIGURATION
// =====================================================
#define FIREBASE_HOST   "cattle-moniter-default-rtdb.asia-southeast1.firebasedatabase.app"
#define FIREBASE_AUTH   ""
#define DEVICE_ID       "cow_014"

// =====================================================
// TIMING INTERVALS (milliseconds)
// =====================================================
#define PUSH_PERIOD          2000     // Telemetry upload cadence: 2.0 seconds
#define DHT_INTERVAL         3000     // DHT11 sampling
#define MQ4_INTERVAL         1000     // MQ-4 sampling
#define IMU_FILTER_INTERVAL  50       // IMU filter loop (~20 Hz)
#define BATTERY_INTERVAL     5000     // Battery voltage check
#define WIFI_RETRY_INTERVAL  10000    // WiFi background reconnect interval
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
// LOCAL WEB SERVER ON HOTSPOT
// =====================================================
WebServer localServer(80);
bool webServerStarted = false;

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
// LOCAL WEB SERVER HANDLERS (Accessible via Personal Hotspot)
// =====================================================
void handleLocalRoot()
{
  String html = "<!DOCTYPE html><html><head><meta charset='utf-8'>";
  html += "<meta name='viewport' content='width=device-width,initial-scale=1'><meta http-equiv='refresh' content='3'>";
  html += "<title>Cattle Monitor - cow_014</title><style>";
  html += "body{font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,sans-serif;background:#0d1117;color:#c9d1d9;padding:16px;margin:0;}";
  html += ".card{background:#161b22;border:1px solid #30363d;border-radius:10px;padding:18px;margin:12px auto;max-width:420px;box-shadow:0 8px 24px rgba(0,0,0,0.5);}";
  html += "h2{color:#3fb950;margin:0 0 4px 0;font-size:20px;text-align:center;}";
  html += ".subtitle{color:#8b949e;font-size:12px;text-align:center;margin-bottom:16px;}";
  html += ".row{display:flex;justify-content:space-between;align-items:center;padding:9px 0;border-bottom:1px solid #21262d;font-size:14px;}";
  html += ".val{font-weight:700;color:#58a6ff;}";
  html += ".pill{padding:3px 8px;border-radius:12px;font-size:11px;font-weight:bold;background:rgba(46,160,67,0.2);color:#3fb950;}";
  html += ".btn{display:block;width:100%;padding:12px;margin-top:14px;background:#238636;color:#fff;text-align:center;text-decoration:none;border-radius:6px;font-weight:700;box-sizing:border-box;border:none;}";
  html += ".btn-danger{background:#da3633;}";
  html += "</style></head><body>";
  html += "<div class='card'>";
  html += "<h2>🐄 ESP32 Cattle Monitor</h2>";
  html += "<div class='subtitle'>Device ID: " + String(DEVICE_ID) + " &bull; Personal Hotspot Mode</div>";

  html += "<div class='row'><span>WiFi Network</span><span class='pill'>CONNECTED</span></div>";
  html += "<div class='row'><span>ESP32 IP Address</span><span class='val'>" + WiFi.localIP().toString() + "</span></div>";
  html += "<div class='row'><span>Methane PPM</span><span class='val' style='color:#f1b636;font-size:16px;'>" + String(mq4PPM, 1) + " ppm</span></div>";
  html += "<div class='row'><span>MQ-4 Sensor</span><span class='val'>" + String(mq4Voltage, 2) + " V (" + String(mq4ADC) + " ADC)</span></div>";
  html += "<div class='row'><span>Temperature</span><span class='val'>" + (isnan(temperature) ? "--" : String(temperature, 1) + " &deg;C") + "</span></div>";
  html += "<div class='row'><span>Humidity</span><span class='val'>" + (isnan(humidity) ? "--" : String(humidity, 1) + " %") + "</span></div>";
  float relP = 0.0f, relR = 0.0f;
  evaluateCowOrientation(relP, relR);
  String calStatusStr = (imuCalibrated && refCalibrated) ? "Calibrated" :
                        (imuCalibrated ? "IMU Calibrated (Ref Pending)" : "Not Calibrated");
  float aMag = sqrt(ax * ax + ay * ay + az * az);

  html += "<div class='row'><span>Calibration Status</span><span class='pill'>" + calStatusStr + "</span></div>";
  html += "<div class='row'><span>Head Position</span><span class='val'>" + cowHeadState + " (" + String(relP, 1) + "&deg;)</span></div>";
  html += "<div class='row'><span>Side Tilt</span><span class='val'>" + cowSideState + " (" + String(relR, 1) + "&deg;)</span></div>";
  html += "<div class='row'><span>Head Turning</span><span class='val'>" + cowTurnState + "</span></div>";
  html += "<div class='row'><span>Movement</span><span class='val'>" + cowMoveState + "</span></div>";
  html += "<div class='row'><span>Accel Gravity Mag</span><span class='val'>" + String(aMag, 2) + " m/s&sup2;</span></div>";
  html += "<div class='row'><span>Neutral Reference</span><span class='val'>P: " + String(refPitchDeg, 1) + "&deg; / R: " + String(refRollDeg, 1) + "&deg;</span></div>";
  html += "<div class='row'><span>Battery</span><span class='val'>" + String(batteryVoltage, 2) + " V (" + String(batteryPercent, 0) + "%)</span></div>";
  html += "<div class='row'><span>Offline Buffer</span><span class='val'>" + String(countBufferedLines()) + " queued</span></div>";

  html += "<p style='font-size:11px;color:#8b949e;margin:10px 0 4px;'>1. Keep wearable stationary on flat surface:</p>";
  html += "<a href='/calibrate-imu' class='btn' style='margin-top:4px;background:#1f6feb;'>Calibrate IMU (1,000 Samples)</a>";
  html += "<p style='font-size:11px;color:#8b949e;margin:10px 0 4px;'>2. Mount on muzzle with head in neutral position:</p>";
  html += "<a href='/calibrate-ref' class='btn' style='margin-top:4px;background:#8957e5;'>Set Neutral Head Reference</a>";
  html += "<a href='/reset-calibration' class='btn' style='background:#30363d;' onclick='return confirm(\"Clear saved IMU & reference calibration?\");'>Reset Calibration</a>";
  html += "<a href='https://cattle-moniter.web.app' class='btn' target='_blank'>Open Cloud Dashboard</a>";
  html += "<a href='/reset-wifi' class='btn btn-danger' onclick='return confirm(\"Reset WiFi settings and open CattleMonitor_Setup hotspot?\");'>Reconfigure WiFi / Hotspot</a>";
  html += "</div></body></html>";

  localServer.send(200, "text/html", html);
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
  String msg = "<!DOCTYPE html><html><head><meta charset='utf-8'><title>Resetting WiFi</title></head>";
  msg += "<body style='font-family:sans-serif;background:#0d1117;color:#fff;text-align:center;padding:40px;'>";
  msg += "<h2>Resetting WiFi Settings...</h2>";
  msg += "<p>ESP32 is clearing saved credentials and rebooting into setup mode.</p>";
  msg += "<p>Connect to WiFi network: <b>CattleMonitor_Setup</b> to choose a new network.</p>";
  msg += "</body></html>";
  localServer.send(200, "text/html", msg);
  delay(1000);

  WiFiManager wm;
  wm.resetSettings();
  ESP.restart();
}

// =====================================================
// WIFI SETUP & AUTO-RECONNECT
// =====================================================
void setupWiFi()
{
  Serial.println();
  Serial.println("========================================");
  Serial.println("       WIFI AUTO-RECONNECT SETUP");
  Serial.println("========================================");

  WiFiManager wm;

  // Configuration portal timeout if connection fails (seconds)
  wm.setConfigPortalTimeout(WM_PORTAL_TIMEOUT_SEC);

  // Time to wait while attempting saved credentials (seconds)
  wm.setConnectTimeout(15);

  // Enable captive portal redirection for seamless phone onboarding
  wm.setCaptivePortalEnable(true);

  // autoConnect tries saved credentials first!
  // Once configured with your phone's personal hotspot, it connects automatically
  // on every subsequent power-on without opening the setup hotspot.
  // ONLY opens "CattleMonitor_Setup" if no credentials exist or connection fails.
  bool connected = false;
  if (strlen(WM_AP_PASSWORD) > 0)
  {
    connected = wm.autoConnect(WM_AP_NAME, WM_AP_PASSWORD);
  }
  else
  {
    connected = wm.autoConnect(WM_AP_NAME);
  }

  if (connected)
  {
    Serial.print("WiFi Connected! IP: ");
    Serial.println(WiFi.localIP());
    trySyncTime();
  }
  else
  {
    Serial.println("WiFi connection failed or portal timed out.");
    Serial.println("Operating in offline buffer mode.");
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

  // 1. WiFi with Auto-Reconnect (tries saved hotspot first)
  setupWiFi();

  // 2. Start mDNS and Local Web Server on the Personal Hotspot network
  if (WiFi.status() == WL_CONNECTED)
  {
    if (MDNS.begin("cattle-monitor"))
    {
      Serial.println("mDNS responder started: http://cattle-monitor.local");
    }
    localServer.on("/", handleLocalRoot);
    localServer.on("/calibrate-imu", handleCalibrateImu);
    localServer.on("/calibrate-ref", handleCalibrateRef);
    localServer.on("/reset-calibration", handleResetCalibration);
    localServer.on("/reset-wifi", handleResetWiFi);
    localServer.begin();
    webServerStarted = true;
    Serial.println("Local web server active on port 80.");
  }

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

  // 1. Handle incoming HTTP requests on Personal Hotspot
  if (webServerStarted)
  {
    localServer.handleClient();
  }

  // 2. WiFi Auto-Reconnect in background
  if (WiFi.status() != WL_CONNECTED && now - lastWifiRetry >= WIFI_RETRY_INTERVAL)
  {
    lastWifiRetry = now;
    Serial.println("WiFi disconnected. Reconnecting to saved network...");
    WiFi.disconnect();
    WiFi.begin();
  }

  // If WiFi reconnected after boot, ensure WebServer & mDNS are up
  if (WiFi.status() == WL_CONNECTED && !webServerStarted)
  {
    if (MDNS.begin("cattle-monitor"))
    {
      Serial.println("mDNS started: http://cattle-monitor.local");
    }
    localServer.on("/", handleLocalRoot);
    localServer.on("/calibrate-imu", handleCalibrateImu);
    localServer.on("/calibrate-ref", handleCalibrateRef);
    localServer.on("/reset-calibration", handleResetCalibration);
    localServer.on("/reset-wifi", handleResetWiFi);
    localServer.begin();
    webServerStarted = true;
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
