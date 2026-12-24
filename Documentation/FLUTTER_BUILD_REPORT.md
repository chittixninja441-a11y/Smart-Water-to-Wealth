# Flutter Build Report — Smart Waste-to-Wealth v4.0.0

- **Date:** 2026-12-23
- **App version:** `4.0.0+1` (`Flutter_App/pubspec.yaml`)
- **Branding:** Developed by Code with Akki — LCIT College of Commerce & Science, Bilaspur (C.G.), Department of Chemistry, M.Sc. Chemistry 3rd Semester
- **Toolchain:** Flutter `3.50.2` (stable) / Dart `3.14.2`, Android SDK 36, JDK 21, VS Build Tools 2022 (`E:\VSBuildTools`)

## 1. Resolved Direct Dependencies (`Flutter_App/pubspec.lock`)

| Package | Resolved Version |
|---|---|
| `material_ui` | `1.14.0` |
| `flutter_riverpod` | `3.5.0` |
| `http` | `1.7.0` |
| `fl_chart` | `1.3.2` |
| `flutter_secure_storage` | `11.2.0` (`flutter_secure_storage_windows` `4.2.2`) |
| `shared_preferences` | `2.5.6` |
| `crypto` | `3.0.8` |
| `package_info_plus` | `10.2.2` |
| `url_launcher` | `6.3.3` |
| `cupertino_icons` | `1.0.9` |
| `flutter_lints` (dev) | `6.0.0` |

## 2. Verification Commands & Results

| Step | Command | Result |
|---|---|---|
| Dependencies | `flutter pub get` | Passed (0 errors; 4 transitive/indirect packages have newer major versions outside constraints) |
| Format | `dart format --output=none --set-exit-if-changed lib test` | Passed (`Formatted 56 files (0 changed) in 0.55 seconds`) |
| Static Analysis | `flutter analyze` | Passed (**0 issues found**, `2.8s`) |
| Automated Tests | `flutter test --reporter expanded` | Passed (**23 / 23 tests passed**) |
| Android Build | `flutter build apk --release` | Passed (`861.8s`, tree-shook Material/Cupertino icons) |
| Windows Build | `flutter build windows --release` | Passed (`18.3s` after adding conditional Win32 `<atlstr.h>` fallback shim) |
| Windows Smoke Launch | `Start-Process smart_waste_to_wealth.exe` (3 s check, then stopped) | Passed (`WIN_SMOKE_ALIVE=True`, PID `23136`, working set `170.5 MB`) |

### Test Breakdown (23 passed)
- `test/protocol_and_crypto_test.dart` (11 tests):
  - HMAC-SHA256 pairing proof, session key, and request signature verified against `Tests/hmac_test_vectors.json` (exact match).
  - Command ID regex & uniqueness (`c<epochMs>-<8 hex>` using `Random.secure`).
  - `CommandAck` parsing (`CONFLICT_CONTROL_LEASE`, `PARTIAL`, `POWER_BUDGET_UNVERIFIED`).
  - OLED text validation (`<= 63` printable ASCII).
  - `LivenessEvaluator` state machine (first read cached → seq change live → 10–30 s stale → > 30 s offline).
  - `PendingCommandTracker` ack resolution and `COMMAND_TIMEOUT` app-side alert.
  - `SseParser` (`put`, `patch`, `keep-alive`, `auth_revoked`, chunked CRLF splits).
  - Semantic version comparison & platform asset selection (`.apk` / `-windows-x64.zip`).
  - `DeviceSettings` validation bounds (including admin-only `failsafeTimeoutS == 0`).
- `test/repository_and_network_test.dart` (5 tests):
  - `FirebaseAuthClient` error mapping (`EMAIL_NOT_FOUND`, `INVALID_PASSWORD`, `INVALID_LOGIN_CREDENTIALS`, `USER_DISABLED`, `TOO_MANY_ATTEMPTS_TRY_LATER`).
  - Sign-in, `/roles/{uid}.json` role read, and `securetoken.googleapis.com/v1/token` refresh token flow.
  - `CloudDeviceRepository` command PUT envelope (`createdAt: {".sv":"timestamp"}`, `sender`, `senderRole`, `source: "cloud"`, `deviceId`, `ttlMs: 20000`, `priority: 10` for `EMERGENCY_STOP`) + informational `desiredState` PATCH.
  - `LocalLanClient` pairing (verifies PIN is never transmitted in request body and derived proof matches).
  - `LocalLanClient` HTTP `409` counter resync retry-once flow and `CONFLICT_CONTROL_LEASE` surfacing.
- `test/widget_test.dart` (7 tests):
  - Emergency flow: big stop button → confirm dialog → `EMERGENCY_STOP` command (priority 10) → latched banner → rearm dialog disabled until literal `RESET` typed → `EMERGENCY_RESET` with `confirm: "RESET-EMERGENCY"`.
  - Overflow/exception checks across `LoginScreen` and all 8 shell tabs (`Dashboard`, `Controls`, `Monitor`, `Alerts`, `Emergency`, `OLED`, `Settings`, `About`) at `360×640` portrait, `640×360` landscape, and `1280×800` desktop.

## 3. Release Artifacts & Checksums (`Releases/SHA256SUMS_APP.txt`)

