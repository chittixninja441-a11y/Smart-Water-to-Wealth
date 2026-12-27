# Smart Waste-to-Wealth — Enhancement & Upgrade Roadmap (v1.1.0+)

> **Status:** Planning document only — **no code changes** made yet. Tailored to the existing hardware (`ESP32-WROOM-32`, `OWNER_2026_12`, 4 MB flash at **`87.9%` used**), **Firebase Spark free plan** (no Cloud Functions, no billing), and the exhibition goals.
> **Intentionally excluded:** Voice control (removed by owner), OLED image upload (removed in `v1.0.0`), and Deep Sleep on the live main ESP32 (breaks real-time safety alarms and app control).

---

## 1. Self-Run Diagnostics ("अपने-आप स्वास्थ्य जाँच")

### What it means in plain words
Instead of discovering a loose wire or dead sensor during the live exhibition demo, the ESP32 automatically runs a **safe, non-moving health check** at boot (and anytime the operator taps **"Run Check"** in the app). Motors and pump are **never** started during the automatic boot check.

### What it checks (`PASS` / `WARN` / `FAIL`)
| Check | How | Shows If Wrong |
|---|---|---|
| OLED Display (`I2C 0x3C/0x3D`) | Single I2C ACK probe | `OLED missing / loose SDA-SCL` |
| DHT11 (`GPIO 4`) | Test read | `DHT11 disconnected or NaN` |
| MQ-2 (`GPIO 35`) | Voltage & raw range sanity | `Stuck low (0 V) / heater or wire check` |
| Config / NVS (`w2w4`) | Check Wi-Fi, cloud, PIN keys | `Defaults loaded / missing setup` |
| Network & Cloud | Wi-Fi RSSI, NTP sync, RTDB ping | `Weak Wi-Fi / NTP blocked / token err` |
| Memory & Stability | Free heap, `resetReason`, crash count | `Low heap / brownout / WDT reset` |
| Safe Buzzer Chirp | Optional 50 ms chirp on demand | Confirms buzzer NPN (`BC547`) works |

### Implementation sketch
- **Firmware (~1.5 KB flash):** Pure check function writing compact status flags into `/heartbeat` or `/meta/diag` (plus Serial `diag` command).
- **App:** **"System Health"** card on Settings/About showing green/amber/red rows and plain-language fixes (no technical jargon).

---

## 2. Power, Safety & Feedback Hardware Upgrades

### Why **NOT** Deep Sleep on the main ESP32
- Deep Sleep turns off Wi-Fi, RTDB polling, LAN API, and continuous MQ-2 / DHT11 safety monitoring.
- Only consider Deep Sleep if you ever build a **separate battery-powered sensor-only node** that wakes every 5 minutes to log data.

### High-impact hardware upgrades (ranked)
1. **12 V 5 A supply + 3 A fuse** *(replaces 12 V 2 A adapter)*: gives real headroom for Stage 1 + Stage 4 startup/stall spikes before changing `HW_POWER_BUDGET_VERIFIED`.
2. **Physical latching E-stop button**: cuts 12 V + relay 5 V directly in hardware (software E-stop is never a substitute).
3. **`INA219` I2C Voltage & Current Sensor** *(shares OLED `GPIO21/22` — zero extra pins!)*:
   - Measures real 12 V bus voltage and **actual motor current (mA/A)**.
   - Turns Stage 1 / Stage 4 **`outputVerified`** from `false` → **`true`** (real physical feedback!).
   - Auto-stops a jammed/stalled motor before the L298N overheats.
4. **35%–50% Dual-Motor Cap** *(optional software interlock if keeping 12 V 2 A temporarily)*: allows both motors together strictly at `35%–50%` PWM while hard-locking `51%–100%` dual-motor runs (note: startup/stall peak pulses still hit 12 V — test with multimeter first).

---

## 3. Real Sensors & Calibration Upgrades

1. **Stage 3 Closed-Loop Water Level Sensor** *(deferred until model is in hand)*:
   - Full wiring (`S` → `GPIO 34`, `+` → `GPIO 32` pulsed `3.3V`, `-` → `GND`), anti-corrosion tip, and state machine saved in [STAGE3_WATER_LEVEL_PLAN.md](STAGE3_WATER_LEVEL_PLAN.md).
2. **Real Optical Turbidity Sensor** *(replaces `SIMULATION`)*:
   - `pins.h` already reserves `TURBIDITY_ADC_PIN` and `TURBIDITY_SOURCE_SENSOR`.
   - Use unused ADC1 pin **`GPIO 36`** or **`GPIO 39`** (with divider if sensor outputs `5 V`!).
   - Gives judges **real before/after water clarity curves** across Stage 3 filtration.
