# Firebase RTDB Security Rules Test Report

**Date:** 2026-12-23  
**Schema contract:** [`Documentation/DATABASE_SCHEMA.md`](./DATABASE_SCHEMA.md) (v4.0)  
**Rules generator:** [`Firebase/tools/build_rules.js`](../Firebase/tools/build_rules.js)  
**Generated rules:** [`Firebase/database.rules.json`](../Firebase/database.rules.json)  
**Emulator project ID:** `demo-w2w` (local only — no real Firebase project created or deployed)

---

## 1. Environment & Versions

| Component | Version / Path |
|---|---|
| OS / Shell | Windows, Windows PowerShell 5.1 |
| Node.js | `v24.18.0` |
| npm | `12.0.2` |
| Global Firebase CLI | `16.0.1` (emulator requires JDK 25+) |
| Emulator Firebase CLI used | `firebase-tools@15.40.0` (via `npx --yes firebase-tools@15`) |
| RTDB Emulator binary | `firebase-database-emulator-v4.11.2.jar` |
| Java runtime | OpenJDK `21.0.13.1+2-LTS` (Temurin, `E:\AndroidDev\jdk-21`) |
| `@firebase/rules-unit-testing` | `3.0.4` |
| `firebase` | `10.14.1` |
| Test runner | Node.js built-in `node:test` |

---

## 2. Exact Commands Executed

### Generate rules

```powershell
Set-Location "e:\Smart-Waste-to-Wealth-system\Firebase"
node tools/build_rules.js
```

Output: `wrote E:\Smart-Waste-to-Wealth-system\Firebase\database.rules.json` (exit code `0`).

### Install test dependencies

```powershell
Set-Location "e:\Smart-Waste-to-Wealth-system\Firebase\tests"
npm install --no-audit --no-fund
```

Output: `added 111 packages in 1m` (exit code `0`).

### Initial emulator attempt (global `firebase-tools@16.0.1`)

```powershell
$env:JAVA_HOME = "E:\AndroidDev\jdk-21"
$env:PATH = "$env:JAVA_HOME\bin;$env:PATH"
Set-Location "e:\Smart-Waste-to-Wealth-system\Firebase\tests"
firebase emulators:exec --only database --project demo-w2w "npm test"
```

Exit code `1`:
```text
Error: firebase-tools no longer supports Java version before 25. Please install a JDK at version 25 or above to get a compatible runtime.
```

### Passing emulator run (`firebase-tools@15.40.0` with JDK 21)

```powershell
$env:JAVA_HOME = "E:\AndroidDev\jdk-21"
$env:PATH = "$env:JAVA_HOME\bin;$env:PATH"
Set-Location "e:\Smart-Waste-to-Wealth-system\Firebase\tests"
npx --yes firebase-tools@15 emulators:exec --only database --project demo-w2w "npm test"
```

Underlying test command (`package.json` `"test"` script):

```text
node --test test/rules-sync.test.js test/database.rules.test.js
```

Exit code: `0` (`+  Script exited successfully (code 0)`).

### PowerShell script syntax & dry-run verification

```powershell
# Parsed both scripts with System.Management.Automation.Language.Parser::ParseFile (0 errors)
.\scripts\provision.ps1 -ProjectId "demo-w2w" -AdminUid "uidAdmin1" -OperatorUid "uidOp1","uidOp2" -ViewerUid "uidView1" -DeviceId "w2w-esp32-01" -DeviceUid "uidEsp1" -DryRun
.\scripts\deploy_rules.ps1 -ProjectId "demo-w2w" -DryRun
```

Exit code: `0` (no changes written to Firebase; no deployment performed).

---

## 3. Summary Counts

| Metric | Count |
|---|---:|
| Total tests | 19 |
| Suites | 0 |
| Passed | 19 |
| Failed | 0 |
| Cancelled | 0 |
| Skipped | 0 |
| Todo | 0 |
| Total duration | `10764.9307 ms` |

---

## 4. Full Test List

