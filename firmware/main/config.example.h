#pragma once

// =====================================================
// EXAMPLE CONFIGURATION TEMPLATE (DO NOT COMMIT SECRETS)
// Copy device auth values into gitignored `firmware/main/secrets.h`
// before flashing.
// Note: Wi-Fi SSID and Password are configured at runtime via
// the ESP32 captive portal (192.168.4.1) and stored in NVS.
// =====================================================

#define FIREBASE_HOST_EXAMPLE       "your-project-id-default-rtdb.asia-southeast1.firebasedatabase.app"
#define DEVICE_ID_EXAMPLE           "cow_014"

// Dedicated ESP32 Firebase API key (restricted to Identity Toolkit API &
// Token Service API in Google Cloud Console; separate from browser HTTP-referrer key)
#define FIREBASE_API_KEY_EXAMPLE    "YOUR_ESP32_RESTRICTED_FIREBASE_API_KEY"
#define DEVICE_AUTH_EMAIL_EXAMPLE   "cow_014@devices.cattle-monitor.internal"
#define DEVICE_AUTH_PASSWORD_EXAMPLE "CHANGE_TO_STRONG_RANDOM_PASSWORD"

// Optional legacy fallback (leave empty when using Firebase Auth above)
#define FIREBASE_AUTH_EXAMPLE       ""

#define AP_SSID_EXAMPLE             "CattleMonitor_Setup"
#define AP_PASSWORD_EXAMPLE         "YOUR_SOFTAP_WPA2_PASSWORD" // Leave empty for open AP, or >= 8 chars for WPA2 in secrets.h
