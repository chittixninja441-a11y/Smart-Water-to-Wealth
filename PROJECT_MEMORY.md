# PROJECT_MEMORY — Smart Waste-to-Wealth (v4.0)

> Read this file, `Documentation/DATABASE_SCHEMA.md`, and `Documentation/HARDWARE_CONNECTIONS.md` before modifying firmware, rules, or app code. Never overwrite confirmed wiring with assumptions or claim physical hardware testing without evidence.

Last updated: 2026-12-23

## 1. Identity & Scope
- **Project:** Smart Waste-to-Wealth v4.0 (5-stage IoT science-exhibition model).
- **Branding:** Developed by **Code with Akki** · LCIT College of Commerce & Science, Department of Chemistry (M.Sc. Chemistry, 3rd Semester).
- **GitHub update repo:** `chittixninja441-a11y/Smart-Water-to-Wealth` (used by `.github/workflows/release.yml` and Flutter `UpdateService`).
- **Workspace:** `e:\Smart-Waste-to-Wealth-system` (created fresh on 2026-12-23; prior versions under `E:\Smart Waste-to-Wealth-3.0` were read-only references and never modified).

## 2. Architecture Decisions
- **Contract-first:** `Documentation/DATABASE_SCHEMA.md` governs ESP32 firmware, Flutter app, and Firebase RTDB rules.
- **Firebase Spark (free plan) only:** No Cloud Functions, no billing. Auth via Email/Password + separate ESP32 device UID in `/deviceAccounts/{deviceId}`. Human roles in `/roles/{uid}` (`admin`, `operator`, `viewer`).
- **Cross-platform Flutter Firebase access:** REST + SSE streaming on **both** Android and Windows (native Firebase Windows support unsuitable for release builds).
- **TLS on ESP32:** `WiFiClientSecure` pinned to bundled Google Trust Services roots (`ESP32_Firmware/include/root_ca.h`); zero `setInsecure()` calls.
- **Local LAN control:** Synchronous core `WebServer` (port 80) + UDP discovery (`4210`) + HMAC-SHA256 challenge-response pairing (`PIN` never transmitted) + monotonic replay counter. Shared test vectors at `Tests/hmac_test_vectors.json`.
- **Single command path:** Both cloud and local commands go through `CommandProcessor` (validation, dup ring 64, expiry, pre-boot discard, control lease, emergency priority). Device never reconciles to `desiredState`.
- **Windows ATL compatibility:** Local `E:\VSBuildTools` lacks `<atlstr.h>` needed by `flutter_secure_storage_windows` 4.2.2. Resolved cleanly with conditional shim `Flutter_App/windows/compat/atlstr/atlstr.h` (real ATL used automatically on machines/CI that have it).
- **Firebase emulator tooling:** Global `firebase-tools@16.0.1` requires JDK 25+, while local JDK is OpenJDK 21 (`E:\AndroidDev\jdk-21`). Emulator tests run cleanly with `npx --yes firebase-tools@15`.

## 3. Confirmed vs Pending Hardware
- **Active pin profile (`OWNER_2026_12`):** `ENA=25, IN1=26, IN2=27, IN3=14, IN4=13, ENB=33, RELAY_IN1=18, RELAY_IN2=19, MQ2_AO=35, DHT11=4, BUZZER=23, SDA=21, SCL=22`. Alternative profile `PIN_PROFILE_SPEC_PROVISIONAL` also compiles cleanly.
- **Wiring / physical measurements:** ❌ NOT VERIFIED. Keep `HW_POWER_BUDGET_VERIFIED=0` (simultaneous Stage 1 + Stage 4 blocked) until motor running/stall currents are measured or a ≥ 12 V 5 A supply is fitted.
- **MQ-2 divider:** Recommended 10 kΩ / 10 kΩ (`MQ2_DIVIDER_RATIO=2.0`, max 2.5 V). Buzzer uses 2N2222A NPN interface (do NOT use a 10k/15k divider).
- **Security note on ESP32 NVS:** `ConfigManager` stores salted SHA-256 (`pin_salt`/`pin_hash`) plus raw `pin_hmac` in NVS because §4.1 computes `HMAC_SHA256(key = PIN, ...)`. Enable ESP32 Flash/NVS Encryption for production hardening.

