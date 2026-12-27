# Component-by-Component Hardware Testing Checklist — v1.1.0

> [!CAUTION]
> **All tests below start as `NOT PERFORMED`.** Do not mark any item `PASS` without an actual physical measurement or observation. Never energize actuators before completing Section 1 (damaged component inspection) and Section 2 (power & isolation checks).

Date: ____________ · Inspector: ____________ · Ambient Temp: ______ °C

---

## Section 1 — Damaged Component Inspection (MANDATORY FIRST)

| # | Check | Action / Criterion | Result | Notes |
|---|---|---|---|---|
| 1.1 | Identify damaged part | Visually inspect ESP32, L298N, relay module, MQ-2, DHT11, OLED, buzzer, pump, LED, **BC547** transistors, adapters for burns, cracks, bulging caps, melted insulation, or smell | `[ ] PASS  [ ] FAIL` | |
| 1.2 | Quarantine / replace | Remove any damaged component from circuit; replace before any power test | `[ ] PASS  [ ] FAIL` | |
| 1.3 | Board/track inspection | Check breadboard & jumpers for melted holes or loose pins; confirm NO motor/pump current passes through breadboard | `[ ] PASS  [ ] FAIL` | |
| 1.4 | Adapter labels | Record actual rated V/A on 12 V adapter, ASUS 5 V adapter, and relay/pump 5 V adapter | `[ ] PASS  [ ] FAIL` | |

## Section 2 — Unpowered Continuity, Polarity & Isolation Checks

| # | Check | Expected | Measured | Result |
|---|---|---|---|---|
| 2.1 | 12 V+ ↔ GND resistance | No short (not < 10 Ω) | ______ Ω | `[ ] PASS  [ ] FAIL` |
| 2.2 | ASUS 5 V+ ↔ GND resistance | No short | ______ Ω | `[ ] PASS  [ ] FAIL` |
| 2.3 | Relay 5 V+ ↔ GND resistance | No short | ______ Ω | `[ ] PASS  [ ] FAIL` |
| 2.4 | ESP32 3V3 ↔ GND resistance | No short | ______ Ω | `[ ] PASS  [ ] FAIL` |
| 2.5 | Isolation between positive rails | 12 V+, ASUS 5 V+, Relay 5 V+, USB 5 V+, 3V3 all open to each other | ______ | `[ ] PASS  [ ] FAIL` |
| 2.6 | Common star ground | ESP32, L298N, ASUS 5 V, Relay 5 V GNDs all < 0.5 Ω to star terminal | ______ Ω | `[ ] PASS  [ ] FAIL` |
| 2.7 | **BC547** pinout (NPN) | Flat face toward you: **C-B-E**; diode test confirms B→E & B→C ≈ 0.6–0.7 V | ______ V | `[ ] PASS  [ ] FAIL` |
| 2.8 | L298N jumpers | ENA & ENB jumpers **removed**; 5V-EN jumper verified; onboard +5V terminal **unconnected** | — | `[ ] PASS  [ ] FAIL` |
| 2.9 | Resistor values verified | 2× 10 kΩ (MQ-2 divider), 3× 1 kΩ (base), 3× 10 kΩ (base pulldown), 2× 10 kΩ (ENA/ENB pulldown), 1× 220 Ω (LED) | — | `[ ] PASS  [ ] FAIL` |
| 2.10 | Flyback diode & caps | 1N4007/1N5819 across pump (band → +5 V); 100 nF on motors/pump; bulk caps on 12 V & 5 V rails | — | `[ ] PASS  [ ] FAIL` |

## Section 3 — Bare ESP32 Boot Test (No Actuators / External Rails Connected)

| # | Check | Expected | Observed | Result |
|---|---|---|---|---|
| 3.1 | USB connect (bare board) | Detected as CH340 COM port; no excessive heat | COM____ | `[ ] PASS  [ ] FAIL` |
| 3.2 | Flash firmware & open Serial 115200 | Prints `v1.1.0`, `Pin profile: OWNER_2026_12`, no brownout/panic loop | — | `[ ] PASS  [ ] FAIL` |
| 3.3 | Idle boot GPIO levels | GPIO 18, 19, 23, 25, 33 stay LOW (`0 V`); no relay/motor trigger | ______ V | `[ ] PASS  [ ] FAIL` |
| 3.4 | GPIO14 boot pulse note | Confirm ENB pulldown prevents any motor B movement during reset | — | `[ ] PASS  [ ] FAIL` |
| 3.5 | Wi-Fi SoftAP & STA | SoftAP `W2W-Setup-XXXX` appears; STA connects; NTP syncs; `[CLOUD] Bootstrap complete` | — | `[ ] PASS  [ ] FAIL` |

## Section 4 — Individual Sensor & Display Tests (12 V & Pump Still OFF)

