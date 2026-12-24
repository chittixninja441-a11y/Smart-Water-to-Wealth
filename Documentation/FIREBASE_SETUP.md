# Firebase Setup Guide — Smart Waste-to-Wealth (Spark Plan, v4.0)

This guide walks the project owner through provisioning and deploying the **Firebase Realtime Database (RTDB)** backend for the Smart Waste-to-Wealth exhibition IoT system.

> [!IMPORTANT]
> **Free Spark Plan Only.** This backend uses **no Cloud Functions**, **no Cloud Storage**, and **no billing account**. Do **not** upgrade to the Blaze plan or enable billing.

> [!CAUTION]
> **Security Rules & Secrets.**
> - Start RTDB in **locked mode** (`.read: false`, `.write: false`). **Never** deploy public rules (`true`).
> - **Never** commit secrets to Git: `secrets.h`, `*service-account*.json`, `*-firebase-adminsdk-*.json`, `.env`, `google-services.json`, or `database.seed.local.json`.
> - Put the ESP32 device UID **only** in `/deviceAccounts/{deviceId}` — **never** in `/roles`.

---

## Prerequisites

- Google account signed into Firebase Console and Firebase CLI (`firebase login`)
- Installed locally:
  - Node.js (tested with v24.18.0)
  - Firebase CLI (`firebase-tools`, tested with v16.0.1)
  - JDK 21 (for running the local RTDB emulator test suite; e.g. `E:\AndroidDev\jdk-21`)

Check your CLI login (do **not** create projects or deploy until you have reviewed all steps):

```powershell
firebase --version
firebase projects:list --non-interactive
```

---

## 1. Create the Firebase Project (Manual Console Step)