## 4. Consolidated Status (2026-12-23 — Final Build)
| Area | Status | Evidence |
|---|---|---|
| Live Firebase (`smart-waste-to-wealth`) | **PROVISIONED, LOCKED & VERIFIED** | Unauth reads `HTTP 401`; Auth probe `HTTP 400 INVALID_LOGIN_CREDENTIALS`; 3 UIDs verified via `database:get`; 19/19 emulator tests PASS; **no billing** |
| Local gitignored configs | **CREATED & GITIGNORED** | `Firebase/.firebaserc`, `ESP32_Firmware/include/secrets.h` (Wi-Fi & ESP32 email/pass blank), `Flutter_App/dart_defines.json` |
| ESP32 firmware (`esp32_main`, `esp32_spec_provisional`) | **COMPILED (0 errors, NO upload)** | RAM `20.5%`, Flash `86.6%`; `12/12` host C++ tests PASS; `Releases/Firmware/` |
| Flutter analyze, format & tests | **PASS (0 issues, 0 diffs, 23/23)** | Incl. `360×640` overflow fix, shared HMAC vectors, E-stop |
| Android Release APK | **BUILT (`53.7 MB`)** | `Releases/Android/SmartWasteToWealth-v4.0.0.apk` (`--dart-define-from-file=dart_defines.json`, debug-signed fallback, custom logo) |
| Windows x64 Release EXE/ZIP | **BUILT (`13.1 MB ZIP`)** | `Releases/Windows/SmartWasteToWealth-v4.0.0-windows-x64.zip` (smoke launch OK: `PID 24116`, custom `.ico`) |
| GitHub Actions CI/CD | **VALIDATED (not pushed yet)** | `.github/workflows/release.yml`; `/releases/latest` returns `HTTP 404` until pushed/released |
| Physical hardware / damaged component | **HOLD — NOT TESTED** | Inspect damaged component & wiring before flashing or energizing hardware |

See [Documentation/FINAL_TEST_REPORT.md](Documentation/FINAL_TEST_REPORT.md), [Documentation/DEPLOYMENT_REPORT.md](Documentation/DEPLOYMENT_REPORT.md), and [Releases/SHA256SUMS.txt](Releases/SHA256SUMS.txt).

## 5. Phase 2 Deployment Preparation (2026-12-23)
- **Verified live unauth RTDB write-deny:** `PUT /roles/probe.json` & `PUT /devices/.../commands/...` → **HTTP 401**.
- **Permanent Android release signing completed (2026-12-24):** Keystore at `E:\AKKI-Release-Keys\smart-waste-to-wealth-release.jks` (alias `w2w-release`) + gitignored `Flutter_App/android/key.properties`. Signed APK rebuilt (`56,318,287` B, SHA-256 `9485c59d68093447ddbce1af9d75b63534f53a8536d129f600528f9639be8f71`, signer `CN=Code with Akki`, cert SHA-256 `ef74bd8cb3195ee0f683d6afe8f0695a51418cf387f01d98cca9be1ea778aabb`).
- **Live auth verifier created:** `Firebase/scripts/verify_live_auth.ps1` (SecureString prompts, zero passwords stored/printed).
- **GitHub release staged locally (NOT published):** `Releases/RELEASE_NOTES_v4.0.0.md` + `Releases/release_manifest_v4.0.0.json`; workspace `.git` not initialized yet; GitHub API returned `HTTP 404` for `chittixninja441-a11y/Smart-Water-to-Wealth`.
- **Guides added:** `Documentation/ESP32_CONFIG_AND_FLASHING_GUIDE.md`, `Documentation/COMPONENT_TESTING_CHECKLIST.md`, `Releases/Firmware/FLASHING.md` hash updated.
- **Live Firebase Auth & RBAC verified (2026-12-24):** `Firebase/scripts/verify_live_auth.ps1` passed **13 / 13** live checks across Admin (`Ok9wF6z41DV5Zh7LdFDGlpVMIMQ2`), Operator (`MRyqlV9rSZUaNogfnKpp7pdQfDK2`), and ESP32 Device (`GSMQAKRO23Rt1kRUXhQmKGTzNgi2`). Public sign-up disabled (`Enable create` OFF), `Email enumeration protection` ON, GCP Web API key restricted (`Identity Toolkit`, `Token Service`, `RTDB Management`). Note: earlier admin UID `Za38DJAGj3XclKtOpiS0yDYOrxl1` also exists in `/roles`; remove it if obsolete.
- **Safety holds intact:** `HW_POWER_BUDGET_VERIFIED=0`; damaged component inspection required before any flashing or power-up; Firebase Spark free plan only (no billing).
