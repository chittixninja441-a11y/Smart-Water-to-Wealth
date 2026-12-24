# ESP32 Firmware Build Report — Smart Waste-to-Wealth v4.0

Date: 2026-12-23
Target: 30-pin ESP32 DevKit (`esp32dev`, ESP32-WROOM-32, CH340, 4 MB flash)
Platform: `espressif32@6.9.0` (Arduino-ESP32 core 2.0.17, `framework-arduinoespressif32@3.20017.241212+sha.dcc1105b`, `toolchain-xtensa-esp32@8.4.0+2021r2-patch5`, C++17)
PlatformIO Core: `6.2.0` (`E:\Tools\Python312\Scripts\pio.exe`, core dir `C:\Users\ankit\.platformio`)
Contract: [`DATABASE_SCHEMA.md`](DATABASE_SCHEMA.md)

> **No physical ESP32 hardware was flashed, erased, or tested.** Compile-only and native host unit tests were executed.

---

## 1. Exact Commands Run

1. **Toolchain & workspace inspection**
   - `E:\Tools\Python312\Scripts\pio.exe system info`
   - `E:\Tools\Python312\python.exe --version` (`Python 3.12.10`)
2. **Generate HMAC-SHA256 test vectors (`Tests/hmac_test_vectors.json`)**
   - Python 3.12 `hmac`/`hashlib` script generating pairing `proof`, `sessionKey`, and `POST /api/command` request `signature` per `DATABASE_SCHEMA.md §4`.
3. **Host C++17 unit tests (MSVC x64 `/std:c++17 /W4`)**
   - `powershell -ExecutionPolicy Bypass -File "e:\Smart-Waste-to-Wealth-system\Tests\firmware_host\build_and_run.ps1"`
   - Uses `E:\VSBuildTools\VC\Auxiliary\Build\vcvars64.bat`, compiles `test_main.cpp` + `ESP32_Firmware\src\protocol_logic.cpp`, links Windows CNG `bcrypt.lib`, and runs `w2w_host_tests.exe`.
4. **ESP32 main firmware build (`OWNER_2026_12` pin profile)**
   - `Set-Location "e:\Smart-Waste-to-Wealth-system\ESP32_Firmware"; E:\Tools\Python312\Scripts\pio.exe run -e esp32_main`
   - First attempt failed on `src/hmac_crypto.cpp` (`mbedtls_sha256_starts/update/finish` return `void` in ESP-IDF 4.4 / mbedtls 2.x). Switched to `mbedtls_sha256_starts_ret/update_ret/finish_ret`, then rebuilt cleanly.
5. **ESP32 alternative pin profile build (`SPEC_PROVISIONAL`)**
   - `Set-Location "e:\Smart-Waste-to-Wealth-system\ESP32_Firmware"; E:\Tools\Python312\Scripts\pio.exe run -e esp32_spec_provisional`
6. **Release binary packaging & checksums**
   - Copied `bootloader.bin`, `partitions.bin`, `firmware.bin` from `.pio/build/esp32_main/` to `Releases/Firmware/` and wrote `SHA256SUMS.txt` + `FLASHING.md`.
7. **Static security/hygiene checks**
   - Confirmed zero `setInsecure()` calls (matches were comments only).
   - Confirmed zero hardcoded `pinMode(<num>)` / `digitalWrite(<num>)` calls outside `include/pins.h`.
   - Confirmed `include/secrets.h` does not exist and is gitignored.

---

## 2. Build Output Summary

### Environment: `esp32_main` (`PIN_PROFILE = OWNER_2026_12`)
- **Status:** `SUCCESS` (`00:03:10.473`)
- **Warnings / Errors:** `0 warnings`, `0 errors` (`-std=gnu++17 -Wall -Wextra`)
- **RAM:** `20.0%` (`65,644` bytes used of `327,680` bytes)
- **Flash:** `86.4%` (`1,133,049` bytes used of `1,310,720` bytes default app partition)

### Environment: `esp32_spec_provisional` (`-DPIN_PROFILE_SPEC_PROVISIONAL=1`)
- **Status:** `SUCCESS` (`00:01:22.314`)
- **Warnings / Errors:** `0 warnings`, `0 errors` (`-std=gnu++17 -Wall -Wextra`)
- **RAM:** `20.0%` (`65,644` bytes used of `327,680` bytes)
- **Flash:** `86.4%` (`1,133,049` bytes used of `1,310,720` bytes)

