# DATABASE_SCHEMA & COMMAND PROTOCOL — Smart Waste-to-Wealth (v1.1.0)

This file is the **single contract** shared by the ESP32 firmware, the Flutter app, and the
Firebase Realtime Database (RTDB) security rules. Change it first, then change code.

- Default device ID: `w2w-esp32-01` (pattern `^[a-z0-9-]{3,32}$`).
- All timestamps are **epoch milliseconds (UTC)**. Cloud command timestamps are produced by
  the RTDB server (`{".sv":"timestamp"}`); device timestamps come from NTP (`0` when not synced).
- JSON keys are camelCase. Booleans are real JSON booleans.

---

## 1. Top-level tree

```text
/roles/{uid}                      "admin" | "operator" | "viewer"        (written by admins only)
/deviceAccounts/{deviceId}        "<uid of the ESP32 device account>"    (written by admins only)
/feedback/{entryId}               public create-only exhibition feedback (read: viewer+, delete: admin)
/devices/{deviceId}/
    meta/                         device-written identity
    telemetry/latest              device-written, overwritten every interval
    telemetry/history/{slot}      device-written ring buffer, slot = "s000".."s119" (bounded)
    desiredState/                 operator-written "commanded state" (informational ONLY)
    reportedState/                device-written actual output state
    commands/{commandId}          operator-created, device-deleted after processing
    acknowledgements/{commandId}  device-written, pruned by device (keeps last 20)
    alerts/active/{alertType}     device-written current alarm states
    alerts/log/{slot}             device-written ring buffer, slot = "a00".."a49"
    settings/                     device-written APPLIED settings (change via SET_SETTINGS command)
    display/                      device-written APPLIED OLED state (change via SET_DISPLAY command)
    diag/                         device-written Self-Run Diagnostics report (boot, RUN_DIAG, Serial `diag`)
    heartbeat/                    device-written liveness
    emergency/                    device-written emergency latch state
    adminSecrets/{deviceId}/wifi  admin-written pending Wi-Fi change (top-level so viewer+ /devices read never cascades)
```

**Safety rule:** the device NEVER reconciles itself to `desiredState`. `desiredState` only
records what operators last commanded, so the UI can show *commanded vs reported*. After a
reboot or a connection recovery, all actuators stay OFF / unchanged until a fresh, valid,
non-expired command arrives.

---

## 2. Node definitions

### 2.1 `meta`
```json
{ "deviceId": "w2w-esp32-01", "name": "Smart Waste-to-Wealth Model",
  "fwVersion": "1.1.0", "board": "esp32dev", "pinProfile": "OWNER_2026_12",
  "bootAt": 1766500000000, "resetReason": "POWERON" }
```

### 2.2 `telemetry/latest` (and each `telemetry/history/{slot}`)
```json
{
  "seq": 1532,                 // increments every publish (monotonic since boot)
  "ts": 1766500000000,         // device NTP time, 0 if unsynced
  "uptimeMs": 4593000,
  "gas":  { "raw": 812, "voltage": 0.65, "sensorVoltage": 1.31, "pct": 19.8,
            "state": "WARMUP|NORMAL|ALARM|FAULT", "threshold": 1800, "warmupLeftS": 0 },
  "dht":  { "tempC": 31.0, "humidity": 58.0, "ok": true, "state": "NORMAL|ALARM|FAULT",
            "tempThresholdC": 45.0, "ageMs": 900 },
  "turbidity": { "ntu": 12.4, "simulated": true, "source": "SIMULATION" },
  "net":  { "rssi": -61, "mode": "CLOUD|LOCAL|HYBRID", "ip": "192.168.1.40",
            "cloud": true, "wifi": true },
  "heap": 143220
}
```
`gas.pct` is **raw ADC as % of full scale — NOT a gas concentration / ppm**.
`turbidity` is **simulated** unless `source == "SENSOR"` (future hardware).
History slot = `"s" + zero-padded (seq % historySize)`, `historySize = 120`.

