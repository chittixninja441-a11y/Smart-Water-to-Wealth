# Smart Waste-to-Wealth v1.1.0 — ESP32 Firmware

Exhibition IoT firmware for the 30-pin ESP32 DevKit (`esp32dev`, ESP32-WROOM-32, CH340, 4 MB flash) built with PlatformIO (`espressif32@6.9.0`, Arduino-ESP32 core 2.0.17, C++17).

- **Contract:** [`../Documentation/DATABASE_SCHEMA.md`](../Documentation/DATABASE_SCHEMA.md)
- **Developer Branding:** Code with Akki — M.Sc. Chemistry Sem 3, Dept. of Chemistry, LCIT College of Commerce & Science

## Module Overview

| Module | Files | Purpose |
|---|---|---|
| Pins & Profiles | `include/pins.h` | Single source of truth for GPIOs (`OWNER_2026_12` default + `SPEC_PROVISIONAL` build flag) with compile-time `static_assert` checks |
| Config & Secrets | `include/config.h`, `include/secrets.example.h`, `include/version.h` | Electrical logic (`RELAY_GPIO_ACTIVE_HIGH=0` direct active-LOW; `BUZZER_GPIO_ACTIVE_HIGH=1` via BC547 NPN), `MQ2_DIVIDER_RATIO=2.0`, hardware gates, optional gitignored `include/secrets.h` |
| Shared Types & Core Logic | `include/types.h`, `include/protocol_logic.h`, `src/protocol_logic.cpp` | Pure C++17 (no `Arduino.h`): command validation, duplicate ring (64), expiry/pre-boot discard, lease tracker, safety latch, gas/DHT hysteresis, turbidity sim, settings clamping, HMAC message builders |
| Crypto | `include/hmac_crypto.h`, `src/hmac_crypto.cpp` | mbedtls HMAC-SHA256, salted SHA-256 PIN hashing, hardware RNG hex |
| NVS Config | `include/config_manager.h`, `src/config_manager.cpp` | Thread-safe `Preferences` persistence for Wi-Fi, Firebase, PIN, SoftAP password, pairings (max 4, lazy counter flush), settings, and OLED config |
| Actuators | `motor_manager.*`, `relay_manager.*` | L298N LEDC PWM (1.5 kHz, 10-bit, 2 s soft-start, min duty floor, timeout), 2-channel relay (`RELAY_GPIO_ACTIVE_HIGH=0` default; set `1` only if driven via BC547 NPN) |
| Sensors & Sim | `mq2_manager.*`, `dht_manager.*`, `turbidity_simulator.*` | MQ-2 ADC1 moving average + stuck/disconnected fault (no ppm reported), DHT11 2.5 s reads + 3-NaN fault, turbidity simulation (`source: "SIMULATION"`) |
| Indicators | `buzzer_manager.*`, `oled_manager.*` | Non-blocking buzzer patterns + silence timer; U8g2 HW I2C OLED (`SH1106`/`SSD1306` selectable, `0x3C`/`0x3D` scan, LCIT logo, Developer screen, <= 3.3 Hz) |
| Safety | `safety_manager.*` | Independent gas/temp alarms, emergency latch/reset, comm-loss failsafe, `RTC_NOINIT_ATTR` crash-loop `SAFE_MODE` |
| Queue | `command_processor.*` | Single FreeRTOS queue + dedicated priority `EMERGENCY_STOP` slot; shared JSON parser/ack writer |
| Network & API | `wifi_manager.*`, `local_server.*` | STA exponential backoff, SoftAP `W2W-Setup-XXXX`, NTP, synchronous `WebServer` (:80), UDP discovery (:4210), HMAC-SHA256 pairing & replay protection |
| Cloud | `cloud_manager.*` | Core-0 FreeRTOS task, `WiFiClientSecure` with Google Trust Services root CAs (`include/root_ca.h`, no `setInsecure()`), Identity Toolkit + token refresh, RTDB REST |

## Build

```powershell
# Default owner-confirmed pin profile (OWNER_2026_12)
E:\Tools\Python312\Scripts\pio.exe run -e esp32_main

# Alternative provisional pin profile (SPEC_PROVISIONAL)
E:\Tools\Python312\Scripts\pio.exe run -e esp32_spec_provisional
```

## Serial Provisioning (115200 baud)

Passwords and PINs are never echoed back.

```text
wifi <ssid> <pass>
cloud <apiKey> <databaseUrl> <email> <password> <deviceId>
mode <local|hybrid|cloud>
pin <6-8 digits>
status
factory-reset CONFIRM
```

After saving Wi-Fi credentials, reboot the board (or use `POST /api/reboot` once paired).

## Security Notes

- TLS strictly verifies against `kGoogleRootCAs` (GTS Root R1–R4 + GlobalSign ECC Root R4).
- `include/secrets.h` is gitignored; do not commit real credentials.
- For `DATABASE_SCHEMA.md §4.1` pairing (`HMAC_SHA256(key = PIN, ...)`), NVS stores both a salted SHA-256 hash (`pin_hash`) and the raw pairing PIN (`pin_hmac`, never logged or returned). Enable ESP32 Flash Encryption / NVS Encryption for production hardware.
- Change the default SoftAP password and pairing PIN (`246810`) before public exhibition use.
