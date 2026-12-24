# TROUBLESHOOTING — Smart Waste-to-Wealth v4.0

## 1. ESP32 Hardware & Firmware

| Symptom | Likely Cause | Fix |
|---|---|---|
| Relay clicks ON during ESP32 boot/reset | Missing 2N2222A + 10 kΩ base pulldown, or direct GPIO drive with inverted flag | Verify transistor wiring (`HARDWARE_CONNECTIONS.md §3.1`) and `RELAY_GPIO_ACTIVE_HIGH` in `config.h`. Power relay 5 V with ESP32 unplugged — relays must stay OFF. |
| Motor spins briefly on reset | ENA/ENB floating during boot | Install 10 kΩ pulldowns from ENA (GPIO25) and ENB (GPIO33) to GND; remove onboard L298N ENA/ENB jumpers. |
| Stage 4 returns `POWER_BUDGET_UNVERIFIED` | Safety lock because Stage 1 Motor A is already ON and `HW_POWER_BUDGET_VERIFIED=0` | Expected with the 12 V 2 A adapter. Turn Stage 1 OFF first, or only enable `HW_POWER_BUDGET_VERIFIED=1` after measuring motor currents or upgrading to ≥ 12 V 5 A. |
| ESP32 reboots when motor/pump starts | Supply sag / missing decoupling / shared ground issue | Add 470–1000 µF across L298N 12 V, 470 µF across relay 5 V, 1N4007 flyback across pump, 100 nF across motor terminals. Never route motor current through breadboard or USB. |
| MQ-2 stuck at `FAULT` or `0` / `4095` | Loose AO jumper, wrong divider, unpowered heater | Check ASUS 5 V 2 A power on MQ-2, star ground, and 10k/10k divider output (< 2.5 V on GPIO35). Wait out warm-up (60 s default; first burn-in 24–48 h). |
| DHT11 reports `FAULT` / NaN | Bare 4-pin sensor missing pull-up, bad wire, reading too fast | Add 10 kΩ DATA→3V3 on bare sensors; confirm 3V3 power and GPIO4. |
| OLED blank | Wrong address or driver (`SH1106` vs `SSD1306`) or swapped SDA/SCL | Check Serial boot log for I2C scan (`0x3C` / `0x3D`), verify SDA=21 SCL=22, switch driver in `display` settings. |
| `SAFE_MODE` locked after crashes | ≥ 3 abnormal resets in 60 s (brownout / watchdog / panic) | Read Serial reset reason. Fix power/wiring before power-cycling cleanly. |
| Cloud shows `AUTH_FAILED` | Wrong API key, database URL, device email/password, or Email/Password auth disabled | Re-check `FIREBASE_SETUP.md`, verify device UID is listed under `/deviceAccounts/{deviceId}`, and confirm device NTP time synced (TLS certificates and Firebase tokens require valid date/time). |
| Cloud TLS handshake fails | Unsynced NTP clock or outdated root CA | Wait for Wi-Fi + NTP sync; refresh `ESP32_Firmware/include/root_ca.h` from `https://pki.goog/roots.pem` if Google rotates root CAs. |
| `pio run` fails to find COM port on upload | Missing CH340 driver or charge-only USB cable | Install WCH CH340 driver, use a data-capable USB cable, hold BOOT button if needed during upload. |

## 2. Firebase Realtime Database & Auth

| Symptom | Likely Cause | Fix |
|---|---|---|
| `Permission denied` on command write | User missing role in `/roles/{uid}`, role is `viewer`, bad `commandId` format, non-server `createdAt`, or extra field | Check `/roles/{uid}` is `"operator"` or `"admin"`, verify `commandId` matches `^c[0-9]{10,14}-[0-9a-f]{8}$`, and check `Documentation/DATABASE_SCHEMA.md §2.5`. |
| `Permission denied` on ESP32 telemetry write | Device UID not registered in `/deviceAccounts/{deviceId}` | Run `Firebase/scripts/provision.ps1` with the device account's UID. |
| Rules emulator fails to start | `JAVA_HOME` not pointing to JDK 21 | Set `$env:JAVA_HOME = 'E:\AndroidDev\jdk-21'` and prepend `$env:JAVA_HOME\bin` to `$env:PATH`. |
| Bandwidth approaching 10 GB/month | Multiple continuously open clients or short polling interval | Increase `telemetryIntervalMs` (e.g. 5000 ms) and `commandPollMs` (e.g. 2500–3000 ms) via `SET_SETTINGS`. |

## 3. Flutter App (Android & Windows)

| Symptom | Likely Cause | Fix |
|---|---|---|
| App shows `Stale telemetry` or `Device offline` while Firebase shows old values | Expected safety behavior — app tracks local receipt of `heartbeat.seq` changes rather than trusting cached DB data | Confirm ESP32 is powered, online, and publishing new heartbeat sequences. |
| `CONFLICT_CONTROL_LEASE` error | Another client (cloud or local) issued a command within `controlLeaseS` | Wait for the lease window to expire (default 10 s); `ALL_OFF` and `EMERGENCY_STOP` always bypass the lease. |
| Local pairing fails with lockout | 5 wrong PIN entries | Wait 60 s and retry with the correct 6–8 digit device PIN. |
| Local discovery finds nothing | Phone/PC on a different subnet, AP isolation, or Windows Firewall blocking UDP 4210 | Enter the ESP32 IP manually (or `192.168.4.1` on SoftAP `W2W-Setup-XXXX`); allow the app on Private networks in Windows Firewall. |
| `REPLAY` (HTTP 409) on local command | Counter out of sync after app reinstall or multi-device restore | App automatically resyncs once via `GET /api/pair/counter`; if persistent, re-pair with the device PIN. |
| In-app update check finds no updates | Repo is private, no release published yet, or rate-limited | Confirm `chittixninja441-a11y/Smart-Water-to-Wealth` is public and has at least one GitHub Release matching `vX.Y.Z`. |
| Android refuses to install updated APK | Different signing certificate (e.g. debug key vs CI keystore) | Configure `ANDROID_KEYSTORE_BASE64` in GitHub Secrets for consistent signing; otherwise uninstall the old APK before installing the new one. |