### 2.3 `reportedState`
```json
{
  "revision": 57,                       // increments on every output change
  "ts": 1766500000000,
  "stage1": { "on": true,  "speed": 70, "rampPct": 70, "outputVerified": false },
  "stage2": { "monitoring": true },     // MQ-2 monitoring always active; never switchable off
  "stage3": { "on": false },
  "stage4": { "on": false, "speed": 60, "rampPct": 0, "outputVerified": false },
  "stage5": { "on": false },
  "emergency": false,
  "safetyLock": "NONE|EMERGENCY|GAS|TEMP|SAFE_MODE",
  "powerBudgetVerified": false,
  "buzzer": { "silenced": false, "silenceLeftS": 0, "testPattern": "NONE" },
  "controlLease": { "source": "cloud|local|none", "holder": "<uid or pairId>", "untilMs": 0 }
}
```
`outputVerified` is always `false` in this hardware revision: there are no feedback sensors,
so the app must label states as **"ESP32 output ON"**, never "motor running".

### 2.4 `desiredState` (operator-written, informational)
```json
{ "stage1": {"on": true, "speed": 70}, "stage3": {"on": false}, "stage4": {"on": false, "speed": 60},
  "stage5": {"on": false}, "by": "<uid>", "at": {".sv":"timestamp"}, "commandId": "c..." }
```

### 2.5 `commands/{commandId}`
```json
{
  "commandId": "c1766500000000-ab12cd34",   // must equal the key
  "deviceId": "w2w-esp32-01",               // must equal path deviceId
  "sender": "<auth.uid>",                   // must equal auth.uid
  "senderRole": "operator",
  "source": "cloud",
  "action": "STAGE_SET",
  "params": { "stage": 1, "on": true, "speed": 70 },
  "createdAt": {".sv":"timestamp"},         // server time (rules enforce == now)
  "ttlMs": 15000,                           // 3000..60000
  "expiresAt": 1766500015000,               // createdAt + ttlMs (client estimate; device uses createdAt+ttlMs)
  "priority": 0                             // 0 normal, 10 = EMERGENCY_STOP (processed first)
}
```
Command ID format: `c<epochMs>-<8 lowercase hex>` (regex `^c[0-9]{10,14}-[0-9a-f]{8}$`).

### 2.6 Actions (shared by cloud & local)

| action | params | notes |
|---|---|---|
| `STAGE_SET` | `stage` 1/3/4/5, `on` bool, `speed` 0..100 (stages 1/4 only, optional) | start blocked during emergency/safety lock |
| `SET_SPEED` | `stage` 1/4, `speed` 0..100 | changes speed of running motor or stored speed |
| `ALL_ON` | – | staggered start; Stage 4 skipped when power budget unverified and Stage 1 on (result `PARTIAL`) |
| `ALL_OFF` | – | always allowed |
| `EMERGENCY_STOP` | `reason` string ≤ 80 | priority 10, always allowed, latches |
| `EMERGENCY_RESET` | `confirm` must equal `"RESET-EMERGENCY"` | only admin/operator; never restarts outputs; refused while gas/temp alarm still active |
| `SET_SETTINGS` | any subset of settings keys (§2.8) | validated + clamped, persisted to NVS |
| `SET_DISPLAY` | `mode`, `text`, `durationS` (§2.9) | `"Restore College Logo"` sends `mode: "LOGO"`, `durationS: 0` |
| `SILENCE_BUZZER` | `durationS` 0 or 10..300 | silences audible alarm only (0 = unmute); alarm state/shutdown remain |
| `TEST_BUZZER` | `pattern`: `GAS` \| `TEMP` \| `EMERGENCY` \| `STOP` | admin/operator only; previews existing buzzer pattern for 5 s (`STOP` cancels). Sounds even when muted without changing mute timer; never changes motors, relays, thresholds, alarm state, or emergency latch. Real alarms override and reject tests. |
| `RUN_DIAG` | `chirpBuzzer` bool (optional, default `false`) | non-moving Self-Run Diagnostics check (OLED, DHT11, MQ-2, NVS, network, memory, buzzer); updates `/diag`. Motors and pump never start. Safe even during `SAFE_MODE` (50 ms buzzer chirp skipped during real alarms or `SAFE_MODE`). |
| `PING` | – | returns `OK` (connectivity test) |

### 2.7 `acknowledgements/{commandId}`
```json
{ "commandId": "c...", "action": "STAGE_SET", "source": "cloud", "sender": "<uid>",
  "status": "EXECUTED|REJECTED|EXPIRED|DUPLICATE|PARTIAL",
  "result": "stage1 ON speed 70", "error": "NONE|EMERGENCY_LOCKED|SAFETY_LOCK_GAS|SAFETY_LOCK_TEMP|
  POWER_BUDGET_UNVERIFIED|STAGE_NOT_ENABLED|INVALID_COMMAND|INVALID_PARAMS|EXPIRED|DUPLICATE|
  CONFLICT_CONTROL_LEASE|SENSOR_FAULT|BAD_CONFIRMATION|UNAUTHORIZED|SAFE_MODE|BUSY",
  "revision": 58, "receivedAt": 1766500000400, "executedAt": 1766500000410 }
```

