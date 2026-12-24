# FINAL_TEST_REPORT — Smart Waste-to-Wealth v4.0.0

Date: 2026-12-23 · Developer: **Code with Akki** · LCIT College of Commerce & Science, Department of Chemistry (M.Sc. Chemistry, 3rd Semester)

> [!CAUTION]
> **Physical Hardware Hold:** Do **not** flash the ESP32 or energize any physical actuator until the damaged component and all wiring have been physically inspected and verified with a multimeter against [HARDWARE_CONNECTIONS.md §5](HARDWARE_CONNECTIONS.md) and [SAFETY_CHECKLIST.md](SAFETY_CHECKLIST.md).
>
> No physical ESP32 was flashed, erased, or tested in this run. Firebase billing was **not** enabled and security rules were **not** weakened.

---

## 1. Software & Live-Cloud Verification (Performed)

| # | Area | Command / Check | Result | Notes |
|---|---|---|---|---|
| 1a | **Live Firebase RTDB locked check** | `GET /.json`, `/roles.json`, `/devices/w2w-esp32-01.json` on `https://smart-waste-to-wealth-default-rtdb.firebaseio.com` | **PASS (HTTP 401 ×3)** | Unauthenticated reads denied (locked default-deny rules live) |
| 1b | **Live Firebase Auth endpoint probe** | `POST identitytoolkit.googleapis.com/v1/accounts:signInWithPassword` (nonexistent dummy probe) | **PASS (HTTP 400 `INVALID_LOGIN_CREDENTIALS`)** | Confirms Email/Password provider is enabled and Web API key is accepted (no real credentials used) |
| 1c | **Live provisioned UIDs & live auth/RBAC** | `Firebase/scripts/verify_live_auth.ps1` (2026-12-24; Admin, Operator, ESP32) | **PASS (13 / 13)** | `/roles`: `Ok9wF6z41DV5Zh7LdFDGlpVMIMQ2`=`admin` (4/4 PASS, replaced deleted `Za38DJAGj3XclKtOpiS0yDYOrxl1`), `MRyqlV9rSZUaNogfnKpp7pdQfDK2`=`operator` (5/5 PASS); `/deviceAccounts`: `w2w-esp32-01`=`GSMQAKRO23Rt1kRUXhQmKGTzNgi2` (4/4 PASS) |
| 1d | **RTDB security rules emulator suite** | `npx --yes firebase-tools@15 emulators:exec --only database --project demo-w2w "npm test"` (OpenJDK 21) | **PASS (19 / 19, 0 fail)** | Rules-sync, default-deny, role/device isolation, command schema/TTL/priority/dup/multi-operator conflict, `desiredState`, ack cleanup |
| 2a | **Flutter formatting** | `dart format --output=none --set-exit-if-changed lib test` | **PASS (56 files, 0 changed)** | Flutter 3.50.2 / Dart 3.14.2 |
| 2b | **Flutter static analysis** | `flutter analyze` | **PASS (0 issues found)** | Ran in 4.8 s |
| 2c | **Flutter unit, repo & widget tests** | `flutter test --reporter compact` | **PASS (23 / 23)** | Shared Python HMAC vector match, Auth error/refresh (`MockClient`), cloud PUT envelope, local 409 resync, `CONFLICT_CONTROL_LEASE`, liveness, pending timeout, SSE parser, `UpdateService` semver/asset selection, Emergency flow, Login + 8 shell screens overflow checks at `360×640`, `640×360`, `1280×800` |
| 3a | **ESP32 host C++ unit tests** | `Tests/firmware_host/build_and_run.ps1` (MSVC 2022 `/std:c++17 /W4`) | **PASS (12 / 12)** | Command schema, expired/pre-boot discard, dup ring, emergency latch/reset, `ALL_ON` partial power budget, lease conflict, failsafe & no auto-restart, gas/temp hysteresis & faults, turbidity sim, settings/display clamping, crash-loop safe mode, HMAC vector match |
| 3b | **ESP32 compile — `esp32_main` (NO upload)** | `pio run -e esp32_main` (`espressif32@6.9.0`, Arduino 2.0.17) | **PASS (0 errors)** | RAM `20.5%` (67,132 / 327,680 B), Flash `86.6%` (1,135,629 / 1,310,720 B) |
| 3c | **ESP32 compile — `esp32_spec_provisional` (NO upload)** | `pio run -e esp32_spec_provisional` | **PASS (0 errors)** | RAM `20.5%` (67,132 / 327,680 B), Flash `86.6%` (1,135,629 / 1,310,720 B) |
| 4a | **Android Release APK build** | `flutter build apk --release --dart-define-from-file=dart_defines.json` | **PASS (`APK_EXIT=0`)** | `56,318,287` B (`53.7 MB`); debug-signed fallback (no `key.properties`); built with hidden Firebase config UI, new launcher icons, Buzzer ON/OFF, Connectivity selector, polished Quick Actions |
| 4b | **Windows Release EXE/ZIP build & smoke test** | `flutter build windows --release --dart-define-from-file=dart_defines.json` | **PASS (`WIN_EXIT=0`)** | `smart_waste_to_wealth.exe` stayed alive 3 s (`WIN_SMOKE_ALIVE=True`, `PID 24116`, working set `173.8 MB`), then stopped cleanly |
| 6 | **Secret hygiene & `.gitignore` audit** | Recursive PowerShell scan for API keys, private keys, keystores, service accounts | **CLEAN** | Tracked source files contain **zero** API keys, passwords, private keys, or service-account JSONs. Only gitignored local files exist: `ESP32_Firmware/include/secrets.h` (Wi-Fi + ESP32 email/pass still blank) and `Flutter_App/dart_defines.json`. Hit at `Documentation/FIREBASE_SETUP.md:11` is prose warning only |
| 7a | **GitHub Actions workflow check** | Static check of `.github/workflows/release.yml` (`6,201` B) | **PASS** | `release` job present, secrets passed safely via `env:`, `vars.W2W_DEVICE_ID` used on both Android & Windows, asset names match `UpdateService` (`.apk` / `-windows-x64.zip`) |
| 7b | **Live GitHub Releases API check** | `GET https://api.github.com/repos/chittixninja441-a11y/Smart-Water-to-Wealth/releases/latest` | **HTTP 404 (Expected)** | Repository has not been pushed / no release published yet (or repo is private) |

