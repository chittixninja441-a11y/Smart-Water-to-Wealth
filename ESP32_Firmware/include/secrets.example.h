#pragma once
// Copy this file to include/secrets.h (gitignored) ONLY if you want
// compile-time seed defaults before provisioning via Serial or Local LAN API.
// NVS values provisioned at runtime always take precedence.

#define DEFAULT_WIFI_SSID ""
#define DEFAULT_WIFI_PASS ""
#define DEFAULT_SOFTAP_PASS "ChangeMe-12345"
#define DEFAULT_DEVICE_PIN "246810"

#define DEFAULT_FB_API_KEY ""
#define DEFAULT_FB_DB_URL "https://your-project-default-rtdb.firebaseio.com"
#define DEFAULT_FB_EMAIL "device@example.com"
#define DEFAULT_FB_PASS ""
