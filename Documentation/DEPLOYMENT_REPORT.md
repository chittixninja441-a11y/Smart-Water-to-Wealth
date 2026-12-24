# DEPLOYMENT_REPORT — Phase 2: Production Deployment Preparation (v4.0.0)

Date: 2026-12-23 · Developer: **Code with Akki** · Project: **Smart Waste-to-Wealth v4.0.0**

> [!CAUTION]
> **Hard Safety Holds Observed:**
> - **Physical hardware NOT flashed, energized, or activated** (damaged component reported — inspection required first).
> - **`HW_POWER_BUDGET_VERIFIED` confirmed `0`** (`ESP32_Firmware/include/config.h:51`, not overridden in `platformio.ini`).
> - **GitHub Release `v4.0.0` prepared as draft/local only — NOT published.**
> - **Firebase Spark free plan maintained — NO billing enabled, NO security rules weakened.**
> - **No passwords, private keys, or database secrets exposed or committed.**

---

## 1. Phase 2 Task Status Matrix

| # | Task | Status | Evidence / Blocker |
|---|---|---|---|
| 1 | Verify authenticated Firebase login (admin & operator) without exposing passwords | **PASS (2026-12-24)** | Owner executed [`Firebase/scripts/verify_live_auth.ps1`](../Firebase/scripts/verify_live_auth.ps1) locally (passwords stayed in RAM via SecureString). All 3 accounts authenticated: Admin (`Ok9wF6z41DV5Zh7LdFDGlpVMIMQ2`), Operator (`MRyqlV9rSZUaNogfnKpp7pdQfDK2`), ESP32 (`GSMQAKRO23Rt1kRUXhQmKGTzNgi2`). |
| 2 | Verify live Firebase role permissions & device-account isolation | **PASS (13 / 13 live + 19 / 19 emulator)** | Unauth live RTDB reads/writes returned **HTTP 401**. Live token-authenticated `verify_live_auth.ps1` (2026-12-24): Admin **4 / 4 PASS** (`admin` role, `/roles`, `/deviceAccounts`, `reportedState`), Operator **5 / 5 PASS** (`operator` role; HTTP 401 denied `/roles`, role escalation, telemetry write, emergency overwrite), ESP32 **4 / 4 PASS** (`/deviceAccounts` match, no human role, HTTP 401 denied other device & command creation). Emulator suite: **19 / 19 PASS**. |
| 3 | Test Android & Windows app login & dashboard connectivity | **PARTIAL (Windows smoke `PASS`; Android & live login `BLOCKED`)** | Windows EXE (`172,544` B) launched cleanly (`PID 24116`, `173.8 MB` WS); widget tests cover Login + Dashboard + all screens at 3 viewports (`23/23 PASS`). **No Android device/emulator attached** (`adb devices` empty). Live authenticated dashboard stream test requires owner login + inspected ESP32. |
| 4 | Prepare permanent Android release signing with secure keystore management | **PASS (2026-12-24)** | Permanent keystore created outside git (`E:\AKKI-Release-Keys\smart-waste-to-wealth-release.jks`, alias `w2w-release`, 10,000 days) + gitignored `Flutter_App/android/key.properties`. Rebuilt APK verified via `apksigner`: **`CN=Code with Akki, OU=Department of Chemistry, O=LCIT College of Commerce and Science, L=Bilaspur, ST=Chhattisgarh, C=IN`**, cert SHA-256 `ef74bd8cb3195ee0f683d6afe8f0695a51418cf387f01d98cca9be1ea778aabb`, APK SHA-256 `9485c59d68093447ddbce1af9d75b63534f53a8536d129f600528f9639be8f71`. |
| 5 | Verify GitHub repo config, Actions secrets, & release workflow | **BLOCKED (repo not initialized/pushed yet)** | Local workspace has `.git` = `False`. `GET https://api.github.com/repos/chittixninja441-a11y/Smart-Water-to-Wealth` returned **HTTP 404** (repo missing or private). `.github/workflows/release.yml` (`6,201` B) statically validated (`env:` secrets, `vars.W2W_DEVICE_ID` on both OSes, matching asset names). GitHub Actions secrets cannot be inspected/configured until repo exists and owner logs in / sets them. |
| 6 | Prepare GitHub Release `v4.0.0` (APK, Windows ZIP, ESP32 binaries, checksums, notes) — **DO NOT PUBLISH** | **PASS (Prepared locally; NOT published)** | Created [`Releases/RELEASE_NOTES_v4.0.0.md`](../Releases/RELEASE_NOTES_v4.0.0.md) and [`Releases/release_manifest_v4.0.0.json`](../Releases/release_manifest_v4.0.0.json) referencing all 5 verified artifacts + [`Releases/SHA256SUMS.txt`](../Releases/SHA256SUMS.txt). Exact draft command below — **not executed**. |
| 7 | Check API key restrictions & disable unauthorized public sign-up | **PASS (owner console screenshot + confirmation, 2026-12-24)** | Public `Enable create (sign-up)` unchecked & saved, `Email enumeration protection` ON, Spark `$0/month` confirmed via screenshot. GCP Web API key restricted to `Identity Toolkit API`, `Token Service API`, and `Firebase Realtime Database Management API` (`Application restrictions: None`); unused `firebaseappcheck` & `firebasevertexai` excluded (`UPDATE` confirmation). |
| 8 | Prepare ESP32 configuration & flashing guide | **PASS** | Created [`Documentation/ESP32_CONFIG_AND_FLASHING_GUIDE.md`](ESP32_CONFIG_AND_FLASHING_GUIDE.md) and updated [`Releases/Firmware/FLASHING.md`](../Releases/Firmware/FLASHING.md) to match final `firmware.bin` (`1,142,208` B, SHA-256 `fa945a52...`). |
| 9 | Create component-by-component hardware testing checklist | **PASS** | Created [`Documentation/COMPONENT_TESTING_CHECKLIST.md`](COMPONENT_TESTING_CHECKLIST.md) starting with mandatory damaged-component inspection (all checkboxes intentionally unchecked / `NOT PERFORMED`). |
| 10 | Update `PROJECT_MEMORY.md` and generate `DEPLOYMENT_REPORT.md` | **PASS** | Both updated accurately with zero secrets. |