---

## 2. Final Release Artifacts (`Releases/` · `Releases/SHA256SUMS.txt`)

| Artifact Path | File Size | SHA-256 Checksum |
|---|---:|---|
| `Releases/Firmware/bootloader.bin` | `17,536` B | `3d234a7471f67b013686dabd4dee7c1fa915c9928463616a94bc9297acf1abf8` |
| `Releases/Firmware/partitions.bin` | `3,072` B | `148b959cbff1c38aa8e1d5c0ba9d612c54997b945e56a63f41223eef650653a1` |
| `Releases/Firmware/firmware.bin` | `1,142,208` B | `fa945a527d6d4afb325ce4d8ae8d940051ad119e5b3d9e63111611aee042531d` |
| `Releases/Android/SmartWasteToWealth-v4.0.0.apk` | `56,318,287` B (53.7 MB) | `03f89c74798ce823d7b60de86f53f2837eeef4f8c3b3d86ea54cd0713d8e065e` |
| `Releases/Windows/SmartWasteToWealth-v4.0.0-windows-x64.zip` | `13,773,499` B (13.1 MB) | `706a33f3037d38d0e08622a0d4074247554b4b113e198c18546a40a77d381f18` |
| `Releases/Windows/SmartWasteToWealth-v4.0.0-windows-x64/smart_waste_to_wealth.exe` | `172,544` B | *(inside unpacked folder & ZIP above)* |

*(Note: `Releases/Firmware/firmware.bin` was compiled locally with `ESP32_Firmware/include/secrets.h` present — `DEFAULT_FB_API_KEY` and `DEFAULT_FB_DB_URL` seeded; Wi-Fi SSID/pass and ESP32 Auth email/pass remain blank. `Releases/` is gitignored.)*

---

## 3. Changes & Bug Fixes Included in Final Build
- **ESP32 Firmware:**
  - Fixed `CloudManager::processAcks()` so failed ACK PUTs are retried (up to 4 attempts) instead of deleting the cloud command and causing `COMMAND_TIMEOUT`.
  - Fixed `CloudManager::pushDirtyNodes()` so failed node PUTs re-mark dirty flags instead of silently dropping updates.
  - Fixed `ConfigManager::loadLocked()` to strip trailing `/` from `databaseUrl`.
  - Extended `SILENCE_BUZZER` in `protocol_logic.cpp` and `command_processor.cpp` to accept `durationS: 0` (immediate unmute / Buzzer ON) alongside `10..300` (temporary mute); `E-STOP` still automatically unmutes.