### Resolved Libraries
- `bblanchon/ArduinoJson @ 7.4.3`
- `olikraus/U8g2 @ 2.36.18`
- `adafruit/DHT sensor library @ 1.4.7`
- `adafruit/Adafruit Unified Sensor @ 1.2.0`
- Arduino core libraries: `WiFi @ 2.0.0`, `Preferences @ 2.0.0`, `Wire @ 2.0.0`, `HTTPClient @ 2.0.0`, `WiFiClientSecure @ 2.0.0`, `WebServer @ 2.0.0`

### Release Artifacts (`Releases/Firmware/`)

| File | Size | Flash Offset | SHA-256 |
|---|---:|---:|---|
| `bootloader.bin` | 17,536 bytes | `0x1000` | `3d234a7471f67b013686dabd4dee7c1fa915c9928463616a94bc9297acf1abf8` |
| `partitions.bin` | 3,072 bytes | `0x8000` | `148b959cbff1c38aa8e1d5c0ba9d612c54997b945e56a63f41223eef650653a1` |
| `firmware.bin` | 1,139,632 bytes | `0x10000` | `f6f44b6da2199fa16a26e73f95a1c08c4a1f54d17dc13ef2e5710a0d64d353ad` |

`boot_app0.bin` (offset `0xe000`) is located at:
`C:\Users\ankit\.platformio\packages\framework-arduinoespressif32@3.20017.241212+sha.dcc1105b\tools\partitions\boot_app0.bin`

---

## 3. Host Unit Test Results

Compiler: Microsoft Visual C++ 2022 (`v17.14.45`, x64, `/std:c++17 /W4`, zero warnings).
Result: **`12 passed, 0 failed`**.

| Test Case | Verified Behavior |
|---|---|
| `command_id_and_schema` | `^c[0-9]{10,14}-[0-9a-f]{8}$`, `deviceId` pattern & mismatch rejection, 6–8 digit PIN validation |
| `expired_and_preboot` | Pre-boot discard (NTP & server-calibrated clock), `createdAt + ttlMs < now`, monotonic TTL expiry, unanchored clock refusal |
| `duplicate_ring` | Duplicate rejection (`DUPLICATE`), 64-slot ring eviction of oldest entry |
| `emergency_latch_and_reset` | Local `EMERGENCY_STOP` overrides cloud lease, blocks starts with `EMERGENCY_LOCKED`, `BAD_CONFIRMATION`, `SAFETY_LOCK_GAS`, reset never restarts outputs |
| `all_on_power_budget` | `ALL_ON` returns `PARTIAL`/`POWER_BUDGET_UNVERIFIED` skipping Stage 4 when unverified; Stage 1 blocks Stage 4; allowed only when both compile flag and runtime setting are true |
| `control_lease_conflict` | Cloud vs local `CONFLICT_CONTROL_LEASE`, `PING`/`ALL_OFF` bypass lease, succeeds after `controlLeaseS` expiry |
| `failsafe_trigger_and_recovery` | `ALL_OFF` and `MOTORS_OFF` failsafe trigger on timeout; recovery clears flag without auto-restart |
| `gas_temp_hysteresis_and_faults` | MQ-2 warm-up suppression, divider ratio 2.0x `sensorVoltage`, alarm + hysteresis, stuck-low >10 s `FAULT` & recovery; DHT11 alarm + hysteresis, 3 consecutive NaN `FAULT` & recovery |
| `turbidity_simulation` | `simulated=true`, `source="SIMULATION"`, decays toward ~5 NTU when pump ON, drifts toward ~80 NTU when pump OFF, clamped `[5, 80]` |
| `settings_clamping_and_display` | §2.8 range clamping, admin-only `failsafeTimeoutS=0`, `allowSimultaneousMotors` gate, display ASCII sanitization & 63-char cap |
| `crash_loop_safe_mode` | `>=3` abnormal resets in `<=60 s` triggers `SAFE_MODE`; normal reset clears counter; slow crashes reset window |
| `hmac_test_vectors` | Exact match against Python `Tests/hmac_test_vectors.json` (`proof`, `sessionKey`, and `POST /api/command` signature) via Windows CNG `bcrypt.lib` |

