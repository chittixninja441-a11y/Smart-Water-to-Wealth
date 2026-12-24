# Flashing Smart Waste-to-Wealth v4.0 ESP32 Firmware

> **HARDWARE HOLD — Documentation only.** Do **not** flash or energize physical hardware until the damaged component and all wiring have been inspected (`Documentation/COMPONENT_TESTING_CHECKLIST.md`). These commands were NOT executed automatically.

Target hardware: 30-pin ESP32 DevKit (`esp32dev`, ESP32-WROOM-32, CH340 USB-to-Serial, 4 MB flash).

Replace `COMx` with the actual serial port (e.g., `COM3` on Windows or `/dev/ttyUSB0` on Linux).

## Option 1 — PlatformIO (Recommended)

From `ESP32_Firmware/`:

```powershell
E:\Tools\Python312\Scripts\pio.exe run -e esp32_main -t upload --upload-port COMx
```

Serial monitor (115200 baud):

```powershell
E:\Tools\Python312\Scripts\pio.exe device monitor -b 115200 --port COMx
```

To build/upload the alternate provisional pin profile instead:

```powershell
E:\Tools\Python312\Scripts\pio.exe run -e esp32_spec_provisional -t upload --upload-port COMx
```

## Option 2 — `esptool.py` Prebuilt Binaries

Release binaries in this folder (`Releases/Firmware/`):

| File | Flash Offset | Size | SHA-256 |
|---|---:|---:|---|
| `bootloader.bin` | `0x1000` | 17,536 bytes | `3d234a7471f67b013686dabd4dee7c1fa915c9928463616a94bc9297acf1abf8` |
| `partitions.bin` | `0x8000` | 3,072 bytes | `148b959cbff1c38aa8e1d5c0ba9d612c54997b945e56a63f41223eef650653a1` |
| `boot_app0.bin` | `0xe000` | (from PIO core package) | see path below |
| `firmware.bin` | `0x10000` | 1,142,208 bytes | `fa945a527d6d4afb325ce4d8ae8d940051ad119e5b3d9e63111611aee042531d` |

`boot_app0.bin` location in the local PlatformIO installation:

```text
C:\Users\ankit\.platformio\packages\framework-arduinoespressif32@3.20017.241212+sha.dcc1105b\tools\partitions\boot_app0.bin
```

(Also available under `C:\Users\ankit\.platformio\packages\framework-arduinoespressif32\tools\partitions\boot_app0.bin`.)

Command (run from `Releases\Firmware\`):

```powershell
E:\Tools\Python312\python.exe -m esptool --chip esp32 --port COMx --baud 460800 `
  --before default_reset --after hard_reset write_flash -z `
  --flash_mode dio --flash_freq 40m --flash_size 4MB `
  0x1000 bootloader.bin `
  0x8000 partitions.bin `
  0xe000 "C:\Users\ankit\.platformio\packages\framework-arduinoespressif32@3.20017.241212+sha.dcc1105b\tools\partitions\boot_app0.bin" `
  0x10000 firmware.bin
```

If using the `esptool.py` executable directly on Linux/macOS:

```bash
esptool.py --chip esp32 --port /dev/ttyUSB0 --baud 460800 \
  --before default_reset --after hard_reset write_flash -z \
  --flash_mode dio --flash_freq 40m --flash_size 4MB \
  0x1000 bootloader.bin \
  0x8000 partitions.bin \
  0xe000 ~/.platformio/packages/framework-arduinoespressif32/tools/partitions/boot_app0.bin \
  0x10000 firmware.bin
```

## Verify Checksums

```powershell
Get-Content SHA256SUMS.txt
Get-FileHash bootloader.bin, firmware.bin, partitions.bin -Algorithm SHA256
```

## First Boot Safety Checklist

1. Disconnect motor power (12 V) on first flash; test logic and Serial output at 115200 baud first.
2. Confirm `Pin profile: OWNER_2026_12` matches actual wiring before energizing motors or relays.
3. Verify relay and buzzer polarity (`RELAY_GPIO_ACTIVE_HIGH=1`, `BUZZER_GPIO_ACTIVE_HIGH=1` assume 2N2222A NPN open-collector stages).
4. Provision Wi-Fi, Firebase credentials, and a non-default 6–8 digit pairing PIN via Serial or Local LAN API.
5. `HW_POWER_BUDGET_VERIFIED` defaults to `0`: Stage 1 and Stage 4 motors will not run simultaneously until combined current draw is measured on hardware.
