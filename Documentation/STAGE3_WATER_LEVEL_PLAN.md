# Stage 3 Closed-Loop Water Level Automation Plan (Future Hardware Addition)

> **Status:** Planning only — **NOT yet implemented** in firmware, RTDB rules, or Flutter app. Wait until the physical model and sensor are in hand before wiring and coding.

## 1. Selected Sensor Module
- **Type:** Red 3-pin resistive Analog Water Level Sensor (`S`, `+`, `-`; onboard NPN transistor `Q1` and resistors `R1–R3`).
- **Sensing area:** Bottom striped PCB traces (~4 cm height). Keep top electronics (`Q1`, `R1–R3`, 3-pin header) completely dry above the lid.
- **Electrical safety:** Power `+` at **`3.3V` ONLY** (never `5V` directly into an ESP32 ADC pin — `5V` can drive `S` above `3.3V` and damage the ESP32).

## 2. Recommended Wiring (`OWNER_2026_12` — `ESP32_Firmware/include/pins.h`)
| Sensor Pin | ESP32 Pin | Notes |
|---|---|---|
| `S` (Signal) | **`GPIO 34`** (`ADC1_CH6`) | Input-only ADC1 pin (ADC2 cannot be used with Wi-Fi) |
| `-` (GND) | **`GND`** | Common ground |
| `+` (VCC) | **`GPIO 32`** (recommended) or `3.3V` | Pulsed `3.3V` for ~20 ms per reading (every 1–2 s) cuts electrolysis/corrosion by >99% |

## 3. Physical Placement on the Stage 3 Model (~250 ml Closed Loop)
- **Model layout:** Vertical transparent filtration column (clay balls → activated carbon/charcoal → mesh/sand) mounted above a grey-lid ~250 ml reservoir jar, connected via silicone return tubing.
- **Mount location:** Cut a narrow slot on the **side of the grey lid**, away from the filtered-water drip hole so falling droplets do not land directly on the traces (prevents fake `HIGH` readings).
- **Vertical height:**
  - Bottom tip of the red traces sits slightly **above the pump intake** so `LOW` cutoff leaves ~40–60 ml of water cushioning the pump (prevents air suction / dry-run).
  - Top of the red traces aligns near the **~250 ml full mark** (`HIGH`).
  - Seal around the lid slot with hot glue or silicone; keep the 3-pin header above the lid and dry.

## 4. Closed-Loop Control State Machine
```mermaid
stateDiagram-v2
    [*] --> IDLE_WAIT: Boot (MANUAL default / safe)
    IDLE_WAIT --> PUMPING: Level >= HIGH (cooldown complete)
    PUMPING --> DRAIN_WAIT: Level <= LOW (1.5s debounce) OR maxOn (20-25s)
    DRAIN_WAIT --> PUMPING: Level >= HIGH AND minOff (10-15s)
    DRAIN_WAIT --> LOW_WATER_LOCK: 120s without returning to HIGH
    LOW_WATER_LOCK --> IDLE_WAIT: Manual refill or Reset
```

### Suggested Default Parameters (Configurable + Calibrated in App/NVS)
| Parameter | Suggested Default | Purpose |
|---|---|---|
| Boot Mode | `MANUAL` (monitoring only) | Safe default until Dry/Low/High calibration is completed |
| `lowPct` | `25%–30%` | Triggers Stage 3 pump cutoff to stop dry-run |
| `highPct` | `70%–75%` | Re-enables Stage 3 pump after water drains back down |
| `debounceMs` | `1500 ms` | Ignores surface ripples |
| `minOffS` | `10–15 s` | Anti-chatter cooldown while column finishes draining |
| `maxOnS` | `20–25 s` | Backup max continuous runtime if sensor stays stuck wet |
| `lowWaterLockS` | `120 s` | Stops retrying and raises `WATER_LOW` alert if filter clogs or water leaks/evaporates |
| Filtering | Median-of-5 samples | Rejects spikes; calibrate raw `dry`/`wet` values for actual wastewater conductivity |

## 5. Safety Rules When Implementing Later
- `EMERGENCY_STOP`, **Gas**, and **Temp** interlocks must ALWAYS override `AUTO` mode (never restart pump under any safety lock).
- Firmware flash usage is currently **87.9%** (~158 KB free); implement lightweight direct ADC logic (~2–3 KB) without adding heavy libraries.
- Update together when ready to implement:
  1. `ESP32_Firmware` (`pins.h`, `config.h`, `protocol_logic.*`, `telemetry_snapshot.*`, `cloud_manager.cpp`, `local_server.cpp`, `main.cpp`)
  2. `Documentation/DATABASE_SCHEMA.md`
  3. `Firebase/tools/build_rules.js`, `Firebase/database.rules.json`, and emulator tests
  4. `Flutter_App` (models, Monitoring chart, Stage 3 Auto/Manual card, Settings calibration/thresholds, unit tests)

## 6. Note on Exhibition Board Printout
Before final exhibition display, verify the printed backdrop text/team list matches the app's 5-member list (`Ankit Patel`, `Sagar Lahre`, `Ebenezer Kshitij Lakra`, `Harsh Jaiswal`, `MD. Kaif`) and fix any mockup typos.
