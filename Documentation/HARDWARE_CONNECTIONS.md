# HARDWARE_CONNECTIONS — Smart Waste-to-Wealth v1.1.0

> **Status legend** — ✅ CONFIRMED (stated by owner / verified) · 🟡 PROPOSED (design, not yet physically verified) · ❌ NOT VERIFIED (must be measured before exhibition)
>
> No physical wiring or hardware test has been performed by the development agent. Everything
> below is a design that must be checked with a multimeter and datasheets before power-up.

## 1. Controller & GPIO map

Board ✅: 30-pin ESP32 dev board (ESP32-WROOM-32, CH340 USB-serial, 4 MB flash, 3.3 V logic), powered from laptop USB.
Active pin profile: **`OWNER_2026_12`** (owner-supplied map; wiring 🟡 not yet verified). Single source of truth:
[`ESP32_Firmware/include/pins.h`](../ESP32_Firmware/include/pins.h).

| Function | GPIO | Status | Compatibility notes |
|---|---|---|---|
| L298N ENA (Motor A PWM, Stage 1) | 25 | ✅ owner map | LEDC PWM OK. Add 10 kΩ pulldown → motor stays off while ESP32 boots |
| L298N IN1 (Motor A dir) | 26 | ✅ owner map | OK |
| L298N IN2 (Motor A dir) | 27 | ✅ owner map | OK |
| L298N IN3 (Motor B dir) | 14 | ✅ owner map | ⚠ GPIO14 outputs a short PWM burst at boot — harmless because ENB is pulled down |
| L298N IN4 (Motor B dir) | 13 | ✅ owner map | OK |
| L298N ENB (Motor B PWM, Stage 4) | 33 | ✅ owner map | LEDC PWM OK. Add 10 kΩ pulldown |
| Relay IN1 → water pump (Stage 3) | 18 | ✅ owner map | direct active-LOW (`RELAY_GPIO_ACTIVE_HIGH=0`) or via BC547 NPN (`=1`) |
| Relay IN2 → heat-sim LED (Stage 5) | 19 | ✅ owner map | direct active-LOW (`RELAY_GPIO_ACTIVE_HIGH=0`) or via BC547 NPN (`=1`) |
| MQ-2 AO (Stage 2) | 35 | ✅ owner map | ADC1_CH7, input-only, works with Wi-Fi on (ADC2 would not) |
| DHT11 data (Stage 5) | 4 | ✅ owner map | OK (strapping-free in practice; keep pull-up) |
| Buzzer (active-low module) | 23 | ✅ owner map | via **BC547** NPN interface (`BUZZER_GPIO_ACTIVE_HIGH=1`) |
| OLED SDA / SCL | 21 / 22 | ✅ owner map | default I2C pins |

Avoided: GPIO 6–11 (flash), GPIO 0/2/12/15 (strapping), ADC2 pins for analog.
The earlier provisional table from the master brief (ENB 32, IN3 33, IN4 23, MQ-2 34, DHT 13, Buzzer 14) is kept as build profile
`PIN_PROFILE_SPEC_PROVISIONAL` and is **not active**.

## 2. Power distribution 🟡

| Supply | Feeds | Expected load | Status |
|---|---|---|---|
| 12 V 2 A adapter | L298N `+12V` (motor supply) only | 2 × ~1 A running (12 W each), start/stall 2–5 A each | ❌ motor running/stall current not measured |
| ASUS 5 V 2 A adapter | MQ-2 module (heater ~150 mA) + buzzer module (~30 mA) | ~0.2 A | 🟡 |
| Separate 5 V 2 A adapter | Relay module VCC/JD-VCC (~2 × 70 mA), pump (~1 A, inrush 2–3 A), LED (~14 mA) | ~1.2 A, inrush higher | ❌ pump rating unverified |
| Laptop USB 5 V | ESP32 board | ~250 mA peak (Wi-Fi TX) | ✅ |
| ESP32 3V3 pin | OLED (~20 mA), DHT11 (~2.5 mA) | ~25 mA | 🟡 |

Rules:
1. **Common control ground**: ESP32 GND, L298N GND, ASUS 5 V GND and relay 5 V GND join at one star point (a screw terminal block, not the breadboard).
2. **Never** join positive rails (12 V, ASUS 5 V, relay 5 V, USB 5 V, 3.3 V are separate).
3. **Never** route motor or pump current through the ESP32 or a solderless breadboard — use screw terminals / Wago connectors and ≥ 0.5 mm² (20 AWG) wire.
4. **L298N 5V-EN jumper**: with a 12 V supply the onboard 78M05 may stay enabled (jumper ON), but its `+5V` terminal is then an *output* — leave it **unconnected** (do not tie it to any other 5 V rail or to the ESP32). Remove the **ENA/ENB jumpers** so the ESP32 controls the enable pins. ❌ verify on your board.
5. **12 V 2 A limit**: both 12 W motors at once (≈ 2 A running + inrush) exceeds the adapter. Firmware keeps simultaneous Stage 1 + Stage 4 operation **blocked** (`HW_POWER_BUDGET_VERIFIED=0`) until currents are measured or a ≥ 12 V 5 A supply is fitted. Add a 3 A slow-blow fuse in the 12 V line.
6. Fit a **physical emergency power switch** (latching mushroom or rocker) that cuts the 12 V and relay-5 V supplies. The app's remote E-stop depends on connectivity and is not a substitute.

