# Stage 3 Dual-Tank Water Level Automation Plan

> **Status:** Pure control logic + compile-gated wiring hook implemented (`WATER_LEVEL_SENSORS_ENABLED = 0` by default — **zero extra RAM/Flash** until sensors are physically wired and calibrated). OLED live clock was intentionally skipped to keep firmware lean. Water quality **Turbidity (`NTU`)** and **pH (`5.8–7.2`)** are **software-simulated (`[SIM]`)** — no extra probe hardware needed.

---

## 1. Power & Overload Safety (Will 2 Sensors Overload the ESP32?)

**Short answer: NO.** Adding 2 resistive water-level sensors adds negligible load:

| Pin / Rail | Electrical Load | Safe Limit | Verdict |
|---|---|---|---|
| `GPIO 34` (Lower `S`) | High-impedance ADC input (~microamps) | Input-only | **Safe (~0 mA)** |
| `GPIO 36 / VP` (Upper `S`) | High-impedance ADC input (~microamps) | Input-only | **Safe (~0 mA)** |
| `GPIO 32` (`+` pulsed `3.3V`) | ~1–5 mA per wet sensor (~2–10 mA total), **only 20 ms every 1 s** (2% duty cycle → **< 0.2 mA average**) | ~12–20 mA safe continuous (40 mA abs max) | **Very safe** |
| **Pump, Motors, MQ-2 heater** | High current (`5V` / `12V` external supply only) | Never power from ESP32 `3.3V` | Keep external |

> **Critical rule:** Power `+` from **`GPIO 32` (`3.3V` pulsed)** — **never connect `5V` directly** to `GPIO 34` or `GPIO 36`, because ESP32 ADC pins are **3.3V max**.

---

## 2. Exact Mounting Height (What Goes Underwater vs Stays Dry)

**NEVER submerge the whole sensor board!** Only the **lower gold/silver comb stripes (sensing area)** touch water. The top part (transistor `Q1`, resistors `R1–R3`, and 3-pin header) must stay **above water and completely dry** (seal the slot around the top edge with hot glue or silicone).

```text
    ┌─────────────────────────┐
    │  SMALL UPPER FILTER     │  ← Rim (overflow danger!)
    │  ═══ [PCB header DRY]   │
    │     │ Upper Sensor │    │  ← Submerge tip ~1–1.5 cm BELOW rim
    │  ~~~│~~~ GPIO36 ~~~│~~~ │     (triggers fast 0.5s cutoff!)
    │     │   (stripes)  │    │
    └────────────┬────────────┘
                 │ (gravity drain through filter)
                 ▼
    ┌─────────────────────────┐
    │  LOWER ~250ml RESERVOIR │
    │  ═══ [PCB header DRY]   │
    │     │ Lower Sensor │    │  ← Sensing stripes span normal level
    │  ~~~│~~~ GPIO34 ~~~│~~~ │     Bottom tip MUST sit ~1–2 cm
    │  ───┴──[Pump Intake]──  │     ABOVE pump intake so pump stops
    └─────────────────────────┘     BEFORE sucking air (dry-run)!
```

- **If your pump sits slightly above the tank bottom:** Position the **Lower sensor bottom tip** at or slightly **above the pump intake mouth** (leave ~40–60 ml cushion). That way the pump cuts OFF before it starts sucking air.
- **Upper small filter tank:** Mount the **Upper sensor** so its lower stripes get wet **~1–1.5 cm below the rim** (`0.5 s` fast cutoff stops overflow/leakage before water spills out).
- Place both sensors **away from direct water splash / drip holes** so falling droplets do not trigger false alarms.

---

## 3. Verified Pinout & Wiring Table (`OWNER_2026_12` — `ESP32_Firmware/include/pins.h`)

> **Note:** `GPIO 14` is **NOT free** (`L298N_IN3` Motor B). Always use ADC1 pins (`GPIO 34`, `GPIO 36`); ADC2 pins fail when Wi-Fi is ON.

| Wire / Sensor Pin | Lower Tank Sensor (Dry-Run) | Upper Tank Sensor (Overflow) |
|---|---|---|
| **`S` (Signal Out)** | **`GPIO 34`** (`ADC1_CH6`) | **`GPIO 36`** (`ADC1_CH0 / VP`) |
| **`+` (VCC `3.3V` pulsed)** | **`GPIO 32`** | **`GPIO 32`** (shared pulsed wire) |
| **`-` (GND)** | **`GND`** (ESP32 GND rail) | **`GND`** (ESP32 GND rail) |

*(Optional: keep the 3 wires neatly routed away from the 12V motor leads and relay coil to reduce noise.)*

---

## 4. 1-Sensor vs 2-Sensor Options (Your Choice)

You do **not** have to install both if you want simpler wiring — choose the option that fits your exhibition setup:

| Option | Sensors Wired | Protection Provided | Trade-Off |
|---|---|---|---|
| **Option A: 2 Sensors (Recommended)** | Lower (`GPIO 34`) + Upper (`GPIO 36`) | **Both** dry-run AND overflow/leakage cutoff | One extra 3-wire lead |
| **Option B: Lower Only** | Lower (`GPIO 34`) + `GPIO 32` | Stops **pump dry-run** (protects pump) | Watch upper tank rim manually |
| **Option C: Upper Only** | Upper (`GPIO 36`) + `GPIO 32` | Stops **upper tank overflow/leakage** | Ensure lower tank has water |

*(For single-sensor wiring later, ask to tie the unused tank input check to disabled so floating pins never trip a cutoff.)*

---

## 5. Dual-Tank Control & Safety State Machine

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
| `WATER_LEVEL_SENSORS_ENABLED` | `0` (`config.h`) | Set to `1` only after wiring & calibration |
| `lowerLowPct` / `lowerResumePct` | `25%` / `35%` | Dry-run cutoff (`1.5 s` debounce) & resume hysteresis |
| `upperHighPct` / `upperResumePct` | `80%` / `70%` | Overflow/leakage **fast cutoff (`0.5 s` debounce)** & resume |
| `minOffS` | `12 s` | Anti-chatter cooldown while column drains |
| `maxOnS` | `25 s` | Backup max continuous runtime |
| `lockTimeoutS` | `120 s` | Locks out and flags `LOW_WATER` / `OVERFLOW` if stuck |

---

## 6. Simulated Water Quality (`[SIM]`)
- **Turbidity (`NTU`)**: software-simulated (`~80 NTU` pump OFF → `~5 NTU` pump ON).
- **Water pH**: software-derived from turbidity curve (`~5.8` raw → `~7.2` filtered neutral), **no pH probe installed**, always labeled **`[SIM]` / `SIMULATED`** on OLED, Dashboard, and Live Monitoring.

---

## 7. Safety Rules & Activation Steps
- `EMERGENCY_STOP`, **Gas**, and **Temp** locks ALWAYS override `AUTO` and stop the pump immediately.
- Keep `WATER_LEVEL_SENSORS_ENABLED = 0` until sensors are wired — prevents false cutoffs from floating ADC pins.
- **When ready to activate:**
  1. Disconnect 12V/5V external power first.
  2. Wire Lower (`GPIO 34`), Upper (`GPIO 36`), pulsed `+` (`GPIO 32`), and `GND`. Keep headers dry and seal lid slots.
  3. Power on via USB, measure dry/wet raw ADC values with actual wastewater, calibrate `WATER_*_DRY_RAW` / `WATER_*_WET_RAW` in `config.h`.
  4. Set `#define WATER_LEVEL_SENSORS_ENABLED 1`, rebuild/flash `esp32_main`, and verify in `MANUAL` mode before enabling `AUTO`.