| # | Component | Procedure | Expected | Measured | Result |
|---|---|---|---|---|---|
| 4.1 | **OLED (1.3" I2C)** | Power from 3V3, SDA=21, SCL=22 | Boot log detects `0x3C` or `0x3D`; text crisp on SH1106/SSD1306; modes AUTO/LOGO/DEV/CUSTOM work | Addr `0x__` | `[ ] PASS  [ ] FAIL` |
| 4.2 | **DHT11** | Power from 3V3, DATA=GPIO4 (+10 kΩ pull-up if bare 4-pin) | Valid ambient temp/humidity every 2.5 s; no `DHT_FAULT` | ___°C / ___% | `[ ] PASS  [ ] FAIL` |
| 4.3 | **MQ-2 Divider** | Power MQ-2 from ASUS 5 V 2 A; disconnect GPIO35 first & measure divider junction | Divider junction `< 2.5 V` max (10k/10k) and NEVER `> 3.3 V`; only then connect GPIO35 | ______ V | `[ ] PASS  [ ] FAIL` |
| 4.4 | **MQ-2 Baseline** | Warm up ≥ 3 min (24–48 h first burn-in) | Stable raw ADC & voltage; reports **no ppm**; fault triggers if AO unplugged > 10 s | raw ____ | `[ ] PASS  [ ] FAIL` |
| 4.5 | **Turbidity Sim** | Observe app Live Monitoring graph | Labelled **`SIMULATION`**; rises when pump OFF, drops when pump ON | — | `[ ] PASS  [ ] FAIL` |

## Section 5 — Low-Power Interface Tests (Actuator Loads Disconnected)

| # | Component | Procedure | Expected | Observed | Result |
|---|---|---|---|---|---|
| 5.1 | **Relay idle safety** | Power relay 5 V only with ESP32 unplugged / resetting | Both relays stay **OFF** (LEDs dark) | — | `[ ] PASS  [ ] FAIL` |
| 5.2 | **Relay Ch. 1 (GPIO18)** | Toggle Stage 3 ON/OFF from app | Clean click ON/OFF (`RELAY_GPIO_ACTIVE_HIGH=0` direct or `=1` via BC547); ack `EXECUTED` | — | `[ ] PASS  [ ] FAIL` |
| 5.3 | **Relay Ch. 2 (GPIO19)** | Toggle Stage 5 ON/OFF from app | Clean click ON/OFF; heat-sim **LED + 220 Ω** lights safely (~13.6 mA) | ______ mA | `[ ] PASS  [ ] FAIL` |
| 5.4 | **Buzzer (GPIO23)** | Startup chirp, Controls `Buzzer ON/Unmute`, `Mute 30s`, `Buzzer OFF (5m)` | Audible patterns distinct; mute silences; E-STOP auto-unmutes | — | `[ ] PASS  [ ] FAIL` |

## Section 6 — Motor & Pump Current Tests (One at a Time, Guarded)

| # | Component | Procedure | Expected | Measured | Result |
|---|---|---|---|---|---|
| 6.1 | **Pump (5 V, Stage 3)** | Test via Relay Ch. 1 with water tray clear of electronics | Steady pumping, no ESP32 reset, diode cool | ______ A | `[ ] PASS  [ ] FAIL` |
| 6.2 | **Motor A (12 V, Stage 1)** | Start at 40% → 100% speed via L298N Ch. A (bench supply current-limited) | Soft-start ramp smooth; running & stall current `< 2 A`; heatsink manageable | run ___A / stall ___A | `[ ] PASS  [ ] FAIL` |
| 6.3 | **Motor B (12 V, Stage 4)** | **Stage 1 OFF**; start Motor B at 40% → 100% via Ch. B | Soft-start smooth; running & stall current `< 2 A` | run ___A / stall ___A | `[ ] PASS  [ ] FAIL` |
| 6.4 | **Simultaneous Lockout** | Turn Stage 1 ON, then request Stage 4 ON | **Rejected `POWER_BUDGET_UNVERIFIED`** (`HW_POWER_BUDGET_VERIFIED=0`) | — | `[ ] PASS  [ ] FAIL` |
| 6.5 | **12 V Adapter Sag** | Measure 12 V rail while Motor A starts | No brownout reset; rail stays ≥ 10.5 V | ______ V | `[ ] PASS  [ ] FAIL` |

## Section 7 — End-to-End Safety & Failsafe Tests

| # | Test | Expected | Result |
|---|---|---|---|
| 7.1 | **Physical E-STOP switch** | Immediately removes 12 V + relay 5 V power | `[ ] PASS  [ ] FAIL` |
| 7.2 | **App E-STOP (Local & Cloud)** | Outputs OFF (< 0.5 s local / ~2 s cloud), latched, start rejected `EMERGENCY_LOCKED` | `[ ] PASS  [ ] FAIL` |
| 7.3 | **Rearm (`RESET`)** | Requires literal `RESET` dialog; outputs stay OFF after reset | `[ ] PASS  [ ] FAIL` |
| 7.4 | **Gas alarm (supervisor only)** | Fast buzzer + auto shutdown + emergency latch + app alert | `[ ] PASS  [ ] FAIL` |
| 7.5 | **Temp alarm (lower threshold temporarily)** | Double-pulse buzzer + auto shutdown + emergency latch | `[ ] PASS  [ ] FAIL` |
| 7.6 | **Wi-Fi loss failsafe** | Unplug router → `ALL_OFF` after `failsafeTimeoutS`; NO restart when Wi-Fi returns | `[ ] PASS  [ ] FAIL` |
| 7.7 | **Power-loss reboot** | Cycle ESP32 power while motor running → motor stays OFF after boot | `[ ] PASS  [ ] FAIL` |