## 3. Wiring diagram

```mermaid
flowchart LR
  subgraph USB["Laptop USB 5V"]
    ESP["ESP32 DevKit (3.3V logic)"]
  end
  subgraph P12["12V 2A adapter"]
    L298["L298N +12V / GND"]
  end
  subgraph P5A["ASUS 5V 2A"]
    MQ2["MQ-2 module VCC"]
    BZ["Buzzer module VCC"]
  end
  subgraph P5B["Separate 5V 2A"]
    RLY["Relay module VCC / JD-VCC"]
    PUMP["Pump + via Relay CH1 NO"]
    LED["LED + 220R via Relay CH2 NO"]
  end
  ESP -- "GPIO25 ENA, 26 IN1, 27 IN2" --> L298
  ESP -- "GPIO33 ENB, 14 IN3, 13 IN4" --> L298
  L298 -- "OUT1/OUT2" --> MA["Motor A - Stage 1"]
  L298 -- "OUT3/OUT4" --> MB["Motor B - Stage 4"]
  ESP -- "GPIO18 (active-LOW / BC547)" --> RLY
  ESP -- "GPIO19 (active-LOW / BC547)" --> RLY
  ESP -- "GPIO23 via BC547" --> BZ
  MQ2 -- "AO via 10k/10k divider" --> ESP
  ESP -- "3V3, GPIO4" --> DHT["DHT11"]
  ESP -- "3V3, SDA21, SCL22" --> OLED["1.3in I2C OLED"]
  GND(("Star ground")) --- ESP
  GND --- L298
  GND --- MQ2
  GND --- RLY
```

### 3.1 BC547 NPN low-side interface (confirmed on Buzzer; optional on Relay IN1/IN2)

```text
 ESP32 GPIO ──[1 kΩ]──┬──── B  BC547 (flat face toward you: C - B - E)
                      │        C ─────────── module IN / I/O pin (active-LOW input, module's own pull-up to its 5 V)
                   [10 kΩ]     E ─────────── common GND
                      │
                     GND
```
- GPIO HIGH (3.3 V) → ~2.6 mA base current → transistor saturates → module input pulled LOW → **relay/buzzer ON**.
- GPIO LOW / floating during boot → 10 kΩ holds base low → transistor OFF → module input pulled HIGH by its own circuit → **OFF**.
- This **inverts** the logic: `config.h` currently uses **`BUZZER_GPIO_ACTIVE_HIGH=1`** (BC547 confirmed on 2026-12-24) and **`RELAY_GPIO_ACTIVE_HIGH=0`** (direct active-LOW bench-verified `'r1h'` = OFF on 2026-12-24). **Only** set `RELAY_GPIO_ACTIVE_HIGH=1` if Relay IN1/IN2 are actually driven via BC547 transistors.
- Why not drive the 5 V module directly? A 3.3 V HIGH often cannot switch off a 5 V opto-input relay module (the opto LED still conducts ~ (5 − 3.3) V), and a floating pin at boot can click the relay. The open-collector stage fixes both and keeps GPIOs at safe 3.3 V levels.
- **Pinout (BC547, flat face toward you, legs down, left→right):** **`C – B – E`** (Collector – Base – Emitter). Confirm with a multimeter diode test (B→E & B→C ≈ 0.6–0.7 V) before powering.
- If a buzzer module has **no** onboard pull-up (bare 2-pin active buzzer), wire it high-side: buzzer + to 5 V, buzzer − to the collector (transistor sinks the current directly).

### 3.2 Relay outputs

```text
Relay CH1:  +5V(sep) ── COM   NO ── Pump(+)    Pump(−) ── GND(sep)
            Flyback diode 1N4007 (or 1N5819) across pump: band/cathode → Pump(+), anode → Pump(−)
            + 100 nF ceramic across the pump terminals
Relay CH2:  +5V(sep) ── COM   NO ── 220 Ω ── LED anode   LED cathode ── GND(sep)   (≈ 13.6 mA)
```
Relay module VCC/JD-VCC from the separate 5 V adapter; keep the VCC–JD-VCC jumper fitted unless you deliberately isolate the opto side. ❌ Verify relay coil voltage (5 V), contact rating, and whether the module is active-LOW (owner observed active LOW ✅).

### 3.3 MQ-2 analog divider

```text
MQ-2 AO ──[10 kΩ R_top]──┬── GPIO35          (100 nF from GPIO35 to GND recommended)
                          [10 kΩ R_bottom]
                          GND
V_gpio = V_AO × 10k / (10k + 10k) = V_AO / 2  → max 2.5 V for a 5 V module (safe below 3.3 V)
```
Firmware: `MQ2_DIVIDER_RATIO = 2.0`. If you keep the earlier **10 kΩ / 5 kΩ** divider (max 1.67 V, less resolution), set the ratio to **3.0**. A **10 kΩ / 15 kΩ** divider gives 3.0 V max — too close to the 3.3 V limit; not recommended. The divider is for the MQ-2 analog *input only*; the buzzer output does **not** need a divider (it uses the transistor stage).

