# Stage 3 Dual-Tank Water Level Automation Plan

> **Status:** Pure control logic + compile-gated wiring hook implemented (`WATER_LEVEL_SENSORS_ENABLED = 0` by default — **zero extra RAM/Flash** until both sensors are physically wired and calibrated). OLED live clock was intentionally skipped to keep firmware lean.

## 1. Selected Sensor Modules (2× Resistive 3-Pin Analog Sensors)
- **Sensor 1 (Lower ~250 ml Reservoir Jar):** **Dry-Run Protection** (prevents air suction / pump burnout).
- **Sensor 2 (Upper Filter Tank):** **Overflow & Leakage Protection** (fast `0.5 s` cutoff before water spills over the small upper tank).
- **Electrical safety:** Power `+` at **`3.3V` ONLY** (never `5V` directly into an ESP32 ADC pin). Keep top electronics (`Q1`, `R1–R3`, 3-pin header) completely dry above the lids.

## 2. Verified Wiring (`OWNER_2026_12` — `ESP32_Firmware/include/pins.h`)
> **Important:** `GPIO 14` is **NOT free** (`L298N_IN3` Motor B). Use ADC1 pins only (ADC2 cannot be used with Wi-Fi).

| Sensor | Mount Location | `S` (Signal) | `+` (Pulsed `3.3V` ~20 ms) | `-` (GND) |
|---|---|---|---|---|
| **Lower Tank (Dry-Run)** | Side of grey-lid ~250 ml jar, away from drip hole; bottom tip slightly **above pump intake** (~40–60 ml cushion) | **`GPIO 34`** (`ADC1_CH6`) | **`GPIO 32`** | `GND` |
| **Upper Tank (Overflow)** | Inside small upper filter tank, **~1–1.5 cm below the rim** | **`GPIO 36`** (`ADC1_CH0 / VP`) | **`GPIO 32`** (shared pulse) | `GND` |

*(Seal lid slots with hot glue or silicone. Pulsing `GPIO 32` for ~20 ms every 1 s cuts electrolysis/corrosion by >99%.)*

## 3. Dual-Tank Control & Safety State Machine
```mermaid
stateDiagram-v2
    [*] --> IDLE_WAIT: Boot (MANUAL default / safe)
    IDLE_WAIT --> PUMPING: Lower >= 35% AND Upper < 75% AND cooldown done
    PUMPING --> DRAIN_WAIT: Lower <= 25% (1.5s) OR Upper >= 80% (0.5s!) OR maxOn (25s)
    DRAIN_WAIT --> PUMPING: Lower >= 35% AND Upper < 75% AND minOff (12s)
    DRAIN_WAIT --> LOCK_LOW_WATER: 120s Lower stuck low (leak/empty)
    DRAIN_WAIT --> LOCK_OVERFLOW: 120s Upper stuck high (filter clogged)
    LOCK_LOW_WATER --> IDLE_WAIT: Refill / Reset
    LOCK_OVERFLOW --> IDLE_WAIT: Clear clog / Reset
```

### Default Parameters
| Parameter | Default | Purpose |
|---|---|---|
| Boot Mode | `MANUAL` | Never auto-starts pump on boot |
| `WATER_LEVEL_SENSORS_ENABLED` | `0` (in `config.h`) | Set to `1` only after both sensors are wired |
| `lowerLowPct` / `lowerResumePct` | `25%` / `35%` | Dry-run cutoff (`1.5 s` debounce) & resume hysteresis |
| `upperHighPct` / `upperResumePct` | `80%` / `70%` | Overflow/leakage **fast cutoff (`0.5 s` debounce)** & resume |
| `minOffS` | `12 s` | Anti-chatter cooldown while column drains |
| `maxOnS` | `25 s` | Backup max continuous runtime |
| `lockTimeoutS` | `120 s` | Locks out and flags `LOW_WATER` / `OVERFLOW` if stuck |

## 4. Safety Rules
- `EMERGENCY_STOP`, **Gas**, and **Temp** locks ALWAYS override `AUTO` and stop the pump immediately.
- Even in `MANUAL` mode (once enabled), **Lower `LOW`** and **Upper `HIGH`** act as hardware-level cutoff guards if desired.
- Current default firmware keeps `WATER_LEVEL_SENSORS_ENABLED = 0` so unconnected floating ADC pins cannot trigger false cutoffs and zero extra RAM/Flash is consumed.

## 5. Activation Steps (Once Sensors Are Wired)
1. Wire Lower (`GPIO 34`), Upper (`GPIO 36`), and pulsed `+` (`GPIO 32`) with `GND`.
2. Measure dry/wet raw ADC values for both tanks with the actual wastewater.
3. Update `config.h`: set `#define WATER_LEVEL_SENSORS_ENABLED 1` and compile/flash `esp32_main`.
4. Confirm in `MANUAL` mode that readings track cleanly before enabling `AUTO`.