| Artifact | Path | Size | SHA-256 |
|---|---|---|---|
| Android APK (debug-signed fallback) | `Releases/Android/SmartWasteToWealth-v4.0.0.apk` | `55,214,049` bytes (52.7 MB) | `a2924e3bbccc7d6d0397aa1adfe888e1f9251214933ea8c4be9543ea9bd0ce55` |
| Windows x64 Portable Zip | `Releases/Windows/SmartWasteToWealth-v4.0.0-windows-x64.zip` | `12,708,147` bytes (12.1 MB) | `6bae91f132b27117e46506069d1c0f8531d1ec95ba80d6b7bc9fa98f98041699` |
| Windows x64 Executable | `Releases/Windows/SmartWasteToWealth-v4.0.0-windows-x64/smart_waste_to_wealth.exe` | `92,160` bytes | `c9c5fecf2d0dc35d1fb352c5250c300af273b9360bfb3f66deaf4da6aaa59041` |

`Releases/Windows/SmartWasteToWealth-v4.0.0-windows-x64/` contains the full Release bundle (`data/`, `flutter_windows.dll`, `flutter_secure_storage_windows_plugin.dll`, `url_launcher_windows_plugin.dll`, `dartjni.dll`, `smart_waste_to_wealth.exe`).

`Releases/SHA256SUMS_APP.txt` was written separately so it cannot clobber any firmware agent checksum file (`Releases/SHA256SUMS.txt`).

## 4. Notable Implementation & Build Notes

1. **Firebase REST on Both Platforms:** Native Firebase C++/Android SDKs were intentionally avoided because native Windows desktop support is unsuitable for release distribution. Both Android and Windows share one REST implementation (`FirebaseAuthClient` + `RtdbClient` SSE streaming).
2. **Android Signing & Cleartext Policy:**
   - `Flutter_App/android/app/build.gradle.kts` loads release signing from `Flutter_App/android/key.properties` when present (`storePassword`, `keyPassword`, `keyAlias`, `storeFile`) and falls back to debug signing otherwise. Local build used debug signing because no `key.properties` keystore exists in the workspace.
   - `android:usesCleartextTraffic="true"` is enabled strictly for local LAN HMAC-SHA256 signed HTTP traffic with the ESP32 (`http://<lan-ip>/api/*`). All Firebase cloud traffic and GitHub release checks use HTTPS.
   - Permissions added: `INTERNET`, `ACCESS_NETWORK_STATE`, `ACCESS_WIFI_STATE`, `CHANGE_WIFI_MULTICAST_STATE`.
3. **Windows Build Fix (`<atlstr.h>` fallback):** Local `E:\VSBuildTools` does not include the optional MSVC ATL component, causing `flutter_secure_storage_windows_plugin.cpp` (v4.2.2) to fail on `#include <atlstr.h>` (`CA2W`/`CW2A`). A minimal conditional Win32 shim was added at `Flutter_App/windows/compat/atlstr/atlstr.h` and wired via `check_include_file_cxx("atlstr.h", ...)` in `Flutter_App/windows/CMakeLists.txt`. No files in the pub cache were modified. Whenever real `<atlstr.h>` is installed (including GitHub Actions `windows-latest`), CMake uses the real Microsoft header automatically.
4. **Update Checker:** `UpdateService` polls `https://api.github.com/repos/chittixninja441-a11y/Smart-Water-to-Wealth/releases/latest` at startup and every 6 h (toggleable in Settings, with manual check button), respects `ETag`/`304` and rate limits (`403`/`429`), compares semantic versions, and selects `.apk` (Android) or `-windows-x64.zip` (Windows).
5. **Logo Asset:** Copied `Hardware/reference_assets/lcit_logo.png` to `Flutter_App/assets/images/lcit_logo.png` and registered `assets/images/` in `pubspec.yaml`.
6. **Dashboard Layout Fix Caught by Tests:** Wrapped the wide-screen `DashboardScreen` hero `Row` in `IntrinsicHeight` after the `1280×800` widget test caught an unbounded height assertion with `CrossAxisAlignment.stretch` inside `ListView`.
7. **Contract Deviations:** None against `Documentation/DATABASE_SCHEMA.md`. All command IDs, actions, ack codes, liveness thresholds, OLED bounds, and HMAC-SHA256 vectors match verbatim.

## 5. Honestly NOT Tested

- **No real Firebase project yet:** Live Identity Toolkit sign-in, token refresh, RTDB security rules enforcement, and long-running SSE reconnects were tested only against `MockClient` / unit tests, not against a live Firebase Realtime Database instance.
- **No physical ESP32 hardware:** UDP discovery (port 4210), SoftAP `192.168.4.1` connection, live pairing challenge-response, Wi-Fi/cloud provisioning endpoints, motor PWM ramp feel, OLED physical rendering, and real `heartbeat.seq` cadence were NOT tested against real hardware.
- **No physical Android device/emulator install:** `SmartWasteToWealth-v4.0.0.apk` was built and verified on disk, but NOT installed or runtime-tested on a physical Android phone or emulator (including `url_launcher`, `flutter_secure_storage` Android Keystore, and multicast UDP permissions).
- **No production Android release keystore:** Local APK is debug-signed (`key.properties` absent); in-place upgrades across machines/CI require configuring `ANDROID_KEYSTORE_BASE64` and related GitHub secrets.
- **No live GitHub Release endpoint test:** `UpdateService` version comparison and asset selection were unit-tested locally, not hit against an already-published `v4.0.0` GitHub Release.
- **Visual inspection of rendered Windows UI:** Windows smoke launch verified the process stays alive without crashing (`170.5 MB` working set), but no screenshot capture / human visual QA pass was executed on the running desktop window.