3. **MQ-2 Clean-Air Baseline Calibration**:
   - Add a **"Calibrate Clean Air"** button (records warmed-up baseline raw value in NVS).
   - Detect gas rise relative to baseline (reduces false alarms and handles clean-air floor differences cleanly).

---

## 4. Smart Exhibition & Maintenance Features

1. **1-Tap Guided Demo Mode (`DEMO_SEQUENCE`)**
   - Great for science-fair judges: runs a safe, timed showcase (`Stage 1 mixing` → pause → `Stage 3 pump` → `Stage 4 bioplastic` → `Stage 5 heat-sim LED`) while staying strictly inside the power budget and stopping immediately on any E-STOP/Gas/Temp event.
   - OLED shows live step text (e.g., `STEP 3/5: WATER FILTER`).
2. **Runtime & Predictive Maintenance Counters (No Cloud Functions Needed)**
   - Store cumulative **motor on-time**, **pump cycles**, **sensor fault counts**, and **abnormal reset count** in NVS (flushed sparingly to avoid flash wear, e.g., every 10 min or on stop).
   - App shows simple alerts like *"Stage 3 pump: 450 cycles — inspect tubing/filter media"*.
3. **Safe Relay Anti-Chatter ACK Alignment**
   - Currently `relay_manager.cpp` skips a rapid re-ON within 1 s while returning `EXECUTED`. Return `REJECTED (BUSY)` so the UI never shows a false success.

---

## 5. Flutter App & Cloud Reliability (Zero Billing)

1. **Persistent Offline Cache (Local Snapshot on Launch)**
   - Save the latest `DeviceSnapshot` + last 1–2 h chart samples locally (e.g., `shared_preferences` or lightweight JSON file) so the app opens instantly with last-known graphs marked *"Cached — connecting…"* instead of blank screens.
2. **CSV / Report Export (for Viva & Project Report)**
   - Export Live Monitoring readings and Alert History to a `.csv` file on Android/Windows for Excel/Google Sheets plots — huge hit with teachers and judges.
3. **Crash & Reset History Panel**
   - ESP32 already tracks `resetReason` (`POWERON`, `BROWNOUT`, `PANIC`, `WDT`). Log the last 10 resets in NVS/app so power-supply sags (`BROWNOUT`) are diagnosed instantly.
4. **Release Hygiene & Security**
   - Fix GitHub Actions `ANDROID_KEY_ALIAS` secret so `android` + `release` jobs go green automatically.
   - Clean stale `speech_to_text_windows_plugin.dll`, duplicate `Release/` subfolder, and refresh `SHA256SUMS_v1.1.0.txt` on the next clean release build.
   - Rotate previously pasted passwords/API key before exhibition day.
5. **Optional Later: Partition Check Before OTA**
   - Current firmware is **`87.9%`** of the default `1.31 MB` app slot; OTA requires a larger dual-OTA partition plan or freeing flash space first (not worth risking before exhibition).

---

## 6. Recommended Implementation Order

| Phase | Feature | Effort | Extra Hardware Cost | Flash Impact | Impact for Judges/Reliability |
|---|---|---|---|---|---|
| **P0** | Finish `ANDROID_KEY_ALIAS` + clean v1.1.0 release | 10 min | ₹0 | 0 B | High (green CI + clean APK/ZIP) |
| **P1** | **Self-Run Diagnostics** (boot + app button) | Low–Med | ₹0 | ~1.5 KB | **Very High** (catches loose wires fast) |
| **P2** | **Offline snapshot cache + CSV export** (App only) | Low–Med | ₹0 | 0 B | **High** (instant UI + viva graphs) |
| **P3** | **1-Tap Guided Demo Mode** + Reset History | Medium | ₹0 | ~2 KB | **Very High** (smooth live demo) |
| **P4** | **Stage 3 Water Level** ([plan](STAGE3_WATER_LEVEL_PLAN.md)) | Medium | ~₹35 | ~2–3 KB | High (stops dry-run, saves power) |
| **P5** | **`INA219` current sensor** (real feedback + stall cut) | Medium | ~₹150–250 | ~2 KB | **Very High** (real `outputVerified`) |
| **P6** | **Real Turbidity Sensor** + MQ-2 baseline cal | Med–High | ~₹350–600 | ~2 KB | High (replaces simulation) |
