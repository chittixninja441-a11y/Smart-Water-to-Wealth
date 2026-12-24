# Smart Waste-to-Wealth v4.0 — Flutter App

Cross-platform **Android** and **Windows x64** monitoring & control console for the **Smart Waste-to-Wealth** five-stage IoT exhibition system.

- **Developer:** Code with Akki
- **Institution:** LCIT College of Commerce & Science, Bilaspur (C.G.)
- **Department:** Department of Chemistry (`M.Sc. Chemistry — 3rd Semester`)
- **Contract:** Follows [`../Documentation/DATABASE_SCHEMA.md`](../Documentation/DATABASE_SCHEMA.md) v4.0

## Architecture

Clean layered structure under `lib/`:

- `lib/core/` — compile-time config & branding (`app_config.dart`), protocol constants & error mapping (`protocol_constants.dart`), industrial dark/light Material 3 theme (`app_theme.dart`), HMAC-SHA256 signer (`hmac_signer.dart`), command ID / ASCII / formatting helpers (`command_utils.dart`), semantic version parser (`semver.dart`), and `Result<T>`.
- `lib/domain/models/` — immutable models for `Telemetry`, `ReportedState`, `DesiredState`, `DeviceCommand`, `CommandAck`, `AlertItem`, `DeviceSettings`, `DisplayState`, `Heartbeat`, `EmergencyState`, `ConnectionStatus` + `LivenessEvaluator`, `UpdateInfo`, `PairedDevice`, `AuthSession`, and `DeviceSnapshot`.
- `lib/data/` — `SecureKvStore` (`flutter_secure_storage` with graceful fallback), `PreferencesStore` (`shared_preferences`), `FirebaseAuthClient` (REST Identity Toolkit + Secure Token refresh), `SseParser` + `RtdbClient` (REST + `text/event-stream` SSE), `UdpDiscoveryService` (port 4210), `LocalLanClient` (HMAC-SHA256 challenge-response pairing & signed requests with HTTP 409 counter resync), `UpdateService` (GitHub Releases API with ETag caching), `PendingCommandTracker`, and the unified `DeviceRepository` interface implemented by `CloudDeviceRepository`, `LocalDeviceRepository`, and `HybridDeviceRepository`.
- `lib/shared/widgets/` — reusable status pills, section cards, connectivity chips/banners, emergency confirm/rearm dialogs, command dispatch helper, and update banner/dialog.
- `lib/app/` — Riverpod 3 providers (`providers.dart`) and responsive navigation shell (`app_shell.dart`).
- `lib/features/` — 9 screens: Login, Dashboard, Controls, Live Monitoring, Alerts, Emergency, OLED Settings, Settings, and About.

### Why Firebase REST (Not Native Firebase SDK)?

Native `firebase_core`/`firebase_database` plugins do not provide production-ready Windows desktop parity alongside Android. Using Firebase's official HTTPS REST APIs (`accounts:signInWithPassword`, `accounts:sendOobCode`, `securetoken.googleapis.com/v1/token`, and RTDB REST + SSE streaming) gives **one identical, auditable codebase** across Android and Windows with zero C++ SDK bloat.

### Security Notes

- **Local LAN traffic:** `android:usesCleartextTraffic="true"` in `AndroidManifest.xml` is strictly for local LAN communication (`http://<lan-ip>/api/*`) with the ESP32 on the exhibition Wi-Fi or SoftAP (`192.168.4.1`). All Firebase Cloud traffic and GitHub release checks use **HTTPS**.
- **Pairing PIN never sent:** Pairing uses HMAC-SHA256 challenge-response (`proof = HMAC_SHA256(PIN, challenge:clientNonce)`). The shared `sessionKey` is derived independently on both sides and stored only in secure storage.
- **No secret logging:** PINs, session keys, Wi-Fi passwords, cloud passwords, and auth tokens are never logged.
- **Safety transparency:** Because this hardware revision has no actuator feedback sensors, controls explicitly distinguish *Commanded*, *ESP32 output (reported)*, and *Physical operation: Not verified (no feedback sensor)*. Remote Emergency Stop depends on connectivity and does not replace a physical power cutoff switch.

## Configuration

Provide Firebase defaults at build time via `--dart-define`:

```bash
flutter build apk --release \
  --dart-define=FIREBASE_API_KEY=<web-api-key> \
  --dart-define=FIREBASE_DB_URL=https://<project>-default-rtdb.firebaseio.com \
  --dart-define=W2W_DEVICE_ID=w2w-esp32-01
```

You can also edit `apiKey`, `databaseUrl`, and `deviceId` in-app under **Settings → Firebase Configuration**, or tap **Continue in Local Wi-Fi Mode** on the Login screen for fully offline exhibition operation.

## Android Release Signing

`android/app/build.gradle.kts` automatically loads signing keys from `Flutter_App/android/key.properties` when present:

```properties
storePassword=...
keyPassword=...
keyAlias=...
storeFile=release.jks
```

If `key.properties` is absent, Gradle falls back to debug signing so local builds still succeed.

## App Update Notifications

On startup and every 6 hours while running (toggleable in Settings), `UpdateService` queries:

`https://api.github.com/repos/chittixninja441-a11y/Smart-Water-to-Wealth/releases/latest`

It respects GitHub `ETag` (`304 Not Modified`) and rate limits (`403`/`429`), compares semantic versions (`vX.Y.Z`), and prompts the user to download the matching platform asset:
- **Android:** `SmartWasteToWealth-v<ver>.apk`
- **Windows:** `SmartWasteToWealth-v<ver>-windows-x64.zip`

## Development & Verification

```powershell
flutter pub get
dart format lib test
flutter analyze
flutter test
flutter build apk --release
flutter build windows --release
```
