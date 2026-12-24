# TEST_REPORT — Smart Waste-to-Wealth v4.0

Date: 2026-12-23 · Consolidates:
- [FIRMWARE_BUILD_REPORT.md](FIRMWARE_BUILD_REPORT.md)
- [FIREBASE_RULES_TEST_REPORT.md](FIREBASE_RULES_TEST_REPORT.md)
- [FLUTTER_BUILD_REPORT.md](FLUTTER_BUILD_REPORT.md)

## 1. Automated Verification Summary

| Suite | Tool / Environment | Result | Key Details |
|---|---|---|---|
| ESP32 main build (`OWNER_2026_12`) | PlatformIO, `espressif32@6.9.0`, Arduino core 2.0.17, `-std=gnu++17 -Wall -Wextra` | **PASS (0 warnings, 0 errors)** | RAM `20.0%` (65,644 / 327,680 B), Flash `86.4%` (1,133,049 / 1,310,720 B) |
| ESP32 alternate profile (`SPEC_PROVISIONAL`) | PlatformIO `-DPIN_PROFILE_SPEC_PROVISIONAL=1` | **PASS (0 warnings, 0 errors)** | RAM `20.0%`, Flash `86.4%` |
| Firmware host C++ unit tests | MSVC 2022 x64 `/std:c++17 /W4` + Windows CNG `bcrypt.lib` | **12 / 12 PASS** | Command schema, expired/pre-boot discard, dup ring, emergency latch/reset, `ALL_ON` partial power budget, lease conflict, failsafe & no auto-restart, gas/temp hysteresis & faults, turbidity sim, settings/display clamping, crash-loop safe mode, Python HMAC vector match |
| Firebase RTDB security rules | RTDB emulator v4.11.2 (`demo-w2w`), `firebase-tools@15.40.0`, OpenJDK 21, Node v24.18.0 | **19 / 19 PASS** | Rules-sync, default-deny, auth/roles/no-escalation, device A/B isolation, command schema/TTL/priority/dup/multi-operator conflict, device-only writes, `desiredState`, ack cleanup, history/alert regex bounds |
| Flutter format & static analysis | Dart 3.14.2 / Flutter 3.50.2 | **PASS (0 diffs, 0 issues)** | 56 Dart files formatted; `flutter analyze` clean |
| Flutter unit, repository & widget tests | `flutter test --reporter expanded` | **23 / 23 PASS** | Shared `Tests/hmac_test_vectors.json` exact match, command ID, acks, liveness (live/stale/offline/cached), pending timeout, SSE parser, `UpdateService` semver & asset matching, settings bounds, auth error/refresh (`MockClient`), cloud PUT envelope, local 409 resync, `CONFLICT_CONTROL_LEASE`, E-stop flow, Login + 8 screens overflow check at `360×640`, `640×360`, `1280×800` |
| Android release APK build | `flutter build apk --release` (Android SDK 36, JDK 21) | **PASS** | `55,214,049` B (52.7 MB); debug-signed fallback (no `key.properties`) |
| Windows x64 release build & smoke run | `flutter build windows --release` (VS Build Tools 2022 + conditional `atlstr.h` shim) | **PASS** | ZIP `12,708,147` B (12.1 MB); EXE launched cleanly (`WIN_SMOKE_ALIVE=True`, 3 s check) |
| Secret hygiene scan | PowerShell recursive check | **CLEAN** | Zero `secrets.h`, `key.properties`, `*.jks`, `google-services.json`, or service-account files present |

## 2. Release Artifact Checksums (`Releases/SHA256SUMS.txt`)

| Artifact | SHA-256 |
|---|---|
| `Firmware/bootloader.bin` | `3d234a7471f67b013686dabd4dee7c1fa915c9928463616a94bc9297acf1abf8` |
| `Firmware/partitions.bin` | `148b959cbff1c38aa8e1d5c0ba9d612c54997b945e56a63f41223eef650653a1` |
| `Firmware/firmware.bin` | `f6f44b6da2199fa16a26e73f95a1c08c4a1f54d17dc13ef2e5710a0d64d353ad` |
| `Android/SmartWasteToWealth-v4.0.0.apk` | `a2924e3bbccc7d6d0397aa1adfe888e1f9251214933ea8c4be9543ea9bd0ce55` |
| `Windows/SmartWasteToWealth-v4.0.0-windows-x64.zip` | `6bae91f132b27117e46506069d1c0f8531d1ec95ba80d6b7bc9fa98f98041699` |

## 3. Issues Found & Resolved During Build
1. **ESP32 `mbedtls` 2.x API:** `mbedtls_sha256_starts/update/finish` return `void` in ESP-IDF 4.4 → switched `src/hmac_crypto.cpp` to `*_ret` variants.
2. **Global `firebase-tools@16.0.1` vs JDK 21:** `firebase-tools@16` requires JDK 25+ → ran emulator tests with `npx --yes firebase-tools@15` (documented in `FIREBASE_SETUP.md`).
3. **Flutter `DashboardScreen` layout overflow at `1280×800`:** caught by widget test → wrapped wide hero `Row` in `IntrinsicHeight`.
4. **Missing `<atlstr.h>` in local `E:\VSBuildTools`:** `flutter_secure_storage_windows` 4.2.2 failed on `#include <atlstr.h>` → added conditional minimal Win32 shim at `Flutter_App/windows/compat/atlstr/atlstr.h` (real ATL is automatically used on CI / machines that have ATL).

## 4. What Was NOT Tested (Requires Manual Execution)
- Physical ESP32 flashing, booting, GPIO 14 ROM boot pulse, 2N2222A polarity, relay/buzzer switching, motor current/stall measurement, MQ-2 analog linearity/burn-in, DHT11 reliability, and OLED I2C rendering.
- Live Firebase project creation, rule deployment, Auth signup/login/password-reset, real-network SSE streaming, and ESP32 TLS handshake / peak heap measurement.
- Live Android phone/emulator APK installation, production keystore signing, and visual human inspection of the Windows window.
- Live ESP32 ↔ Flutter LAN discovery (UDP 4210), SoftAP `W2W-Setup-XXXX`, pairing, and provisioning.
- Live GitHub Actions workflow run and live `/releases/latest` endpoint response (repo not pushed by agent).