- **Flutter App:**
  - Fixed `LocalLanClient` concurrent request counter race via serialized `_requestLock`.
  - Fixed `CloudDeviceRepository` per-stream SSE reconnect/error tracking and preserved motor `speed` in `desiredState` patches.
  - Fixed `LocalDeviceRepository` `DEVICE_OFFLINE` alert overwriting user acknowledgements every poll tick.
  - Fixed `UpdateService` sending `If-None-Match` ETag when cached release JSON is missing.
  - Fixed `atlstr.h` Windows compat shim buffer sizing to explicitly include NUL terminator during Win32 conversion.
  - Fixed `DashboardScreen` 13 px horizontal overflow at `360×640` (`_ConnectivityModeBar` header converted from `Row` to `Wrap`).
  - Applied custom **Smart Waste-to-Wealth** app logo across Android `mipmap-*` (48–192 px) and Windows `app_icon.ico` (16–256 px).
  - Hidden raw Firebase configuration fields from public UI by default (`SHOW_FIREBASE_CONFIG=false`).
  - Redesigned **Quick Actions** into uniform color-coded action tiles, added **Connectivity** mode selector (**Hybrid / Local Wi-Fi / Firebase**) on Dashboard + tappable top-bar chip, and added **Buzzer Alarm Control** (`ON/Unmute`, `Mute 30s/2m`, `OFF 5m`) in **Controls**.
- **CI/CD (`.github/workflows/release.yml`):**
  - Stripped CRLF when parsing `pubspec.yaml` version; moved `FIREBASE_API_KEY`, `FIREBASE_DB_URL`, and `W2W_DEVICE_ID` into `env:` on both Android and Windows jobs (previously hardcoded on Windows).

---

## 4. Physical Hardware Verification & Unperformed Tests (NOT PASSED / PENDING)

These items were **NOT performed** and must **NOT** be treated as verified:
- **Physical hardware inspection (MANDATORY FIRST):** Inspect the damaged component and all wiring (continuity, rail isolation, 2N2222A pinouts, relay idle OFF, L298N jumpers, motor current/stall current, MQ-2 divider < 3.3 V, pump rating).
- **ESP32 flashing & on-device testing:** Boot, GPIO 14 pulse check, 2N2222A polarity, relay/buzzer switching, MQ-2 warm-up/linearity, DHT11 readings, OLED SH1106/SSD1306 rendering, live TLS handshake + peak heap, crash-loop safe mode.
- **Live authenticated end-to-end cloud test:** Sign in with real admin/operator/ESP32 passwords (not shared with agent), issue real commands, verify live acks, SSE updates, and offline failsafe.
- **Live LAN pairing & control test:** UDP 4210 discovery, SoftAP `W2W-Setup-XXXX`, challenge-response pairing, replay protection, and provisioning on physical hardware.
- **Android physical phone install & Windows visual check:** APK installed on real device, production release keystore signing (`key.properties`), and visual inspection of the running Windows UI.
- **GitHub push & live Actions release run:** Pushing to `chittixninja441-a11y/Smart-Water-to-Wealth`, adding GitHub Secrets, verifying public visibility for unauthenticated update checks, and testing live in-app update banner.

---

## 5. Pending Owner Action Checklist
1. Inspect and repair/replace the damaged component and complete [HARDWARE_CONNECTIONS.md §5](HARDWARE_CONNECTIONS.md) + [SAFETY_CHECKLIST.md](SAFETY_CHECKLIST.md).
2. In **Firebase Console → Authentication → Settings**, disable public **Enable create (sign-up)**; in **Google Cloud Console**, restrict the Web API key to **Identity Toolkit API, Token Service API, and Realtime Database API**.
3. Fill Wi-Fi SSID/password and the ESP32 device Auth email/password into [ESP32_Firmware/include/secrets.h](file:///e:/Smart-Waste-to-Wealth-system/ESP32_Firmware/include/secrets.h) (or provision via Serial / Local Wi-Fi Mode after inspection).
4. Keep `HW_POWER_BUDGET_VERIFIED=0` until motor running/stall currents are measured or a ≥ 12 V 5 A supply is fitted.
5. Push repository manually to GitHub, add `FIREBASE_API_KEY`, `FIREBASE_DB_URL`, and optional `ANDROID_KEYSTORE_BASE64` secrets, and verify repository visibility for in-app update checks ([GITHUB_ACTIONS_UPDATES.md](GITHUB_ACTIONS_UPDATES.md)).
6. Only **after** hardware inspection passes, flash using [Releases/Firmware/FLASHING.md](../Releases/Firmware/FLASHING.md) and execute the exhibition-day test table in [SAFETY_CHECKLIST.md](SAFETY_CHECKLIST.md).
