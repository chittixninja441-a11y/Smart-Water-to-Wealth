# Smart Waste-to-Wealth v4.0

**Developed by Code with Akki** · LCIT College of Commerce & Science, Department of Chemistry (M.Sc. Chemistry, 3rd Semester)

Complete, exhibition-ready IoT system combining **ESP32 C++17 / PlatformIO firmware**, a **Flutter Android & Windows desktop application**, **Firebase Realtime Database + Authentication** (Spark free plan), **offline authenticated Local Wi-Fi control**, and **GitHub Actions CI/CD with in-app update notifications**.

> [!IMPORTANT]
> This is an **educational exhibition model**. MQ-2 and DHT11 readings/alarms are demonstration features (not calibrated ppm and not certified gas/fire safety systems). Turbidity is **simulated** (`source: "SIMULATION"`). Remote emergency stop depends on connectivity and does **not** replace a physical emergency power cutoff switch.

---

## Five-Stage Process Architecture

| Stage | Process | Hardware | Control / Notes |
|---|---|---|---|
| 1 | Waste Collection & Mixing | 12 V DC motor (L298N Ch. A) | Independent ON/OFF, soft-start PWM (`ENA=25, IN1=26, IN2=27`) |
| 2 | Biogas Monitoring | MQ-2 sensor (5 V ASUS adapter) | Always-on raw ADC/voltage monitoring via divider (`GPIO35`), configurable threshold & buzzer alarm (no ppm) |
| 3 | Water Purification | 5 V DC pump (Relay Ch. 1) | ON/OFF (`GPIO18` via 2N2222A) + **simulated** turbidity graph |
| 4 | Bioplastic Synthesis | 12 V DC motor (L298N Ch. B) | Independent ON/OFF, soft-start PWM (`ENB=33, IN3=14, IN4=13`); simultaneous run with Stage 1 blocked until `HW_POWER_BUDGET_VERIFIED=1` |
| 5 | Oven / Heat Simulation | LED + 220 Ω (Relay Ch. 2) + DHT11 | Heat **simulation only** (`GPIO19` via 2N2222A) + temp/humidity graphs (`GPIO4`) |

Display & alarm: 1.3" I2C OLED (`SH1106`/`SSD1306`, auto-detect `0x3C`/`0x3D`, `SDA=21, SCL=22`) and active-low buzzer (`GPIO23` via 2N2222A).

---

## Repository Structure

| Path | Description |
|---|---|
| [`ESP32_Firmware/`](ESP32_Firmware/README.md) | Modular C++17 PlatformIO firmware (`OWNER_2026_12` active + `SPEC_PROVISIONAL` profiles) |
| [`Flutter_App/`](Flutter_App/README.md) | Shared Android & Windows Flutter app (Riverpod 3, Material 3, Firebase REST/SSE + LAN HMAC) |
| [`Firebase/`](Firebase/) | Generated default-deny RTDB rules (`tools/build_rules.js`), emulator tests, provisioning & deploy scripts |
| [`Hardware/`](Hardware/) | Reference LCIT logo asset (`reference_assets/lcit_logo.png`) |
| [`Tests/`](Tests/) | Host C++ firmware unit tests (`firmware_host/`) & shared Python-generated `hmac_test_vectors.json` |
| [`Releases/`](Releases/) | Packaged local build artifacts + `SHA256SUMS.txt` (gitignored; published via GitHub Releases) |
| [`.github/workflows/release.yml`](.github/workflows/release.yml) | CI/CD build, test, APK/Windows/firmware packaging, and GitHub Release publishing |
| [`Documentation/`](Documentation/) | All architecture, wiring, safety, Firebase, CI/CD, troubleshooting, and test reports |

### Key Documents
- [DATABASE_SCHEMA.md](Documentation/DATABASE_SCHEMA.md) — Unified RTDB schema, command protocol, LAN HMAC API, and Spark bandwidth budget
- [HARDWARE_CONNECTIONS.md](Documentation/HARDWARE_CONNECTIONS.md) — Confirmed vs proposed pins, wiring diagrams, 2N2222A logic inversion, and full resistor/capacitor BOM
- [SAFETY_CHECKLIST.md](Documentation/SAFETY_CHECKLIST.md) — Pre-power and exhibition-day safety verification checklist
- [FIREBASE_SETUP.md](Documentation/FIREBASE_SETUP.md) — Step-by-step Spark-plan setup, account provisioning, rules deploy, and API key restrictions
- [GITHUB_ACTIONS_UPDATES.md](Documentation/GITHUB_ACTIONS_UPDATES.md) — How GitHub pushes automatically build & notify installed apps to update
- [TROUBLESHOOTING.md](Documentation/TROUBLESHOOTING.md) — Common ESP32, Firebase, and Flutter fixes
- [TEST_REPORT.md](Documentation/TEST_REPORT.md) — Consolidated build, test, and verification report (plus component reports for [Firmware](Documentation/FIRMWARE_BUILD_REPORT.md), [Firebase](Documentation/FIREBASE_RULES_TEST_REPORT.md), and [Flutter](Documentation/FLUTTER_BUILD_REPORT.md))
- [PROJECT_MEMORY.md](PROJECT_MEMORY.md) · [CHANGELOG.md](CHANGELOG.md)