1. Open [Firebase Console](https://console.firebase.google.com/) and click **Add project**.
2. Choose a project name (for example `smart-waste-to-wealth`) and note the generated **Project ID** (replace `your-firebase-project-id` in commands below — you can optionally update [`.firebaserc`](../Firebase/.firebaserc), or pass `-ProjectId` explicitly to the scripts).
3. Google Analytics is **not required** (keep it disabled for simplicity).
4. Verify the project remains on the **Spark (free)** plan.

---

## 2. Create Realtime Database in Locked Mode

1. In Firebase Console, go to **Build → Realtime Database → Create Database**.
2. Choose the region closest to the exhibition venue (e.g., `asia-southeast1` or `us-central1`).
3. Select **Start in locked mode** (default deny) and click **Enable**.
4. Copy the exact **database URL**, e.g.:
   `https://<project-id>-default-rtdb.<region>.firebasedatabase.app`
   (For `us-central1` it may be `https://<project-id>-default-rtdb.firebaseio.com`.)

---

## 3. Enable Email/Password Authentication & Create Accounts

1. Go to **Build → Authentication → Get started**.
2. Under **Sign-in method**, enable **Email/Password** (leave "Email link (passwordless)" disabled).
3. Go to **Users → Add user** and create dedicated accounts with **strong, unique passwords**:
   - **Admin** (owner): e.g. `admin@w2w-exhibition.example`
   - **Operator(s)** (booth staff): e.g. `operator1@w2w-exhibition.example`
   - **Viewer** (optional read-only display/judge account): e.g. `viewer@w2w-exhibition.example`
   - **ESP32 Device** (`w2w-esp32-01`): e.g. `esp32-01@w2w-exhibition.example`
4. Copy the **User UID** for each account from the **Users** table.
5. **Recommended hardening:** Under **Authentication → Settings → User actions**, disable **Enable create (sign-up)** so strangers cannot self-register accounts using your public Web API key.

> [!WARNING]
> Record the ESP32 email/password only in your local password manager and local device provisioning config. Never share human operator passwords with the ESP32 or vice versa.

---

## 4. Provision `/roles` and `/deviceAccounts`

Use [`Firebase/scripts/provision.ps1`](../Firebase/scripts/provision.ps1). It performs a multi-path RTDB PATCH (`firebase database:update / <tempJson>`) so it updates only `/roles/<uid>` and `/deviceAccounts/<deviceId>` without wiping `/devices` data. It contains no secrets and refuses placeholder UIDs or assigning a human role to the device UID.

Reference schema template: [`Firebase/database.seed.example.json`](../Firebase/database.seed.example.json).

First run a **dry run** from `Firebase\`:

```powershell
cd e:\Smart-Waste-to-Wealth-system\Firebase
.\scripts\provision.ps1 `
  -ProjectId "<your-project-id>" `
  -AdminUid "<ADMIN_UID>" `
  -OperatorUid "<OPERATOR_UID>" `
  -ViewerUid "<VIEWER_UID>" `
  -DeviceId "w2w-esp32-01" `
  -DeviceUid "<ESP32_DEVICE_UID>" `
  -DryRun
```

Review the printed JSON patch, then run again **without `-DryRun`**:

```powershell
.\scripts\provision.ps1 `
  -ProjectId "<your-project-id>" `
  -AdminUid "<ADMIN_UID>" `
  -OperatorUid "<OPERATOR_UID>" `
  -ViewerUid "<VIEWER_UID>" `
  -DeviceId "w2w-esp32-01" `
  -DeviceUid "<ESP32_DEVICE_UID>"
```

You can pass multiple operators or viewers as arrays: `-OperatorUid "uid1","uid2"`.

Verify in **Firebase Console → Realtime Database → Data** that:
- `/roles/<ADMIN_UID>` = `"admin"`
- `/roles/<OPERATOR_UID>` = `"operator"`
- `/roles/<VIEWER_UID>` = `"viewer"`
- `/deviceAccounts/w2w-esp32-01` = `"<ESP32_DEVICE_UID>"`
- `<ESP32_DEVICE_UID>` does **not** appear under `/roles`.

---

## 5. Run Local Rules Tests & Deploy RTDB Rules

Always generate rules from [`Firebase/tools/build_rules.js`](../Firebase/tools/build_rules.js) — never hand-edit [`Firebase/database.rules.json`](../Firebase/database.rules.json).

### Run the emulator test suite locally

> [!NOTE]
> `firebase-tools@16` requires **JDK 25+** for the RTDB emulator. If you only have JDK 21 installed (e.g. `E:\AndroidDev\jdk-21`), invoke `npx --yes firebase-tools@15` instead of global `firebase` (or upgrade to JDK 25+).

```powershell
$env:JAVA_HOME = "E:\AndroidDev\jdk-21"
$env:PATH = "$env:JAVA_HOME\bin;$env:PATH"
cd e:\Smart-Waste-to-Wealth-system\Firebase\tests
npm install
# With JDK 25+ (firebase-tools@16):
firebase emulators:exec --only database --project demo-w2w "npm test"
# With JDK 21 (firebase-tools@15):
npx --yes firebase-tools@15 emulators:exec --only database --project demo-w2w "npm test"
```

(From `Firebase\` directly, replace `"npm test"` with `"npm --prefix tests test"`.)

### Deploy rules using `deploy_rules.ps1`

Preview with `-DryRun` first (regenerates `database.rules.json` without deploying):

```powershell
cd e:\Smart-Waste-to-Wealth-system\Firebase
.\scripts\deploy_rules.ps1 -ProjectId "<your-project-id>" -DryRun
```

Deploy to your real project (optionally pass `-RunTests -JavaHome "E:\AndroidDev\jdk-21"` to gate deployment on the emulator suite):

```powershell
.\scripts\deploy_rules.ps1 -ProjectId "<your-project-id>" -RunTests -JavaHome "E:\AndroidDev\jdk-21"
```

Verify in **Firebase Console → Realtime Database → Rules** that the published rules start with `".read": false` and `".write": false` at the root.

---

## 6. Obtain & Restrict the Web API Key

1. In Firebase Console, go to **Project settings → General**.
2. Copy the **Web API Key** (if none is shown, add a Web app under **Your apps** without enabling Hosting).
3. Open **Google Cloud Console → APIs & Services → Credentials**, select the Browser/Web API key created by Firebase, and click **Edit API key**:
   - Under **API restrictions**, select **Restrict key** and allow only the APIs needed by Email/Password Auth and RTDB REST/SDK:
     - **Identity Toolkit API**
     - **Token Service API** (Secure Token API)
     - **Firebase Realtime Database API**
     - **Firebase Installations API** (if used by Flutter plugins)
   - Under **Application restrictions**: note that **HTTP referrers** block desktop/mobile/ESP32 REST requests that do not send a matching `Referer` header. Leave application restriction as **None** (while relying on strict API restrictions, disabled self-signup, strong passwords, and RTDB security rules) if both ESP32 and Flutter Windows/Android share the same key — or create a separate restricted key per platform.
4. Click **Save**.

> [!NOTE]
> A Firebase Web API key identifies your project and is not a master secret, **provided** self-signup is disabled, API restrictions are configured, and RTDB security rules enforce authentication and role checks on every node (as deployed above).

---

## 7. Configure the ESP32 Firmware

Provide the following five values to the ESP32 **locally** (never commit them to Git):
- `apiKey` — restricted Firebase Web API key
- `databaseUrl` — RTDB URL from Step 2 (no trailing slash)
- `email` — ESP32 device account email from Step 3
- `password` — ESP32 device account password from Step 3
- `deviceId` — `w2w-esp32-01` (must match `/deviceAccounts/{deviceId}`)

Supported local provisioning options (per [`DATABASE_SCHEMA.md` §4.3](./DATABASE_SCHEMA.md#43-endpoints)):
1. **Local HTTP API (recommended for exhibition setup):** Pair with the ESP32 over SoftAP (`W2W-Setup-XXXX`) or LAN and send a signed `POST /api/cloud` request with `{ "apiKey", "databaseUrl", "email", "password", "deviceId" }`. Credentials are stored in NVS and the password is never returned.
2. **Local `secrets.h` (compile-time, gitignored):** Put credentials in `ESP32_Firmware/include/secrets.h` (which is ignored by the root `.gitignore`). Verify with `git status` before committing that `secrets.h` is never tracked.

---

## 8. Configure the Flutter App

The Flutter app accepts Firebase configuration via its in-app **Settings** screen (recommended for booth flexibility) or compile-time `--dart-define` values during builds (avoid hardcoding passwords in source code):

```powershell
# Example build-time flags (do not commit credentials)
flutter run `
  --dart-define=FIREBASE_API_KEY=<WEB_API_KEY> `
  --dart-define=FIREBASE_DATABASE_URL=https://<project-id>-default-rtdb.<region>.firebasedatabase.app `
  --dart-define=W2W_DEVICE_ID=w2w-esp32-01
```

Sign in at runtime with an **operator**, **admin**, or **viewer** email/password account from Step 3. Do **not** sign the Flutter app in with the ESP32 device account.

---

## 9. Spark Plan Limits & Bandwidth Budget

Per [`DATABASE_SCHEMA.md` §5](./DATABASE_SCHEMA.md#5-bandwidth-estimate-spark-plan-1-gb-stored-10-gbmonth-download), Spark free tier limits are **1 GB stored** and **10 GB/month downloaded** (uploads are not billed as download):

| Flow | Approx. size (incl. HTTP overhead) | Rate | Per hour |
|---|---:|---|---:|
| Device telemetry PUT (upload) | ~0.9 KB | every 3 s | 1.1 MB up |
| Device command poll GET (`null` response) | ~0.4 KB | every 1.5 s | 0.96 MB down |
| Device heartbeat PUT (upload) | ~0.4 KB | every 6 s | 0.24 MB up |
| App stream of `telemetry/latest` + `heartbeat` + `reportedState` (per open app) | ~1.4 KB | every 3 s | 1.7 MB down |
| **Total download (1 device + 2 open apps)** | | | **≈ 4.4 MB/h ≈ 105 MB/day (24 h)** |

- **8-hour exhibition day:** ≈ 35 MB download.
- **24/7 continuous month:** ≈ 3.2 GB/month — well inside the **10 GB/month** Spark limit.
- **Storage is bounded** by fixed ring buffers: `telemetry/history` (120 slots × ~0.6 KB) and `alerts/log` (50 slots).
- To reduce bandwidth further during quiet periods, operators can raise `telemetryIntervalMs` (up to `30000` ms) and `commandPollMs` (up to `10000` ms) via `SET_SETTINGS`.

Monitor live usage in **Firebase Console → Usage and billing** (Spark tier shows quotas without enabling billing).

---

## 10. Security Checklist Before Exhibition

- [ ] Project is on the **Spark** plan; billing is **not** enabled.
- [ ] RTDB rules deployed via `deploy_rules.ps1`; root has `".read": false`, `".write": false`.
- [ ] Rules test suite passes 100% against the local RTDB emulator.
- [ ] Email/Password self-signup is disabled in Authentication settings.
- [ ] Device UID is in `/deviceAccounts/w2w-esp32-01` and **not** in `/roles`.
- [ ] Web API key is restricted in Google Cloud Console to required Firebase APIs only.
- [ ] `git status` confirms no `secrets.h`, `*.json` service keys, `.env`, or local seed files are tracked.