---

## 2. Live Verification Checks Executed in Phase 2

- **Live RTDB unauthenticated write-deny:**
  - `PUT /roles/probe.json` → **HTTP 401 (DENIED)**
  - `PUT /devices/w2w-esp32-01/commands/c1766500000000-00000001.json` → **HTTP 401 (DENIED)**
- **Live APK signing certificate (`apksigner verify --print-certs`):**
  - Signer DN: `C=US, O=Android, CN=Android Debug` (**must be replaced before public distribution!**)
  - SHA-256 digest: `c6e7a5c3a22715f81959a9513073706e923db44717fa4f17cb6b065977585b83`
- **Connected Android devices (`adb devices`):** `0` attached.
- **GitHub repo check:** `HTTP 404` (`https://api.github.com/repos/chittixninja441-a11y/Smart-Water-to-Wealth`).
- **Workspace `.git`:** `False` (not initialized yet).
- **Firmware safety gate:** `HW_POWER_BUDGET_VERIFIED 0` verified in `ESP32_Firmware/include/config.h:51`.

---

## 3. Exact Owner Commands & Console Links (Manual Execution Required)

### A. Verify Live Firebase Roles & Isolation (Zero Password Exposure)
```powershell
cd e:\Smart-Waste-to-Wealth-system
.\Firebase\scripts\verify_live_auth.ps1
```

### B. Disable Public Sign-Up & Restrict Web API Key (Console)
1. **Firebase Auth — Disable Public Sign-Up:**
   - Open `https://console.firebase.google.com/project/smart-waste-to-wealth/authentication/settings`
   - Under **User actions**, **uncheck `Enable create (sign-up)`** → Save.
2. **GCP Console — Restrict Web API Key (`AIzaSyAO...RdQ`):**
   - Open `https://console.cloud.google.com/apis/credentials?project=smart-waste-to-wealth`
   - Open the browser/Web API key → under **API restrictions**, select **Restrict key** and allow ONLY:
     - **Identity Toolkit API**
     - **Token Service API**
     - **Firebase Realtime Database API**
   - *(Keep **Application restrictions** set to None if ESP32, Android, and Windows all share this key; HTTP referrer restrictions will break ESP32/desktop REST requests.)*

### C. Permanent Android Release Signing
```powershell
cd e:\Smart-Waste-to-Wealth-system
.\Flutter_App\scripts\setup_release_signing.ps1
cd Flutter_App
E:\FlutterDev\flutter\bin\flutter.bat build apk --release --dart-define-from-file=dart_defines.json
```
*(Back up `E:\AKKI-Release-Keys\smart-waste-to-wealth-release.jks` + password offline; update `Releases/Android/` & `Releases/SHA256SUMS.txt` after re-signing.)*

### D. Initialize Git, Configure Secrets & Draft GitHub Release (After Owner Approval Only)
```powershell
cd e:\Smart-Waste-to-Wealth-system
git init
git branch -M main
git add .
git status   # verify secrets.h, dart_defines.json, key.properties, *.jks are NOT staged!
git commit -m "Smart Waste-to-Wealth v4.0.0"
git remote add origin https://github.com/chittixninja441-a11y/Smart-Water-to-Wealth.git
git push -u origin main
```
Add GitHub Actions **Secrets** (`Settings → Secrets and variables → Actions`):
- `FIREBASE_API_KEY`, `FIREBASE_DB_URL`
- `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_PASSWORD`, `ANDROID_KEY_ALIAS`
- Variable: `W2W_DEVICE_ID = w2w-esp32-01`

Draft release command (**do NOT run until approved, and ensure repo is public for unauthenticated app update checks**):
```powershell
gh release create v4.0.0 --draft `
  --title "Smart Waste-to-Wealth v4.0.0" `
  --notes-file Releases\RELEASE_NOTES_v4.0.0.md `
  Releases\Android\SmartWasteToWealth-v4.0.0.apk `
  Releases\Windows\SmartWasteToWealth-v4.0.0-windows-x64.zip `
  Releases\Firmware\bootloader.bin `
  Releases\Firmware\partitions.bin `
  Releases\SHA256SUMS.txt
```
*(Also copy/upload `Releases\Firmware\firmware.bin` renamed to `w2w-firmware-v4.0.0.bin`, or let `.github/workflows/release.yml` build and publish clean CI artifacts automatically.)*

### E. Hardware Hold
Do **not** flash ESP32 or energize any physical component until the damaged component inspection in [`COMPONENT_TESTING_CHECKLIST.md §1`](COMPONENT_TESTING_CHECKLIST.md) passes.