---

## Verified Build & Test Summary (v4.0.0 — Final)

| Component | Result | Notes |
|---|---|---|
| Live Firebase (`smart-waste-to-wealth`) | **Provisioned, Locked & Rules Deployed** | Anonymous reads `HTTP 401`; Auth endpoint active (`HTTP 400 INVALID_LOGIN_CREDENTIALS`); all 3 UIDs verified; **no billing enabled** |
| Firebase RTDB Security Rules (Emulator) | **19 / 19 passed** | Emulator `demo-w2w`, `firebase-tools@15` + OpenJDK 21 |
| ESP32 Firmware (`esp32_main` & `esp32_spec_provisional`) | **0 errors (no upload)** | RAM `20.5%`, Flash `86.6%` (`firmware.bin`: `1,142,208` B) |
| Firmware Host C++ Unit Tests | **12 / 12 passed** | MSVC 2022 `/std:c++17 /W4`, incl. HMAC vectors |
| Flutter Analyze & Format | **0 issues, 0 diffs** | 56 Dart files; Flutter 3.50.2 / Dart 3.14.2 |
| Flutter Unit / Repo / Widget Tests | **23 / 23 passed** | Incl. shared HMAC vectors, E-stop, `360×640` / `640×360` / `1280×800` |
| Android Release APK | **Built (`53.7 MB`)** | `Releases/Android/SmartWasteToWealth-v4.0.0.apk` (`--dart-define-from-file=dart_defines.json`, debug-signed fallback, custom logo, hidden Firebase UI) |
| Windows x64 Release EXE/ZIP | **Built (`13.1 MB ZIP`)** | `Releases/Windows/SmartWasteToWealth-v4.0.0-windows-x64.zip` (smoke launch OK: `PID 24116`, custom `.ico`) |
| Secret Hygiene & CI Check | **CLEAN** | Only gitignored local configs (`secrets.h`, `dart_defines.json`) exist; `.github/workflows/release.yml` validated |
| Physical Hardware / Auth E2E / Phone | **NOT PERFORMED** | Inspect damaged component & wiring before flashing or energizing hardware |

Full details and SHA-256 checksums: [FINAL_TEST_REPORT.md](Documentation/FINAL_TEST_REPORT.md) · [Releases/SHA256SUMS.txt](Releases/SHA256SUMS.txt).

---

## Quick Start (Manual Owner Steps)

1. **Hardware verification**: Complete the pre-power checks in [`Documentation/HARDWARE_CONNECTIONS.md §5`](Documentation/HARDWARE_CONNECTIONS.md) and [`Documentation/SAFETY_CHECKLIST.md`](Documentation/SAFETY_CHECKLIST.md). Measure motor currents before ever setting `HW_POWER_BUDGET_VERIFIED=1`.
2. **Flash ESP32** (when ready — do not run until wiring is checked): see [`Releases/Firmware/FLASHING.md`](Releases/Firmware/FLASHING.md).
3. **Set up Firebase (Spark free plan)**: follow [`Documentation/FIREBASE_SETUP.md`](Documentation/FIREBASE_SETUP.md).
4. **Provision ESP32 credentials**: connect over Serial (`115200`) or use the app's Local Wi-Fi Mode provisioning form (`192.168.4.1` on SoftAP `W2W-Setup-XXXX`).
5. **Install Flutter apps**: install `Releases/Android/SmartWasteToWealth-v4.0.0.apk` or extract `Releases/Windows/SmartWasteToWealth-v4.0.0-windows-x64.zip`.
6. **Publish to GitHub & enable auto-updates** (optional manual step):
   ```powershell
   git init
   git branch -M main
   git add .
   git commit -m "Smart Waste-to-Wealth v4.0.0"
   git remote add origin https://github.com/chittixninja441-a11y/Smart-Water-to-Wealth.git
   git push -u origin main
   ```
   See [`Documentation/GITHUB_ACTIONS_UPDATES.md`](Documentation/GITHUB_ACTIONS_UPDATES.md) for optional release-signing secrets.

---

## Extra Resistors Needed (Quick Answer)

For the owner's pin map (`MQ2_AO=35`, `RELAY_IN1=18`, `RELAY_IN2=19`, `BUZZER=23`, `DHT11=4`, `OLED=21/22`):
- **10 kΩ × 7** (+1 if bare 4-pin DHT11): 2× MQ-2 divider (`10k/10k` recommended over `10k/15k`), 3× 2N2222A base pulldowns (Relay 1, Relay 2, Buzzer), 2× L298N `ENA`/`ENB` pulldowns to GND.
- **1 kΩ × 3**: 2N2222A base resistors (Relay 1, Relay 2, Buzzer).
- **220 Ω × 1**: Stage 5 LED series resistor.
- **4.7 kΩ × 0–2**: I2C pull-ups on SDA/SCL only if missing on the OLED module.
- Plus **3× 2N2222A**, **1× 1N4007/1N5819** flyback diode across the pump, and decoupling capacitors — full table in [`Documentation/HARDWARE_CONNECTIONS.md §4`](Documentation/HARDWARE_CONNECTIONS.md).
