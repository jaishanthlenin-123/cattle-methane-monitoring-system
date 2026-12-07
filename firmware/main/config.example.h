#pragma once

// =====================================================
// EXAMPLE CONFIGURATION TEMPLATE (DO NOT COMMIT SECRETS)
// Copy values into your firmware configuration before flashing.
// Note: Wi-Fi SSID and Password are configured at runtime via
// the ESP32 captive portal (192.168.4.1) and stored in NVS.
// =====================================================

#define FIREBASE_HOST_EXAMPLE  "your-project-id-default-rtdb.asia-southeast1.firebasedatabase.app"
#define FIREBASE_AUTH_EXAMPLE  "YOUR_FIREBASE_AUTH_OR_DATABASE_SECRET"
#define DEVICE_ID_EXAMPLE      "cow_014"

#define AP_SSID_EXAMPLE        "CattleMonitor_Setup"
#define AP_PASSWORD_EXAMPLE    "" // Leave empty for open AP, or >= 8 chars for WPA2