### 2.8 `settings` (applied values; change via `SET_SETTINGS`)
| key | type | default | range |
|---|---|---|---|
| `gasThresholdRaw` | int | 1800 | 200..4000 |
| `gasHysteresisRaw` | int | 150 | 20..800 |
| `gasWarmupS` | int | 60 | 0..600 |
| `tempThresholdC` | float | 45.0 | 20..80 |
| `tempHysteresisC` | float | 2.0 | 0.5..10 |
| `telemetryIntervalMs` | int | 3000 | 2000..30000 |
| `commandPollMs` | int | 1500 | 1000..10000 |
| `failsafeTimeoutS` | int | 30 | 10..600 (0 = disabled, admin only) |
| `failsafeAction` | string | `ALL_OFF` | `ALL_OFF` \| `MOTORS_OFF` |
| `motorMaxRunS` | int | 600 | 10..3600 |
| `autoShutdownOnGas` | bool | true | |
| `autoShutdownOnTemp` | bool | true | |
| `connectionMode` | string | `HYBRID` | `CLOUD` \| `LOCAL` \| `HYBRID` |
| `controlLeaseS` | int | 10 | 0..60 |
| `allowSimultaneousMotors` | bool | false | can only become true when firmware built with `HW_POWER_BUDGET_VERIFIED=1` |

### 2.9 `display`
```json
{ "mode": "AUTO|LOGO|DEVELOPER|TELEMETRY|CUSTOM|ALERTS|TEAM|EYES", "text": "Welcome to LCIT", "durationS": 30,
  "driver": "SH1106|SSD1306", "i2cAddress": "0x3C", "detected": true,
  "appliedAt": 0, "revision": 3 }
```
`text`: ≤ 63 printable ASCII chars (in `TEAM` mode, empty uses the built-in 5-member list; otherwise `;`/`,`-separated names). `durationS` 0 (permanent) … 3600. After expiry → `AUTO` (shown as **Live** in the app UI, rotating Stages, Sensors, Network/Cloud, and Alerts pages). `EYES` is a **manual/custom** animated emoji-eyes mode (looking around + blinking; never included in `AUTO`). Active critical alerts automatically show **angry** eyes alongside the alert header; `SAFE_MODE` (crash loop) shows **sad/upset** eyes. Custom image upload (`SET_OLED_IMAGE` / `IMAGE`) was removed to simplify exhibition operation and keep firmware/cloud payloads lean.

### 2.10 `heartbeat`
```json
{ "seq": 9912, "uptimeMs": 4593000, "ts": 1766500000000, "serverTs": {".sv":"timestamp"},
  "online": true, "fw": "1.1.0", "mode": "HYBRID", "rssi": -61 }
```
Liveness in the app: the app records **its own local receive time whenever `heartbeat.seq`
changes**. Live = changed within `3 × telemetryIntervalMs` (min 10 s); Stale telemetry = no
change for 10–30 s; Device offline = no change for > 30 s. Cached/first-read data is shown as
"last known" until a seq change is observed.

### 2.11 `emergency`
```json
{ "latched": true, "cause": "REMOTE|LOCAL|GAS|TEMP|FAILSAFE|BOOT_SAFE_MODE", "reason": "text",
  "by": "<uid|pairId|device>", "since": 1766500000000, "resetBy": "", "resetAt": 0 }
```

### 2.12 `alerts/active/{type}` and `alerts/log/{slot}`
Types: `GAS_HIGH`, `TEMP_HIGH`, `GAS_SENSOR_FAULT`, `DHT_FAULT`, `EMERGENCY_STOP`, `FAILSAFE`,
`MOTOR_TIMEOUT`, `SAFE_MODE`.
```json
{ "type": "GAS_HIGH", "active": true, "level": "INFO|WARNING|CRITICAL", "message": "MQ-2 raw 2210 > 1800",
  "value": 2210, "since": 1766500000000, "clearedAt": 0 }
```
App-side alerts (not in DB): `DEVICE_OFFLINE`, `COMMAND_TIMEOUT` (no ack within ttlMs).

