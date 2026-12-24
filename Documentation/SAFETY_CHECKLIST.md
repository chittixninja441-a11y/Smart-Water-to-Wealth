# SAFETY_CHECKLIST — Smart Waste-to-Wealth v4.0

> Educational exhibition model. MQ-2 and DHT11 alarms are **demonstration features, not certified
> gas/fire safety systems**. The remote emergency stop depends on Wi-Fi/internet and is **not a
> substitute for the physical power cutoff switch**.

## Before every power-up
- [ ] Physical emergency power switch fitted and tested (cuts 12 V motor supply and relay/pump 5 V supply).
- [ ] All positive rails separate; star ground connected (HARDWARE_CONNECTIONS.md §2).
- [ ] No motor/pump current through the breadboard or ESP32.
- [ ] Flyback diode across pump, capacitors across motors, bulk capacitor on L298N input.
- [ ] ENA/ENB jumpers removed; 10 kΩ ENA/ENB pulldowns installed.
- [ ] Relays stay OFF when relay 5 V is powered and the ESP32 is unpowered or resetting.
- [ ] Motors mechanically secured; moving parts guarded from visitors' fingers.
- [ ] Water away from 12 V/5 V electronics; pump tubing secured; drip tray present.
- [ ] MQ-2 warmed up (≥ 1–3 min, first use 24–48 h burn-in); no smoke or flammable gas generated for demos.
- [ ] Device PIN and SoftAP password changed from defaults; Firebase rules deployed (no public write).

## Firmware safety behaviour (implemented, software-tested only)
- [x] All actuator pins forced OFF as the first action in `setup()`; no auto-restart after reboot.
- [x] Commands expire (TTL 3–60 s); duplicates and pre-boot commands rejected.
- [x] Emergency stop: motors disabled (EN=0, IN LOW), both relays OFF, start commands rejected until explicit reset with typed confirmation; sensors & alarms keep running; reset never restarts outputs.
- [x] Gas and temperature alarms run locally, independent of Wi-Fi/Firebase; optional auto-shutdown (default ON).
- [x] Communication-loss failsafe (default 30 s → ALL_OFF).
- [x] Simultaneous Stage 1 + Stage 4 motors blocked until power budget verified.
- [x] Motor max-run timeout (default 600 s) and soft-start ramp.
- [x] Crash-loop safe mode (≥ 3 abnormal resets in 60 s → actuators locked).
- [x] Task watchdogs on control loop and cloud task.

## Exhibition-day test (record date / initials)
| Test | Expected | Result |
|---|---|---|
| Power-on | all outputs OFF, OLED boot screen, buzzer chirp once | |
| Stage 1 ON/OFF from app | ack EXECUTED, motor A runs/stops | |
| Stage 1 + Stage 4 simultaneously | Stage 4 rejected `POWER_BUDGET_UNVERIFIED` | |
| App E-stop | all outputs OFF within ~2 s (cloud) / < 0.5 s (local), latched | |
| Start while latched | rejected `EMERGENCY_LOCKED` | |
| Rearm | requires typed confirmation; outputs stay OFF | |
| Gas alarm (lighter gas briefly near MQ-2, unlit, by supervisor only) | fast buzzer, outputs OFF, alert in app | |
| Temperature alarm (lower threshold temporarily) | double-pulse buzzer, LED OFF | |
| Unplug router | failsafe ALL_OFF after timeout; no restart when router returns | |
| Physical E-stop switch | all actuator power removed | |
