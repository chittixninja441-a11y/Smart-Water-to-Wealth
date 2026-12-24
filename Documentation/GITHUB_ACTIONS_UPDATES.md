# GitHub Actions CI/CD & In-App Update System

**Smart Waste-to-Wealth v4.0** — Code with Akki

This document explains how pushing a new version to GitHub automatically builds the Android APK, Windows desktop ZIP, and ESP32 firmware binaries, publishes a GitHub Release, and notifies installed apps so users get an in-app **Update available** banner and download button.

## 1. How It Works

```mermaid
flowchart LR
  DEV["Developer bumps version in\nFlutter_App/pubspec.yaml\nand pushes to main (or tag vX.Y.Z)"]
  GHA["GitHub Actions\n.github/workflows/release.yml"]
  T["Job: test\nflutter analyze + flutter test"]
  A["Job: android\nAPK release build"]
  W["Job: windows\nWindows x64 ZIP build"]
  F["Job: firmware\nPlatformIO esp32_main build"]
  REL["GitHub Release vX.Y.Z\n+ SHA256SUMS.txt"]
  APP["Installed Android / Windows App\npolls /releases/latest"]
  DEV --> GHA
  GHA --> T
  GHA --> F
  T --> A
  T --> W
  A --> REL
  W --> REL
  F --> REL
  REL --> APP
```

1. Single version source: `Flutter_App/pubspec.yaml` (`version: 4.0.0+1`).
2. Workflow `.github/workflows/release.yml` runs on pushes to `main` touching `Flutter_App/**`, `ESP32_Firmware/**`, or the workflow file, on `v*.*.*` tags, or via manual `workflow_dispatch`.
3. The `version` job extracts `X.Y.Z` from `pubspec.yaml` and checks if tag `vX.Y.Z` already has a GitHub Release.
   - If the release already exists, tests and builds still run as CI verification without republishing.
   - If the release does not exist (or the workflow was triggered by pushing a `v*.*.*` tag), the `release` job publishes:
     - `SmartWasteToWealth-vX.Y.Z.apk`
     - `SmartWasteToWealth-vX.Y.Z-windows-x64.zip`
     - `w2w-firmware-vX.Y.Z.bin`, `bootloader.bin`, `partitions.bin`
     - `SHA256SUMS.txt`
4. Installed apps check `https://api.github.com/repos/chittixninja441-a11y/Smart-Water-to-Wealth/releases/latest` at startup and every 6 hours (ETag-cached to respect GitHub rate limits). When the release tag is newer than the running app version (semantic compare), the app shows an **Update available vX.Y.Z** banner/dialog with release notes and a platform-matched download button (`.apk` on Android, `-windows-x64.zip` on Windows).

> **Note:** Automatic update checking requires the GitHub repository to be **public** (unauthenticated GitHub API returns 404 for private repos). It can be toggled off in **Settings → Check for updates**.

## 2. How to Release an Update

1. Update `version:` in `Flutter_App/pubspec.yaml`, for example from `4.0.0+1` to `4.1.0+2`.
2. Update `CHANGELOG.md` (and `FW_VERSION` in `ESP32_Firmware/include/version.h` if firmware changed).
3. Commit and push to `main`:
   ```powershell
   git add .
   git commit -m "Release v4.1.0"
   git push origin main
   ```
4. Wait for the **Build & Release** GitHub Actions workflow to finish green.
5. Open any installed Android or Windows app (or tap **Check for updates now** in Settings) — the update notification appears automatically.

## 3. Recommended Repository Secrets & Variables

Configure under **GitHub Repo → Settings → Secrets and variables → Actions**:

| Name | Type | Purpose |
|---|---|---|
| `FIREBASE_API_KEY` | Secret | Passed via `--dart-define=FIREBASE_API_KEY=...` into release builds (optional; can also be entered in-app) |
| `FIREBASE_DB_URL` | Secret | Passed via `--dart-define=FIREBASE_DB_URL=...` into release builds |
| `W2W_DEVICE_ID` | Variable | Defaults to `w2w-esp32-01` |
| `ANDROID_KEYSTORE_BASE64` | Secret | Base64-encoded release `.jks` keystore so in-place Android upgrades preserve app data and signature |
| `ANDROID_KEYSTORE_PASSWORD` | Secret | Keystore password |
| `ANDROID_KEY_PASSWORD` | Secret | Key password |
| `ANDROID_KEY_ALIAS` | Secret | Key alias |

Without `ANDROID_KEYSTORE_BASE64`, CI builds a **debug-signed** APK with a warning; Android will refuse an in-place upgrade if the signing key differs from the previously installed build.

## 4. Generating an Android Release Keystore (Local, Never Commit)

```powershell
keytool -genkey -v -keystore release.jks -keyalg RSA -keysize 2048 -validity 10000 -alias w2w
[Convert]::ToBase64String([IO.File]::ReadAllBytes("release.jks")) | Set-Clipboard
```

Paste the clipboard value into the `ANDROID_KEYSTORE_BASE64` GitHub secret. Keep `release.jks` backed up outside git (`.gitignore` already excludes `*.jks`, `*.keystore`, and `key.properties`).

## 5. Git Remote Note

The owner snippet references `https://github.com/chittixninja441-a11y/Smart-Water-to-Wealth.git`. Verify the repository exists and check its visibility before pushing. The agent does **not** push to GitHub automatically.