### 2.13 `diag` (Self-Run Diagnostics)
Device-written non-moving health report published ~4 s after boot, on `RUN_DIAG` command, or on Serial `diag`. Never starts motors or relays.
```json
{
  "seq": 1,
  "ts": 1766500000000,
  "uptimeMs": 4200,
  "overall": "PASS|WARN|FAIL",
  "source": "BOOT|COMMAND|SERIAL",
  "freeHeap": 145000,
  "resetReason": "POWERON",
  "abnormalResets": 0,
  "buzzerChirped": false,
  "checks": {
    "oled":    { "status": "PASS|WARN|FAIL", "detail": "SH1106 0x3C OK" },
    "dht11":   { "status": "PASS|WARN|FAIL", "detail": "31.0C 58%" },
    "mq2":     { "status": "PASS|WARN|FAIL", "detail": "raw=812 (1.31V)" },
    "nvs":     { "status": "PASS|WARN|FAIL", "detail": "WiFi+Cloud+custom PIN OK" },
    "network": { "status": "PASS|WARN|FAIL", "detail": "RSSI -61 NTP+Cloud OK" },
    "memory":  { "status": "PASS|WARN|FAIL", "detail": "heap 142KB, POWERON" },
    "buzzer":  { "status": "PASS|WARN|FAIL", "detail": "Ready (no chirp)" }
  }
}
```

### 2.14 `feedback/{entryId}` (Exhibition QR Feedback)
Separate top-level node outside `/devices` (zero ESP32 RAM/Flash impact; ~200 bytes/entry).
Key format: `fb<epochMs>-<4..12 lowercase alphanum>` (regex `^fb[0-9]{10,14}-[a-z0-9]{4,12}$`).
- **Write:** public **create-only** (`!data.exists() && newData.exists()`), or **admin delete-only** (`!newData.exists()`). No edits/overwrites.
- **Read:** authenticated `viewer` / `operator` / `admin`, plus the default ESP32 device account (`w2w-esp32-01`, read-only for live OLED thank-you reactions). Public still cannot read.
```json
{
  "name": "Aarav Verma",
  "role": "JUDGE|FACULTY|STUDENT|VISITOR",
  "rating": 5,
  "message": "Clear demo and strong safety interlocks.",
  "createdAt": { ".sv": "timestamp" },
  "project": "smart-waste-to-wealth"
}
```
Validation: `name` 2..60 chars, `role` enum, `rating` integer 1..5, `message` 1..400 chars, `createdAt === now`, optional `project` ≤ 40 chars.

### 2.15 `/adminSecrets/{deviceId}/wifi` (Cloud Admin Wi-Fi Switch)
- **Read:** `admin` or the device account only (`viewer` and `operator` denied).
- **Write:** `admin` create/overwrite, or device delete-only after saving to NVS.
```json
{ "ssid": "Exhibition-Hotspot", "password": "...", "reboot": true, "at": { ".sv": "timestamp" } }
```
ESP32 polls every ~10 s when idle, immediately deletes this node after reading, stores credentials permanently in NVS (`w2w4`), and reboots only if all actuators are OFF.

---

## 3. Device processing rules (cloud & local share ONE `CommandProcessor`)

1. Commands from cloud polling and the local HTTP server are pushed into a single FreeRTOS
   queue and executed **serially** on the control loop (core 1). `EMERGENCY_STOP` is handled
   with priority (checked before the queue head and executed immediately).
2. Validation order: schema → `deviceId` match → duplicate (ring of last 64 IDs) → expiry
   (`createdAt + ttlMs < deviceNow` → `EXPIRED`; if NTP unsynced, cloud commands are accepted
   only if `createdAt >= bootServerTimeEstimate` and are not older than ttl since first seen) →
   **commands created before device boot are discarded** → authorization (local pairing / cloud role
   enforced by RTDB rules) → control lease → safety interlocks → execute.