The MQ-2 needs a 24–48 h first burn-in and ~1–3 min warm-up after each power-on. Readings are raw ADC / voltage only — **no ppm** is reported because the sensor is not calibrated.

### 3.4 Sensors and display (3.3 V side)
- DHT11: VCC → 3V3, DATA → GPIO4, GND. 3-pin modules include a pull-up; a bare 4-pin DHT11 needs **10 kΩ** DATA → 3V3.
- OLED 1.3" 4-pin I2C: VCC → 3V3, GND, SDA → 21, SCL → 22. Most modules include 4.7–10 kΩ pull-ups; add **4.7 kΩ** SDA/SCL → 3V3 only if missing. 1.3" modules are usually **SH1106** (firmware default); 0.96" are usually SSD1306. Firmware auto-detects address 0x3C/0x3D.

### 3.5 L298N and motors
- ESP32 3.3 V logic is accepted by L298 inputs (V_IH min 2.3 V) — no level shifter needed.
- Add **10 kΩ pulldowns on ENA and ENB** to GND so motors cannot start while the ESP32 boots/flashes.
- Motor noise suppression: 100 nF ceramic across each motor's terminals (optionally 2 × 47 nF terminal-to-case), twist motor leads, keep them away from the MQ-2/ADC wiring.
- Supply decoupling at the L298N 12 V input: 470–1000 µF / 25 V electrolytic + 100 nF ceramic.
- The L298 drops ≈ 2–3 V; a 12 V motor will see ≈ 9–10 V. L298N is rated 2 A per channel; a 12 W motor's stall current may exceed this ❌ — measure it. Use soft-start (firmware ramp 2 s) and the heatsink.

## 4. Component & resistor list (answer to "what other resistors are needed?")

| Qty | Part | Where | Status |
|---|---|---|---|
| 2 | 10 kΩ | MQ-2 divider (R_top, R_bottom) | required |
| 3 | 1 kΩ | BC547 base resistors (Buzzer confirmed; Relay 1/2 if using BC547) | required |
| 3 | 10 kΩ | BC547 base-to-GND pulldowns | required |
| 2 | 10 kΩ | ENA and ENB pulldowns to GND | strongly recommended |
| 1 | 220 Ω | Stage 5 LED series resistor | required |
| 0–1 | 10 kΩ | DHT11 data pull-up (only bare 4-pin sensor) | conditional |
| 0–2 | 4.7 kΩ | OLED SDA/SCL pull-ups (only if module lacks them) | conditional |
| 1–3 | **BC547 NPN** (`C-B-E`) | buzzer ×1 (confirmed); relay ×2 if driven via transistor | required |
| 1 | 1N4007 or 1N5819 | flyback across pump | required |
| 3 | 100 nF ceramic | across pump, Motor A, Motor B | required |
| 1 | 470–1000 µF 25 V | L298N 12 V input | required |
| 1 | 470 µF 10 V | relay/pump 5 V rail | required |
| 1 | 100 µF 10 V | ASUS 5 V rail at MQ-2 | recommended |
| 4 | 100 nF ceramic | supply decoupling (L298N, relay, MQ-2, OLED/DHT) | recommended |
| 1 | 100 nF ceramic | GPIO35 to GND (ADC filter) | recommended |
| 1 | 3 A slow-blow fuse + holder | 12 V line | recommended |
| 1 | Latching emergency power switch | 12 V + relay 5 V supplies | strongly recommended |
| 1 | Screw-terminal ground bus | star ground | required |

**Total resistors:** 10 kΩ × 7 (+1 conditional), 1 kΩ × 3, 220 Ω × 1, 4.7 kΩ × 0–2.
The previous 5 kΩ resistor is no longer needed if you adopt the 10k/10k divider.

## 5. Pre-power verification (record results here)

| Check | Method | Result |
|---|---|---|
| Continuity: no short 12 V↔GND, 5 V↔GND, 3V3↔GND | multimeter, power off | ❌ |
| Positive rails isolated from each other | multimeter | ❌ |
| BC547 pinout (C-B-E) | datasheet / diode test | ✅ buzzer / ❌ verify if used on relays |
| Relay active level & idle state at boot | power relay 5 V only, ESP32 unpowered → relays must stay OFF | ❌ |
| L298N ENA/ENB jumpers removed, 5V-EN state noted | visual | ❌ |
| Motor A running / stall current at 12 V | bench supply with current limit | ❌ |
| Motor B running / stall current at 12 V | bench supply | ❌ |
| Pump voltage / current | label + meter | ❌ |
| MQ-2 AO max voltage & divider output < 3.3 V | meter | ❌ |
| OLED controller (SH1106/SSD1306) & address | firmware boot log | ❌ |
| 12 V adapter sag with one motor starting | meter | ❌ |
