# ESP32 Configuration & Flashing Guide — Smart Waste-to-Wealth v1.1.0

> [!CAUTION]
> **DO NOT FLASH OR ENERGIZE HARDWARE YET.** A damaged component has been reported and requires physical inspection first. Complete Section 1 of [COMPONENT_TESTING_CHECKLIST.md](COMPONENT_TESTING_CHECKLIST.md) and keep `HW_POWER_BUDGET_VERIFIED=0` until motor currents are measured with a bench supply/multimeter.

## 1. Safety & Build Configuration (`ESP32_Firmware/include/config.h`)

| Macro | Value | Purpose |
|---|---|---|
| `PIN_PROFILE_SPEC_PROVISIONAL` | unset (`OWNER_2026_12` active) | Owner pin map: `ENA=25, IN1=26, IN2=27, IN3=14, IN4=13, ENB=33, R1=18, R2=19, MQ2=35, DHT=4, BZ=23, SDA=21, SCL=22` |
| `HW_POWER_BUDGET_VERIFIED` | **`0` (locked)** | Blocks simultaneous Stage 1 + Stage 4 motors (`ALL_ON` returns `PARTIAL` skipping Stage 4) |
| `RELAY_GPIO_ACTIVE_HIGH` | `0` | Direct active-LOW 5 V relay module (bench-verified `'r1h'` = OFF). Set `1` **only** if wired via a **BC547** NPN inverter |
| `BUZZER_GPIO_ACTIVE_HIGH` | `1` | Matches **BC547** NPN open-collector inverter (flat face toward you: `C-B-E`; active-LOW 5 V buzzer module) |
| `MQ2_DIVIDER_RATIO` | `2.0` | Matches 10 kΩ / 10 kΩ voltage divider (`max 2.5 V` at GPIO35). Set `3.0` only if keeping 10 kΩ / 5 kΩ |
| `DEFAULT_DEVICE_PIN` | `<YOUR_6_TO_8_DIGIT_PIN>` | **Change immediately after first boot** via Serial `pin <6-8 digits>` or `POST /api/pin` |
| `DEFAULT_SOFTAP_PASS` | `<YOUR_SOFTAP_PASSWORD>` | **Change immediately** for exhibition security |

TLS verification uses bundled Google Trust Services roots (`ESP32_Firmware/include/root_ca.h`); **`setInsecure()` is never used**.

## 2. Credentials Setup (Local, Gitignored)

Edit [`ESP32_Firmware/include/secrets.h`](../ESP32_Firmware/include/secrets.h) (already gitignored — **never commit**):

```cpp
#define DEFAULT_WIFI_SSID    "YourExhibitionWiFi"
#define DEFAULT_WIFI_PASS    "YourWiFiPassword"
#define DEFAULT_SOFTAP_PASS  "YourStrongApPassword"
#define DEFAULT_DEVICE_PIN   "<YOUR_6_TO_8_DIGIT_PIN>"  // 6-8 digits, not default

#define DEFAULT_FB_API_KEY   "<YOUR_FIREBASE_API_KEY>"
#define DEFAULT_FB_DB_URL    "https://smart-waste-to-wealth-default-rtdb.firebaseio.com"
#define DEFAULT_FB_EMAIL     "your-esp32-device-email"
#define DEFAULT_FB_PASS      "your-esp32-device-password"
```

Runtime NVS values provisioned via Serial or Local LAN API always override `secrets.h`.

## 3. Flashing (Only After Hardware Inspection Passes)

Disconnect **12 V motor power** and **relay 5 V power** before connecting USB for the first flash. Only connect the bare ESP32 via a data-capable USB cable.

### Option A — PlatformIO (recommended when rebuilding with your updated `secrets.h`)
```powershell
cd e:\Smart-Waste-to-Wealth-system\ESP32_Firmware
E:\Tools\Python312\Scripts\pio.exe run -e esp32_main -t upload --upload-port COMx
E:\Tools\Python312\Scripts\pio.exe device monitor -b 115200 --port COMx
```

### Option B — Prebuilt binaries (`esptool.py`, from `Releases/Firmware/`)
See exact offsets and checksums in [Releases/Firmware/FLASHING.md](../Releases/Firmware/FLASHING.md):
- `0x1000` → `bootloader.bin` (`17,536` B)
- `0x8000` → `partitions.bin` (`3,072` B)
- `0xe000` → `boot_app0.bin` (from PlatformIO Arduino package)
- `0x10000` → `firmware.bin` (`1,142,208` B)

*(Note: verify `SHA256SUMS.txt` before flashing.)*

## 4. Runtime Provisioning (Serial 115200 baud or Local LAN API)

### Via USB Serial Monitor (`115200` baud, newline enabled)
```text
status
wifi <ssid> <password>
cloud <apiKey> https://smart-waste-to-wealth-default-rtdb.firebaseio.com <deviceEmail> <devicePassword> w2w-esp32-01
pin <new6to8DigitPin>
```
*(Passwords are never echoed back on Serial.)*

Reset NVS if needed: `factory-reset CONFIRM`

### Via Flutter App (Local Wi-Fi Mode — Offline)
1. Connect phone/PC to ESP32 SoftAP `W2W-Setup-XXXX` (password printed on Serial or `DEFAULT_SOFTAP_PASS`).
2. Open the app → **Continue in Local Wi-Fi Mode** (or **Connectivity → Local Wi-Fi**).
3. Open **Settings → Local Wi-Fi Pairing & Provisioning** → tap **Use SoftAP 192.168.4.1** (or **Scan LAN (UDP 4210)**).
4. Enter the 6–8 digit pairing PIN → **Pair with ESP32** (PIN is never sent over the network; HMAC-SHA256 challenge-response derives a session key).
5. Use **Provision ESP32 Wi-Fi (STA)** and **Provision Cloud Account to ESP32** (reboot requires all actuators OFF).

## 5. First-Boot Verification on Serial Log
Expect:
1. All actuator GPIOs forced OFF immediately.
2. `Pin profile: OWNER_2026_12`
3. OLED I2C scan result (`0x3C` or `0x3D`, or cleanly continuing if no OLED attached).
4. Single 60 ms startup buzzer chirp (once buzzer stage is connected & tested).
5. Wi-Fi connect + NTP time sync (required for TLS certificate validation).
6. `[CLOUD] Authenticated with Firebase Identity Toolkit` → `[CLOUD] Bootstrap complete (meta written, queues wiped)`.

## 6. Production Hardening Reminder
- `ConfigManager` stores `pin_hmac` in NVS so the ESP32 can verify §4.1 `HMAC_SHA256(key = PIN, ...)`. Enable **ESP32 Flash Encryption / NVS Encryption** before untrusted physical deployment.
- Keep `HW_POWER_BUDGET_VERIFIED=0` unless combined Motor A + Motor B current draw is measured well within the power supply and L298N limits (2 A/ch).