| # | Test File | Test Name | Result | Duration |
|---:|---|---|---|---|
| 1 | `rules-sync.test.js` | `database.rules.json matches tools/build_rules.js output` | PASS | `5.4265 ms` |
| 2 | `rules-sync.test.js` | `database.rules.json is valid JSON with default deny at root` | PASS | `3.0541 ms` |
| 3 | `database.rules.test.js` | `unauthenticated client is denied read and write everywhere` | PASS | `2942.1732 ms` |
| 4 | `database.rules.test.js` | `roles: user reads own role only; non-admin cannot escalate or list` | PASS | `673.6886 ms` |
| 5 | `database.rules.test.js` | `roles: admin can read all, assign valid roles, delete roles; invalid role rejected` | PASS | `301.5787 ms` |
| 6 | `database.rules.test.js` | `deviceAccounts: admin manages all; device reads only its own; non-admins cannot write` | PASS | `455.1857 ms` |
| 7 | `database.rules.test.js` | `users profile: read/write own profile only, no extra keys` | PASS | `298.7805 ms` |
| 8 | `database.rules.test.js` | `viewer, operator, and admin can read everything under device; unknown user denied` | PASS | `601.0291 ms` |
| 9 | `database.rules.test.js` | `viewer cannot write commands, desiredState, or any device-owned node` | PASS | `267.3914 ms` |
| 10 | `database.rules.test.js` | `device A cannot read /devices list or read/write device B` | PASS | `255.13 ms` |
| 11 | `database.rules.test.js` | `operator and admin can create valid commands (incl. TTL boundaries & EMERGENCY_STOP p10)` | PASS | `250.9419 ms` |
| 12 | `database.rules.test.js` | `command rejects invalid sender, senderRole, deviceId, key, pattern, source, timestamp, ttl, action, priority, params, extra` | PASS | `630.4121 ms` |
| 13 | `database.rules.test.js` | `duplicate command overwrite, child modification, and multi-operator conflict are denied` | PASS | `399.007 ms` |
| 14 | `database.rules.test.js` | `device can delete processed command and clear queue on boot, but cannot create or modify commands` | PASS | `276.8254 ms` |
| 15 | `database.rules.test.js` | `operator cannot write any device-owned node` | PASS | `230.5496 ms` |
| 16 | `database.rules.test.js` | `device writes valid telemetry, history slots, heartbeat, meta, reportedState, settings, display, emergency` | PASS | `259.0017 ms` |
| 17 | `database.rules.test.js` | `telemetry history slot pattern, alert log slot pattern, alert type whitelist, and field validations are enforced` | PASS | `477.265 ms` |
| 18 | `database.rules.test.js` | `desiredState: operator and admin valid writes succeed; wrong by, client ts, extra fields, viewer, device denied` | PASS | `428.8834 ms` |
| 19 | `database.rules.test.js` | `acknowledgements: operator/admin can delete individual acks only; viewer denied` | PASS | `371.3548 ms` |

---

## 5. Coverage Notes & Schema Ambiguity Resolutions

1. **History & alert ring slot bounds:** `DATABASE_SCHEMA.md` §1/§2.2/§2.12 lists ring buffer ranges `s000`..`s119` and `a00`..`a49`, while rules enforce `^s[0-9]{3}$` and `^a[0-9]{2}$` so the ring sizes remain firmware-configurable without rules changes.
2. **Command `senderRole` and `expiresAt`:** Both are optional-but-validated in `build_rules.js`: if `senderRole` is supplied, it must match `root.child('roles').child(auth.uid).val()` (preventing operators from spoofing `'admin'`); if `expiresAt` is supplied, it must be a positive number (not compared against `createdAt + ttlMs`, because §2.5 notes it is a client estimate that may suffer clock skew).
3. **`EMERGENCY_STOP` priority:** `priority: 10` is restricted strictly to `EMERGENCY_STOP`; `priority: 0` is permitted on any whitelisted action so `EMERGENCY_STOP` can never be blocked by a client accidentally passing `0`.
4. **Local mirrored acknowledgement IDs:** `acknowledgements/$commandId` matches `^[A-Za-z0-9_-]{1,64}$` so both cloud command IDs and local HTTP command IDs mirrored to RTDB (per §3.4) are accepted, while still requiring `commandId === $commandId` and a whitelisted `status`.
5. **Forward-compatible device fields:** `meta`, `telemetry`, `reportedState`, `acknowledgements`, `alerts`, `settings`, `display`, `heartbeat`, and `emergency` validate known field types/ranges while permitting short scalar/object extensions via `$other` to avoid breaking firmware minor updates. `emergency.cause` is capped at `str(32)` rather than a strict enum for the same reason (e.g., `"NONE"` when unlatched).
6. **Command deletion on boot & cleanup:** Devices can delete individual commands and delete the entire `commands/` and `acknowledgements/` nodes (per §3.5). Operators and admins can delete individual `acknowledgements/$commandId` entries for cleanup, but cannot modify/create acks, cannot delete `commands/`, and cannot wipe `acknowledgements/` wholesale.
7. **`/devices` list read:** Allowed for `viewer`/`operator`/`admin` (`isViewer`), denied for device accounts and unauthenticated/role-less users.
8. **Optional `/users/$uid/profile`:** Read/write allowed only to matching `auth.uid`, limited strictly to `{ displayName: string <= 64 }` with `$other: deny`.
