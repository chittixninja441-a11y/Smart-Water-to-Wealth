# Smart Waste-to-Wealth v4.0.0

**Developed by Code with Akki** · LCIT College of Commerce & Science, Department of Chemistry (M.Sc. Chemistry, 3rd Semester)

> **Draft release — DO NOT PUBLISH until owner approval.**
>
> **Physical hardware safety hold:** Do not flash the ESP32 or energize any physical actuators until the damaged component and all wiring have been inspected and verified (`Documentation/COMPONENT_TESTING_CHECKLIST.md`, `Documentation/SAFETY_CHECKLIST.md`). Simultaneous Stage 1 + Stage 4 motor operation remains locked (`HW_POWER_BUDGET_VERIFIED=0`).

## Highlights
- **Five-stage IoT system** combining ESP32 C++17 / PlatformIO firmware, Flutter Android & Windows desktop app, Firebase Realtime Database + Auth (Spark free plan), and offline authenticated Local Wi-Fi control.
- **Live Firebase connected (`smart-waste-to-wealth`)**: default-deny RTDB rules deployed (`HTTP 401` verified), Email/Password Auth active, admin/operator roles and ESP32 device account provisioned and isolated.
- **Custom Smart Waste-to-Wealth app icon** installed across Android launcher mipmaps and Windows multi-resolution `app_icon.ico`.
- **Connectivity & UX upgrades**: one-tap **Hybrid / Local Wi-Fi / Firebase** selector on Dashboard and top-bar chip; redesigned uniform **Quick Actions** tiles; **Buzzer Alarm Control** (`ON/Unmute`, `Mute 30s/2m`, `OFF 5m`) in Controls; raw Firebase configuration hidden from public UI (`SHOW_FIREBASE_CONFIG=false`).
- **In-app GitHub Release updates**: Android & Windows apps poll `/releases/latest` at startup and every 6 h with ETag caching and offer direct platform-matched downloads (`.apk` / `-windows-x64.zip`).
- **Security & reliability fixes**: ESP32 ACK upload retry queue + dirty-flag re-marking, trailing-slash stripping, Flutter LAN HMAC counter serialization, per-stream SSE reconnect tracking, `desiredState` speed preservation, `DEVICE_OFFLINE` ack preservation, `UpdateService` ETag cache guard, `DashboardScreen` `360×640` overflow fix, and CI `env:` secret safety.

## Release Assets (Local Pre-Release Stage)

| Asset | Size | SHA-256 |
|---|---:|---|
| `SmartWasteToWealth-v4.0.0.apk` *(signed: `CN=Code with Akki`, cert SHA-256 `ef74bd8c...`)* | `56,318,287` B (`53.7 MB`) | `9485c59d68093447ddbce1af9d75b63534f53a8536d129f600528f9639be8f71` |
| `SmartWasteToWealth-v4.0.0-windows-x64.zip` | `13,773,499` B (`13.1 MB`) | `706a33f3037d38d0e08622a0d4074247554b4b113e198c18546a40a77d381f18` |
| `firmware.bin` *(rename to `w2w-firmware-v4.0.0.bin` on release upload)* | `1,142,208` B | `fa945a527d6d4afb325ce4d8ae8d940051ad119e5b3d9e63111611aee042531d` |
| `bootloader.bin` | `17,536` B | `3d234a7471f67b013686dabd4dee7c1fa915c9928463616a94bc9297acf1abf8` |
| `partitions.bin` | `3,072` B | `148b959cbff1c38aa8e1d5c0ba9d612c54997b945e56a63f41223eef650653a1` |

## Verification Summary
- ESP32 host unit tests: **12 / 12 PASS** · Firmware compile (`esp32_main` & `esp32_spec_provisional`): **0 errors** (no upload)
- Firebase RTDB rules emulator: **19 / 19 PASS** · Live unauth read/write checks: **HTTP 401**
- Flutter format/analyze: **0 diffs / 0 issues** · Flutter tests: **23 / 23 PASS**
- Windows x64 smoke launch: **PASS** (`PID 24116`, `173.8 MB` WS)
- Physical hardware, real phone install, and live authenticated password login: **NOT PERFORMED** (see `Documentation/FINAL_TEST_REPORT.md` & `Documentation/DEPLOYMENT_REPORT.md`).

## Safety Notice
Educational exhibition model only. MQ-2 reports raw ADC/voltage (no calibrated ppm); turbidity is simulated (`SIMULATION`); remote emergency stop does not replace a physical emergency power cutoff switch.