### HMAC Test Vector Summary (`Tests/hmac_test_vectors.json`)
- `pin`: `"246810"`
- `challenge`: `"00112233445566778899aabbccddeeff"`
- `clientNonce`: `"ffeeddccbbaa99887766554433221100"`
- `proof`: `d663edcaa9b3756f60e95a89c4ad34fe34e42e5efdece1bc211c3a35aee57d13`
- `sessionKey`: `0d70f8777f222547228a86e19543ff1c965d3a325a3282d14d55165fdd40f2e0`
- `signature` (`POST /api/command`, counter `7`): `46a232bad7464cc9aebf1bb63173cb9f3f79a159aecdb049a1188c581696c090`

---

## 4. Schema Compliance & Implementation Notes

No intentional deviations from `DATABASE_SCHEMA.md`. Notable implementation details:

1. **PIN storage for §4.1 HMAC pairing:** `ConfigManager` stores both a salted SHA-256 hash (`pin_salt`, `pin_hash`) for local PIN verification AND the raw pairing PIN (`pin_hmac`, never logged or returned) because `DATABASE_SCHEMA.md §4.1` computes `HMAC_SHA256(key = PIN, ...)` directly, which cannot be derived from a one-way hash. Enable ESP32 Flash Encryption / NVS Encryption for production deployments.
2. **Task watchdog timeout:** ESP-IDF 4.4 supports one global TWDT timeout across subscribed tasks. The TWDT is initialized to `CLOUD_WDT_TIMEOUT_S` (`45 s`) so core-0 TLS handshakes do not falsely reset while still monitoring both core 1 (`loop()`) and core 0 (`CloudManager`).
3. **RTDB writes:** All writes target leaf paths (`meta.json`, `telemetry/latest.json`, `telemetry/history/sXXX.json`, `reportedState.json`, `settings.json`, `display.json`, `emergency.json`, `heartbeat.json`, `alerts/active/{type}.json`, `alerts/log/aXX.json`, `acknowledgements/{commandId}.json`) to remain compatible with strict per-node RTDB security rules.
4. **Ack pruning:** Written ack IDs are tracked in a 32-entry ring buffer in RAM (cleared after the boot `DELETE acknowledgements.json`) and pruned to the last 20 entries without issuing extra RTDB `GET` downloads.
5. **Buzzer `TEMP` pattern:** Uses `{600 ms ON, 400 ms OFF, 600 ms ON, 400 ms OFF}` (double pulse every 2 s).
6. **Hardware power budget:** `HW_POWER_BUDGET_VERIFIED` defaults to `0`; Stage 1 and Stage 4 cannot run simultaneously until measured on hardware and rebuilt with `-DHW_POWER_BUDGET_VERIFIED=1`.

---

## 5. What Was NOT Tested (No Physical Hardware)

- **No flashing / erasing / Serial monitor boot** on an actual ESP32-WROOM-32 board.
- **No GPIO electrical verification:** L298N Motor A/B direction & PWM torque floor, relay/buzzer 2N2222A NPN active-HIGH polarity, GPIO 14 boot PWM pulse behavior on the actual L298N IN3 or buzzer line.
- **No sensor hardware testing:** MQ-2 analog linearity/divider voltage/warm-up/drift, DHT11 timing & read reliability on GPIO 4 (or GPIO 13 on `SPEC_PROVISIONAL`), real turbidity sensor (`TURBIDITY_SOURCE_SENSOR=0`).
- **No OLED hardware testing:** I2C detection at `0x3C`/`0x3D`, SH1106 vs SSD1306 column offset, contrast, LCIT XBM visual alignment.
- **No live Wi-Fi / SoftAP / NTP / UDP discovery** packet exchange.
- **No live TLS handshake or Firebase Auth/RTDB round-trip** with `kGoogleRootCAs` (including heap peak measurement during concurrent SoftAP + WebServer + TLS + U8g2).
- **No end-to-end Flutter ↔ ESP32 Local LAN pairing / replay-protection (`409 REPLAY`) test** on a live socket.
- **No physical crash-loop / brownout / watchdog reset test** confirming `RTC_NOINIT_ATTR` survival across real resets.
- **No `mbedtls` on-target HMAC execution** against `hmac_test_vectors.json` (verified on host via Windows CNG against Python, while ESP32 `hmac_crypto.cpp` was compile-verified only).
- **No combined 12 V motor current / thermal / voltage-sag measurement** (keep `HW_POWER_BUDGET_VERIFIED=0` until measured).
