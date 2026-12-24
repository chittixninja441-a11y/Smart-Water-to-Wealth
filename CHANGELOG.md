# CHANGELOG — Smart Waste-to-Wealth

All notable changes to this project are documented here.

## [4.0.0] — 2026-12-23

Initial complete cloud + local hybrid architecture built by **Code with Akki** for LCIT College of Commerce & Science, Department of Chemistry (M.Sc. Chemistry, 3rd Semester).

### Added
- **Unified Schema & Protocol** (`Documentation/DATABASE_SCHEMA.md`): single contract for ESP32 firmware, Flutter app, and Firebase RTDB rules (`meta`, `telemetry/latest` + bounded `history` ring, `desiredState`, `reportedState`, `commands`, `acknowledgements`, `alerts`, `settings`, `display`, `heartbeat`, `emergency`), command validation order, control lease, and authenticated LAN protocol (challenge-response pairing, HMAC-SHA256 signing, replay counter, UDP discovery port 4210).
- **ESP32 Firmware (`ESP32_Firmware/`)**: modular C++17 / PlatformIO architecture (`espressif32@6.9.0`, Arduino core 2.0.x) with active owner pin profile `OWNER_2026_12` and alternative `PIN_PROFILE_SPEC_PROVISIONAL`, 2N2222A logic inversion defaults, TLS verification via bundled Google Trust Services root CAs (`root_ca.h`), core-0 Firebase REST task, synchronous local LAN WebServer + UDP discovery, non-blocking safety/alarm/OLED/motor/relay/sensor managers, crash-loop safe mode, and host-side unit tests + shared HMAC test vectors (`Tests/hmac_test_vectors.json`).
- **Firebase Backend (`Firebase/`)**: generated default-deny RTDB rules (`tools/build_rules.js` → `database.rules.json`), emulator configuration, example seed, provisioning/deploy PowerShell helpers, and automated rules test suite.
- **Flutter Android & Windows App (`Flutter_App/`)**: Riverpod 3.x + Material 3 scientific dark dashboard using a shared `DeviceRepository` across Firebase REST/SSE (`CloudDeviceRepository`), authenticated local LAN (`LocalDeviceRepository`), and `HybridDeviceRepository`; 9 responsive screens (Login, Dashboard, Controls, Live Monitoring with 4 real-time charts, Alerts, Emergency, OLED Settings with 128×64 preview, Settings, About), plus in-app GitHub Release update notifications.
- **GitHub Actions CI/CD (`.github/workflows/release.yml`)**: automated test, Android APK, Windows x64 ZIP, ESP32 firmware build, SHA-256 checksums, and GitHub Release publishing triggered by version bump on `main` or `v*.*.*` tag push.
- **Documentation**: `HARDWARE_CONNECTIONS.md` (wiring, star ground, resistor & capacitor BOM answering what resistors are needed, 12 V 2 A limitation, pre-power checklist), `SAFETY_CHECKLIST.md`, `FIREBASE_SETUP.md`, `GITHUB_ACTIONS_UPDATES.md`, `TROUBLESHOOTING.md`, and build/test reports.

### Updated (Final Production Build — 2026-12-23)
- **Live Firebase connected & verified (`smart-waste-to-wealth`):** RTDB security rules deployed (default-deny verified `HTTP 401`), Email/Password auth endpoint probed (`HTTP 400 INVALID_LOGIN_CREDENTIALS`), and all 3 UIDs provisioned/verified (`/roles` admin & operator, `/deviceAccounts/w2w-esp32-01`). Local gitignored `Firebase/.firebaserc`, `ESP32_Firmware/include/secrets.h`, and `Flutter_App/dart_defines.json` configured.
- **Custom App Icon & UI Polish:** Generated Smart Waste-to-Wealth flask/leaf/IoT logo and installed across Android `mipmap-*` (48–192 px) and Windows `app_icon.ico` (16–256 px). Hidden raw Firebase config fields behind `SHOW_FIREBASE_CONFIG=false`. Redesigned Dashboard Quick Actions into uniform action tiles. Added one-tap Connectivity mode selector (**Hybrid / Local Wi-Fi / Firebase**) on Dashboard and tappable top-bar chip. Added **Buzzer Alarm Control** (`ON/Unmute`, `Mute 30s/2m`, `OFF 5m`) in Controls (`SILENCE_BUZZER` extended to accept `durationS: 0` unmute in firmware).
- **Bug Fixes:** ESP32 ACK retry queue and dirty-flag re-marking on failed PUTs, trailing-slash stripping in `ConfigManager::loadLocked()`, Flutter `LocalLanClient` counter serialization lock, per-stream SSE state tracking, `desiredState` preserving motor speed, `LocalDeviceRepository` preserving `DEVICE_OFFLINE` acknowledgement, `UpdateService` ETag cache guard, `atlstr.h` NUL-terminated buffer resize, `DashboardScreen` `360×640` overflow fix, and CI `env:` secret safety + `vars.W2W_DEVICE_ID` on Windows.

### Safety & Verification Notes
- **Physical hardware hold:** Do not flash ESP32 or energize physical hardware until the damaged component and wiring are inspected.
- No physical ESP32 flashing, physical hardware testing, billing enablement, or git push was performed.
- Simultaneous Stage 1 + Stage 4 motor operation remains locked (`HW_POWER_BUDGET_VERIFIED=0`) pending motor current measurement or a higher-current 12 V supply.
- MQ-2 reports raw ADC / voltage only (no calibrated ppm); turbidity is clearly labelled `SIMULATION`.
- Remote emergency stop does not replace a physical power cutoff switch.