3. Control lease: a start/speed command from source X while source Y holds the lease
   (`controlLeaseS` after Y's last command) → `CONFLICT_CONTROL_LEASE`. Stop/ALL_OFF/
   EMERGENCY_STOP/PING are never blocked by the lease.
4. Every processed command produces exactly one acknowledgement. Cloud acks are written to
   `acknowledgements/{id}` and the command node is deleted. Local acks are returned in the
   HTTP response and also mirrored to the cloud when online.
5. On boot the device deletes `commands/` and `acknowledgements/` once authenticated.
6. Communication-loss failsafe: if neither the cloud link nor any authenticated local request
   has been seen for `failsafeTimeoutS`, the device executes `failsafeAction` (raises
   `FAILSAFE` alert). It never restarts outputs on recovery.

---

## 4. Local LAN API (Local Wi-Fi Mode)

- Transport: HTTP on port 80 (device STA IP or SoftAP `192.168.4.1`). SoftAP SSID
  `W2W-Setup-XXXX` (last 4 hex of MAC), WPA2 password from config (default printed on Serial,
  change it).
- Discovery: UDP broadcast `W2W_DISCOVER_V1` to port **4210** → device unicasts JSON
  `{"svc":"w2w","deviceId":"...","ip":"...","fw":"1.1.0","name":"...","paired":true}`.
  Manual IP entry also supported.

### 4.1 Pairing (PIN never sent over the network)
1. `GET /api/pair/challenge` → `{ "deviceId", "challenge": "<32 hex>", "expiresInS": 60 }`
2. App computes `proof = HMAC_SHA256(key = PIN, msg = challenge + ":" + clientNonce)` (hex),
   `POST /api/pair` `{ "clientNonce": "<32 hex>", "proof": "<hex>", "clientName": "Pixel 8" }`
3. Device verifies, creates `pairId` (8 hex) and `sessionKey = HMAC_SHA256(PIN, challenge + ":" +
   clientNonce + ":session")` (hex, 64 chars; **not transmitted**, both sides derive it) and returns
   `{ "pairId", "deviceId", "counter": 0 }`. Max 4 pairings (oldest evicted), stored in NVS.
   5 failed attempts → 60 s lockout. Changing the PIN revokes all pairings.

### 4.2 Signed requests
Headers on every `/api/*` request except discovery & pairing:
```
X-W2W-Pair: <pairId>
X-W2W-Counter: <uint, strictly increasing per pairId>
X-W2W-Sig: hex(HMAC_SHA256(sessionKey, METHOD + "\n" + PATH + "\n" + COUNTER + "\n" + BODY))
```
Device rejects unknown pair (401 `UNAUTHORIZED`), bad signature (401), counter ≤ last (409
`REPLAY`). On 409 the app re-syncs with `GET /api/pair/counter?pairId=` (unsigned, returns last
counter) and retries once.

### 4.3 Endpoints
| Method | Path | Body | Response |
|---|---|---|---|
| GET | `/api/info` (unsigned) | – | deviceId, fw, name, paired count, mode |
| GET | `/api/status` | – | `{telemetry, reportedState, settings, display, diag, emergency, alerts:[...], alertLog:[...], heartbeat}` same shapes as §2 (`alertLog`: newest-first ring, up to 20 transitions) |
| POST | `/api/command` | `{commandId, action, params, ttlMs}` | the acknowledgement object (§2.7) |
| POST | `/api/wifi` | `{ssid, password}` | `{ok, rebootRequired:true}` (applied after `POST /api/reboot`) |
| POST | `/api/cloud` | `{apiKey, databaseUrl, email, password, deviceId}` | `{ok}` (stored in NVS; password never returned) |
| POST | `/api/pin` | `{newPin}` (6–8 digits) | `{ok}` revokes all pairings |
| POST | `/api/reboot` | `{confirm:"REBOOT"}` | `{ok}`; refused unless all actuators OFF |

Local commands use `source:"local"`, `sender: pairId`.

---

## 5. Bandwidth estimate (Spark plan: 1 GB stored, 10 GB/month download)

| Flow | Size (approx incl. HTTP overhead) | Rate | Per hour |
|---|---|---|---|
| Device telemetry PUT (upload, not billed as download) | ~0.9 KB | every 3 s | 1.1 MB up |
| Device command poll GET (`null` response) | ~0.4 KB | every 1.5 s | 0.96 MB down |
| Device heartbeat PUT | ~0.4 KB | every 6 s | 0.24 MB up |
| App stream of `telemetry/latest` + `heartbeat` + `reportedState` (per open app) | ~1.4 KB | every 3 s | 1.7 MB down |
| **Total download, 1 device + 2 open apps** | | | **≈ 4.4 MB/h ≈ 105 MB/day (24 h)** |

A full 8-hour exhibition day ≈ 35 MB; continuous 24/7 operation ≈ 3.2 GB/month — inside the
Spark 10 GB/month limit. Storage is bounded (history ring 120 × ~0.6 KB, alert ring 50).
The app shows a live estimate of its own download volume in Settings.
