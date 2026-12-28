'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const {
  initializeTestEnvironment,
  assertSucceeds,
  assertFails,
} = require('@firebase/rules-unit-testing');
const {
  ref,
  get,
  set,
  update,
  remove,
  serverTimestamp,
} = require('firebase/database');

const PROJECT_ID = 'demo-w2w';
const RULES_PATH = path.resolve(__dirname, '../../database.rules.json');

const UID_ADMIN = 'uid-admin-1';
const UID_OP1 = 'uid-operator-1';
const UID_OP2 = 'uid-operator-2';
const UID_VIEWER = 'uid-viewer-1';
const UID_UNKNOWN = 'uid-unknown-1';
const UID_DEV_A = 'uid-device-a';
const UID_DEV_B = 'uid-device-b';

const DEV_A = 'w2w-esp32-01';
const DEV_B = 'w2w-esp32-02';

const VALID_CMD_ID = 'c1766500000000-ab12cd34';
const VALID_CMD_ID_2 = 'c1766500000001-deadbeef';
const VALID_CMD_ID_3 = 'c1766500000002-01234567';

function parseEmulatorHost() {
  const raw = process.env.FIREBASE_DATABASE_EMULATOR_HOST || '127.0.0.1:9000';
  const idx = raw.lastIndexOf(':');
  return {
    host: idx > 0 ? raw.slice(0, idx) : '127.0.0.1',
    port: idx > 0 ? Number(raw.slice(idx + 1)) : 9000,
  };
}

function validCommand(overrides = {}) {
  return {
    commandId: VALID_CMD_ID,
    deviceId: DEV_A,
    sender: UID_OP1,
    senderRole: 'operator',
    source: 'cloud',
    action: 'STAGE_SET',
    params: { stage: 1, on: true, speed: 70 },
    createdAt: serverTimestamp(),
    ttlMs: 15000,
    expiresAt: 1766500015000,
    priority: 0,
    ...overrides,
  };
}

function validTelemetry(overrides = {}) {
  return {
    seq: 1532,
    ts: 1766500000000,
    uptimeMs: 4593000,
    gas: {
      raw: 812,
      voltage: 0.65,
      sensorVoltage: 1.31,
      pct: 19.8,
      state: 'NORMAL',
      threshold: 1800,
      warmupLeftS: 0,
    },
    dht: {
      tempC: 31.0,
      humidity: 58.0,
      ok: true,
      state: 'NORMAL',
      tempThresholdC: 45.0,
      ageMs: 900,
    },
    turbidity: {
      ntu: 12.4,
      simulated: true,
      source: 'SIMULATION',
    },
    net: {
      rssi: -61,
      mode: 'HYBRID',
      ip: '192.168.1.40',
      cloud: true,
      wifi: true,
    },
    heap: 143220,
    ...overrides,
  };
}

function validReportedState(overrides = {}) {
  return {
    revision: 57,
    ts: 1766500000000,
    stage1: { on: true, speed: 70, rampPct: 70, outputVerified: false },
    stage2: { monitoring: true },
    stage3: { on: false },
    stage4: { on: false, speed: 60, rampPct: 0, outputVerified: false },
    stage5: { on: false },
    emergency: false,
    safetyLock: 'NONE',
    powerBudgetVerified: false,
    controlLease: { source: 'cloud', holder: UID_OP1, untilMs: 1766500010000 },
    ...overrides,
  };
}

function validHeartbeat(overrides = {}) {
  return {
    seq: 9912,
    uptimeMs: 4593000,
    ts: 1766500000000,
    serverTs: serverTimestamp(),
    online: true,
    fw: '4.0.0',
    mode: 'HYBRID',
    rssi: -61,
    ...overrides,
  };
}

function validAck(cmdId = VALID_CMD_ID, overrides = {}) {
  return {
    commandId: cmdId,
    action: 'STAGE_SET',
    source: 'cloud',
    sender: UID_OP1,
    status: 'EXECUTED',
    result: 'stage1 ON speed 70',
    error: 'NONE',
    revision: 58,
    receivedAt: 1766500000400,
    executedAt: 1766500000410,
    ...overrides,
  };
}

function validAlert(type = 'GAS_HIGH', overrides = {}) {
  return {
    type,
    active: true,
    level: 'CRITICAL',
    message: 'MQ-2 raw 2210 > 1800',
    value: 2210,
    since: 1766500000000,
    clearedAt: 0,
    ...overrides,
  };
}

function validSettings(overrides = {}) {
  return {
    gasThresholdRaw: 1800,
    gasHysteresisRaw: 150,
    gasWarmupS: 60,
    tempThresholdC: 45.0,
    tempHysteresisC: 2.0,
    telemetryIntervalMs: 3000,
    commandPollMs: 1500,
    failsafeTimeoutS: 30,
    failsafeAction: 'ALL_OFF',
    motorMaxRunS: 600,
    autoShutdownOnGas: true,
    autoShutdownOnTemp: true,
    connectionMode: 'HYBRID',
    controlLeaseS: 10,
    allowSimultaneousMotors: false,
    ...overrides,
  };
}

function validDisplay(overrides = {}) {
  return {
    mode: 'CUSTOM',
    text: 'Welcome to LCIT',
    durationS: 30,
    driver: 'SH1106',
    i2cAddress: '0x3C',
    detected: true,
    appliedAt: 0,
    revision: 3,
    ...overrides,
  };
}

function validEmergency(overrides = {}) {
  return {
    latched: true,
    cause: 'REMOTE',
    reason: 'Exhibition button pressed',
    by: UID_OP1,
    since: 1766500000000,
    resetBy: '',
    resetAt: 0,
    ...overrides,
  };
}

function validMeta(deviceId = DEV_A, overrides = {}) {
  return {
    deviceId,
    name: 'Smart Waste-to-Wealth Model',
    fwVersion: '4.0.0',
    board: 'esp32dev',
    pinProfile: 'OWNER_2026_12',
    bootAt: 1766500000000,
    resetReason: 'POWERON',
    ...overrides,
  };
}

let testEnv;

test.before(async () => {
  const { host, port } = parseEmulatorHost();
  testEnv = await initializeTestEnvironment({
    projectId: PROJECT_ID,
    database: {
      host,
      port,
      rules: fs.readFileSync(RULES_PATH, 'utf8'),
    },
  });
});

test.after(async () => {
  if (testEnv) {
    await testEnv.cleanup();
  }
});

test.beforeEach(async () => {
  await testEnv.clearDatabase();
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.database();
    await set(ref(db, '/roles'), {
      [UID_ADMIN]: 'admin',
      [UID_OP1]: 'operator',
      [UID_OP2]: 'operator',
      [UID_VIEWER]: 'viewer',
    });
    await set(ref(db, '/deviceAccounts'), {
      [DEV_A]: UID_DEV_A,
      [DEV_B]: UID_DEV_B,
    });
  });
});

function ctxDb(uid) {
  return uid
    ? testEnv.authenticatedContext(uid).database()
    : testEnv.unauthenticatedContext().database();
}

// ================================================================
// 1. Unauthenticated access
// ================================================================
test('unauthenticated client is denied read and write everywhere', async () => {
  const db = ctxDb(null);
  const readPaths = [
    '/',
    '/roles',
    `/roles/${UID_ADMIN}`,
    '/deviceAccounts',
    `/deviceAccounts/${DEV_A}`,
    '/devices',
    `/devices/${DEV_A}`,
    `/devices/${DEV_A}/telemetry/latest`,
    `/devices/${DEV_A}/commands`,
    `/users/${UID_VIEWER}/profile`,
  ];
  for (const p of readPaths) {
    await assertFails(get(ref(db, p)));
  }

  await assertFails(set(ref(db, `/roles/${UID_UNKNOWN}`), 'admin'));
  await assertFails(set(ref(db, `/deviceAccounts/${DEV_A}`), UID_UNKNOWN));
  await assertFails(set(ref(db, `/devices/${DEV_A}/telemetry/latest`), validTelemetry()));
  await assertFails(set(ref(db, `/devices/${DEV_A}/commands/${VALID_CMD_ID}`), validCommand()));
  await assertFails(set(ref(db, `/devices/${DEV_A}/desiredState`), { by: 'anon', at: serverTimestamp() }));
  await assertFails(set(ref(db, `/users/${UID_UNKNOWN}/profile`), { displayName: 'Anon' }));
});

// ================================================================
// 2. Roles, deviceAccounts, and users
// ================================================================
test('roles: user reads own role only; non-admin cannot escalate or list', async () => {
  const viewerDb = ctxDb(UID_VIEWER);
  const opDb = ctxDb(UID_OP1);
  const devDb = ctxDb(UID_DEV_A);
  const unknownDb = ctxDb(UID_UNKNOWN);

  const ownSnap = await assertSucceeds(get(ref(viewerDb, `/roles/${UID_VIEWER}`)));
  assert.equal(ownSnap.val(), 'viewer');

  await assertFails(get(ref(viewerDb, `/roles/${UID_ADMIN}`)));
  await assertFails(get(ref(viewerDb, '/roles')));
  await assertFails(get(ref(opDb, '/roles')));
  await assertFails(get(ref(devDb, '/roles')));
  await assertSucceeds(get(ref(unknownDb, `/roles/${UID_UNKNOWN}`)));
  await assertFails(get(ref(unknownDb, '/roles')));

  // Escalation attempts
  await assertFails(set(ref(viewerDb, `/roles/${UID_VIEWER}`), 'admin'));
  await assertFails(set(ref(opDb, `/roles/${UID_OP1}`), 'admin'));
  await assertFails(set(ref(devDb, `/roles/${UID_DEV_A}`), 'admin'));
  await assertFails(set(ref(unknownDb, `/roles/${UID_UNKNOWN}`), 'viewer'));
});

test('roles: admin can read all, assign valid roles, delete roles; invalid role rejected', async () => {
  const adminDb = ctxDb(UID_ADMIN);
  const allRoles = await assertSucceeds(get(ref(adminDb, '/roles')));
  assert.equal(allRoles.val()[UID_ADMIN], 'admin');

  await assertSucceeds(set(ref(adminDb, '/roles/uid-new-op'), 'operator'));
  await assertSucceeds(set(ref(adminDb, '/roles/uid-new-view'), 'viewer'));
  await assertSucceeds(set(ref(adminDb, '/roles/uid-new-admin'), 'admin'));
  await assertFails(set(ref(adminDb, '/roles/uid-bad'), 'superadmin'));
  await assertFails(set(ref(adminDb, '/roles/uid-bad2'), 123));
  await assertSucceeds(remove(ref(adminDb, '/roles/uid-new-view')));
});

test('deviceAccounts: admin manages all; device reads only its own; non-admins cannot write', async () => {
  const adminDb = ctxDb(UID_ADMIN);
  const opDb = ctxDb(UID_OP1);
  const viewerDb = ctxDb(UID_VIEWER);
  const devADb = ctxDb(UID_DEV_A);

  await assertSucceeds(get(ref(adminDb, '/deviceAccounts')));
  await assertSucceeds(set(ref(adminDb, '/deviceAccounts/w2w-esp32-03'), 'uid-device-c'));
  await assertFails(set(ref(adminDb, '/deviceAccounts/BAD_ID'), 'uid-device-bad'));
  await assertFails(set(ref(adminDb, '/deviceAccounts/ab'), 'uid-device-short'));
  await assertFails(set(ref(adminDb, '/deviceAccounts/w2w-esp32-03'), ''));

  const ownDev = await assertSucceeds(get(ref(devADb, `/deviceAccounts/${DEV_A}`)));
  assert.equal(ownDev.val(), UID_DEV_A);
  await assertFails(get(ref(devADb, '/deviceAccounts')));
  await assertFails(get(ref(devADb, `/deviceAccounts/${DEV_B}`)));
  await assertFails(set(ref(devADb, `/deviceAccounts/${DEV_A}`), UID_UNKNOWN));

  await assertFails(get(ref(opDb, '/deviceAccounts')));
  await assertFails(set(ref(opDb, `/deviceAccounts/${DEV_A}`), UID_OP1));
  await assertFails(set(ref(viewerDb, `/deviceAccounts/${DEV_A}`), UID_VIEWER));
});

test('users profile: read/write own profile only, no extra keys', async () => {
  const viewerDb = ctxDb(UID_VIEWER);
  const opDb = ctxDb(UID_OP1);

  await assertSucceeds(set(ref(viewerDb, `/users/${UID_VIEWER}/profile`), { displayName: 'Viewer One' }));
  const snap = await assertSucceeds(get(ref(viewerDb, `/users/${UID_VIEWER}/profile`)));
  assert.equal(snap.val().displayName, 'Viewer One');

  await assertFails(get(ref(opDb, `/users/${UID_VIEWER}/profile`)));
  await assertFails(set(ref(opDb, `/users/${UID_VIEWER}/profile`), { displayName: 'Hijack' }));
  await assertFails(set(ref(viewerDb, `/users/${UID_VIEWER}/role`), 'admin'));
  await assertFails(set(ref(viewerDb, `/users/${UID_VIEWER}/profile`), { displayName: 'Ok', extra: true }));
});

// ================================================================
// 3. Reads & device isolation
// ================================================================
test('viewer, operator, and admin can read everything under device; unknown user denied', async () => {
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    await set(ref(ctx.database(), `/devices/${DEV_A}`), {
      meta: validMeta(),
      telemetry: { latest: validTelemetry(), history: { s000: validTelemetry({ seq: 0 }) } },
      reportedState: validReportedState(),
      heartbeat: validHeartbeat({ serverTs: 1766500000000 }),
      settings: validSettings(),
      display: validDisplay(),
      emergency: validEmergency(),
      alerts: { active: { GAS_HIGH: validAlert() }, log: { a00: validAlert() } },
    });
  });

  for (const uid of [UID_VIEWER, UID_OP1, UID_ADMIN]) {
    const db = ctxDb(uid);
    await assertSucceeds(get(ref(db, '/devices')));
    await assertSucceeds(get(ref(db, `/devices/${DEV_A}`)));
    await assertSucceeds(get(ref(db, `/devices/${DEV_A}/telemetry/latest`)));
    await assertSucceeds(get(ref(db, `/devices/${DEV_A}/reportedState`)));
    await assertSucceeds(get(ref(db, `/devices/${DEV_A}/settings`)));
  }

  const unknownDb = ctxDb(UID_UNKNOWN);
  await assertFails(get(ref(unknownDb, '/devices')));
  await assertFails(get(ref(unknownDb, `/devices/${DEV_A}`)));
  await assertFails(get(ref(unknownDb, `/devices/${DEV_A}/telemetry/latest`)));
});

test('viewer cannot write commands, desiredState, or any device-owned node', async () => {
  const db = ctxDb(UID_VIEWER);
  await assertFails(set(ref(db, `/devices/${DEV_A}/commands/${VALID_CMD_ID}`), validCommand({ sender: UID_VIEWER, senderRole: 'viewer' })));
  await assertFails(set(ref(db, `/devices/${DEV_A}/desiredState`), { stage1: { on: true, speed: 50 }, by: UID_VIEWER, at: serverTimestamp() }));
  await assertFails(set(ref(db, `/devices/${DEV_A}/telemetry/latest`), validTelemetry()));
  await assertFails(set(ref(db, `/devices/${DEV_A}/reportedState`), validReportedState()));
  await assertFails(set(ref(db, `/devices/${DEV_A}/heartbeat`), validHeartbeat()));
  await assertFails(set(ref(db, `/devices/${DEV_A}/settings`), validSettings()));
  await assertFails(set(ref(db, `/devices/${DEV_A}/display`), validDisplay()));
  await assertFails(set(ref(db, `/devices/${DEV_A}/emergency`), validEmergency()));
  await assertFails(set(ref(db, `/devices/${DEV_A}/meta`), validMeta()));
  await assertFails(set(ref(db, `/devices/${DEV_A}/acknowledgements/${VALID_CMD_ID}`), validAck()));
  await assertFails(set(ref(db, `/devices/${DEV_A}/alerts/active/GAS_HIGH`), validAlert()));
});

test('device A cannot read /devices list or read/write device B', async () => {
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    await set(ref(ctx.database(), `/devices/${DEV_B}/telemetry/latest`), validTelemetry());
  });

  const devADb = ctxDb(UID_DEV_A);
  await assertFails(get(ref(devADb, '/devices')));
  await assertFails(get(ref(devADb, `/devices/${DEV_B}`)));
  await assertFails(get(ref(devADb, `/devices/${DEV_B}/telemetry/latest`)));
  await assertFails(set(ref(devADb, `/devices/${DEV_B}/telemetry/latest`), validTelemetry()));
  await assertFails(set(ref(devADb, `/devices/${DEV_B}/heartbeat`), validHeartbeat()));
  await assertFails(set(ref(devADb, `/devices/${DEV_B}/emergency`), validEmergency()));
  await assertFails(remove(ref(devADb, `/devices/${DEV_B}/commands/${VALID_CMD_ID}`)));

  // Device A can read its own subtree
  await assertSucceeds(get(ref(devADb, `/devices/${DEV_A}`)));
});

// ================================================================
// 4. Commands validation & lifecycle
// ================================================================
test('operator and admin can create valid commands (incl. TTL boundaries & EMERGENCY_STOP p10)', async () => {
  const opDb = ctxDb(UID_OP1);
  const adminDb = ctxDb(UID_ADMIN);

  await assertSucceeds(set(
    ref(opDb, `/devices/${DEV_A}/commands/${VALID_CMD_ID}`),
    validCommand({ ttlMs: 3000 })
  ));
  await assertSucceeds(set(
    ref(opDb, `/devices/${DEV_A}/commands/${VALID_CMD_ID_2}`),
    {
      commandId: VALID_CMD_ID_2,
      deviceId: DEV_A,
      sender: UID_OP1,
      source: 'cloud',
      action: 'PING',
      createdAt: serverTimestamp(),
      ttlMs: 60000,
      priority: 0,
    }
  ));
  await assertSucceeds(set(
    ref(adminDb, `/devices/${DEV_A}/commands/${VALID_CMD_ID_3}`),
    validCommand({
      commandId: VALID_CMD_ID_3,
      sender: UID_ADMIN,
      senderRole: 'admin',
      action: 'EMERGENCY_STOP',
      params: { reason: 'Admin estop' },
      priority: 10,
    })
  ));
});

test('command rejects invalid sender, senderRole, deviceId, key, pattern, source, timestamp, ttl, action, priority, params, extra', async () => {
  const opDb = ctxDb(UID_OP1);
  const base = `/devices/${DEV_A}/commands`;

  // Wrong sender
  await assertFails(set(ref(opDb, `${base}/${VALID_CMD_ID}`), validCommand({ sender: UID_OP2 })));
  // Spoofed senderRole
  await assertFails(set(ref(opDb, `${base}/${VALID_CMD_ID}`), validCommand({ senderRole: 'admin' })));
  // Wrong deviceId in payload
  await assertFails(set(ref(opDb, `${base}/${VALID_CMD_ID}`), validCommand({ deviceId: DEV_B })));
  // Invalid deviceId in path
  await assertFails(set(ref(opDb, `/devices/BAD_DEV/commands/${VALID_CMD_ID}`), validCommand({ deviceId: 'BAD_DEV' })));
  // Mismatching commandId key vs field
  await assertFails(set(ref(opDb, `${base}/${VALID_CMD_ID}`), validCommand({ commandId: VALID_CMD_ID_2 })));
  // Bad commandId patterns
  for (const badId of [
    '1766500000000-ab12cd34',     // missing leading c
    'c1766500000000-AB12CD34',    // uppercase hex
    'c1766500000000-ab12cd3',     // 7 hex chars
    'c1766500000000-ab12cd345',   // 9 hex chars
    'c123456789-ab12cd34',        // 9 digits (< 10)
    'c123456789012345-ab12cd34',  // 15 digits (> 14)
    'c1766500000000_ab12cd34',    // underscore instead of dash
  ]) {
    await assertFails(set(ref(opDb, `${base}/${badId}`), validCommand({ commandId: badId })));
  }
  // Wrong source
  await assertFails(set(ref(opDb, `${base}/${VALID_CMD_ID}`), validCommand({ source: 'local' })));
  // Non-server timestamp
  await assertFails(set(ref(opDb, `${base}/${VALID_CMD_ID}`), validCommand({ createdAt: Date.now() })));
  // TTL out of range
  await assertFails(set(ref(opDb, `${base}/${VALID_CMD_ID}`), validCommand({ ttlMs: 2999 })));
  await assertFails(set(ref(opDb, `${base}/${VALID_CMD_ID}`), validCommand({ ttlMs: 60001 })));
  // Unknown action
  await assertFails(set(ref(opDb, `${base}/${VALID_CMD_ID}`), validCommand({ action: 'FACTORY_RESET' })));
  // Priority 10 on non-EMERGENCY_STOP action
  await assertFails(set(ref(opDb, `${base}/${VALID_CMD_ID}`), validCommand({ action: 'STAGE_SET', priority: 10 })));
  await assertFails(set(ref(opDb, `${base}/${VALID_CMD_ID}`), validCommand({ action: 'ALL_OFF', priority: 10 })));
  // Invalid priority value
  await assertFails(set(ref(opDb, `${base}/${VALID_CMD_ID}`), validCommand({ priority: 5 })));
  // Extra field
  await assertFails(set(ref(opDb, `${base}/${VALID_CMD_ID}`), validCommand({ unexpected: true })));
  // Invalid expiresAt
  await assertFails(set(ref(opDb, `${base}/${VALID_CMD_ID}`), validCommand({ expiresAt: -1 })));
  await assertFails(set(ref(opDb, `${base}/${VALID_CMD_ID}`), validCommand({ expiresAt: 'soon' })));
  // Invalid params (scalar, nested object, string > 80)
  await assertFails(set(ref(opDb, `${base}/${VALID_CMD_ID}`), validCommand({ params: 'not-an-object' })));
  await assertFails(set(ref(opDb, `${base}/${VALID_CMD_ID}`), validCommand({ params: { nested: { a: 1 } } })));
  await assertFails(set(ref(opDb, `${base}/${VALID_CMD_ID}`), validCommand({
    action: 'EMERGENCY_STOP',
    priority: 10,
    params: { reason: 'x'.repeat(81) },
  })));
});

test('duplicate command overwrite, child modification, and multi-operator conflict are denied', async () => {
  const op1Db = ctxDb(UID_OP1);
  const op2Db = ctxDb(UID_OP2);
  const adminDb = ctxDb(UID_ADMIN);
  const cmdPath = `/devices/${DEV_A}/commands/${VALID_CMD_ID}`;

  await assertSucceeds(set(ref(op1Db, cmdPath), validCommand({ sender: UID_OP1 })));
  // Same operator cannot overwrite
  await assertFails(set(ref(op1Db, cmdPath), validCommand({ sender: UID_OP1, ttlMs: 20000 })));
  // Second operator cannot overwrite same commandId (multi-operator conflict)
  await assertFails(set(ref(op2Db, cmdPath), validCommand({ sender: UID_OP2 })));
  // Operator cannot patch single child of existing command
  await assertFails(set(ref(op1Db, `${cmdPath}/ttlMs`), 20000));
  // Operator and admin cannot delete commands (only device deletes)
  await assertFails(remove(ref(op1Db, cmdPath)));
  await assertFails(remove(ref(adminDb, cmdPath)));
});

test('device can delete processed command and clear queue on boot, but cannot create or modify commands', async () => {
  const opDb = ctxDb(UID_OP1);
  const devDb = ctxDb(UID_DEV_A);
  const cmdPath = `/devices/${DEV_A}/commands/${VALID_CMD_ID}`;

  // Device cannot create command (single or bulk)
  await assertFails(set(ref(devDb, cmdPath), validCommand({ sender: UID_DEV_A, senderRole: 'operator' })));
  await assertFails(set(ref(devDb, `/devices/${DEV_A}/commands`), { [VALID_CMD_ID]: validCommand({ sender: UID_DEV_A }) }));

  // Operator creates two commands
  await assertSucceeds(set(ref(opDb, cmdPath), validCommand()));
  await assertSucceeds(set(ref(opDb, `/devices/${DEV_A}/commands/${VALID_CMD_ID_2}`), validCommand({ commandId: VALID_CMD_ID_2 })));

  // Device cannot modify or delete just a single child field
  await assertFails(set(ref(devDb, `${cmdPath}/ttlMs`), 5000));
  await assertFails(remove(ref(devDb, `${cmdPath}/params`)));

  // Device deletes one processed command
  await assertSucceeds(remove(ref(devDb, cmdPath)));
  // Device clears entire queue (boot cleanup)
  await assertSucceeds(remove(ref(devDb, `/devices/${DEV_A}/commands`)));
});

// ================================================================
// 5. Operator cannot write device-owned nodes
// ================================================================
test('operator cannot write any device-owned node', async () => {
  const opDb = ctxDb(UID_OP1);
  await assertFails(set(ref(opDb, `/devices/${DEV_A}/meta`), validMeta()));
  await assertFails(set(ref(opDb, `/devices/${DEV_A}/telemetry/latest`), validTelemetry()));
  await assertFails(set(ref(opDb, `/devices/${DEV_A}/telemetry/history/s000`), validTelemetry()));
  await assertFails(set(ref(opDb, `/devices/${DEV_A}/reportedState`), validReportedState()));
  await assertFails(set(ref(opDb, `/devices/${DEV_A}/acknowledgements/${VALID_CMD_ID}`), validAck()));
  await assertFails(set(ref(opDb, `/devices/${DEV_A}/alerts/active/GAS_HIGH`), validAlert()));
  await assertFails(set(ref(opDb, `/devices/${DEV_A}/alerts/log/a00`), validAlert()));
  await assertFails(set(ref(opDb, `/devices/${DEV_A}/settings`), validSettings()));
  await assertFails(set(ref(opDb, `/devices/${DEV_A}/display`), validDisplay()));
  await assertFails(set(ref(opDb, `/devices/${DEV_A}/heartbeat`), validHeartbeat()));
  await assertFails(set(ref(opDb, `/devices/${DEV_A}/emergency`), validEmergency()));
});

// ================================================================
// 6. Device-owned nodes & schema validation
// ================================================================
test('device writes valid telemetry, history slots, heartbeat, meta, reportedState, settings, display, emergency', async () => {
  const devDb = ctxDb(UID_DEV_A);
  const base = `/devices/${DEV_A}`;

  await assertSucceeds(set(ref(devDb, `${base}/meta`), validMeta()));
  await assertFails(set(ref(devDb, `${base}/meta`), validMeta(DEV_B)));

  await assertSucceeds(set(ref(devDb, `${base}/telemetry/latest`), validTelemetry()));
  await assertSucceeds(set(ref(devDb, `${base}/telemetry/history/s000`), validTelemetry({ seq: 0 })));
  await assertSucceeds(set(ref(devDb, `${base}/telemetry/history/s119`), validTelemetry({ seq: 119 })));

  await assertSucceeds(set(ref(devDb, `${base}/heartbeat`), validHeartbeat()));
  await assertSucceeds(set(ref(devDb, `${base}/reportedState`), validReportedState()));
  await assertSucceeds(set(ref(devDb, `${base}/settings`), validSettings()));
  await assertSucceeds(set(ref(devDb, `${base}/display`), validDisplay()));
  await assertSucceeds(set(ref(devDb, `${base}/emergency`), validEmergency()));

  await assertSucceeds(set(ref(devDb, `${base}/acknowledgements/${VALID_CMD_ID}`), validAck()));
  // Mirrored local ack id
  await assertSucceeds(set(ref(devDb, `${base}/acknowledgements/local_001-ab`), validAck('local_001-ab', { source: 'local', sender: 'a1b2c3d4' })));
  // Boot cleanup of acknowledgements
  await assertSucceeds(remove(ref(devDb, `${base}/acknowledgements`)));
});

test('telemetry history slot pattern, alert log slot pattern, alert type whitelist, and field validations are enforced', async () => {
  const devDb = ctxDb(UID_DEV_A);
  const base = `/devices/${DEV_A}`;

  // Bad history slot names
  for (const slot of ['s0', 's12', 's1234', 'x001', 's00a', 'latest']) {
    await assertFails(set(ref(devDb, `${base}/telemetry/history/${slot}`), validTelemetry()));
  }
  await assertFails(set(ref(devDb, `${base}/telemetry/extra`), { a: 1 }));
  // Telemetry type checks
  await assertFails(set(ref(devDb, `${base}/telemetry/latest`), validTelemetry({ seq: 'bad' })));
  await assertFails(set(ref(devDb, `${base}/telemetry/latest`), validTelemetry({
    gas: { raw: 'not-a-number', state: 'NORMAL' },
  })));
  const missingSeq = validTelemetry();
  delete missingSeq.seq;
  await assertFails(set(ref(devDb, `${base}/telemetry/latest`), missingSeq));

  // Whitelisted alert types succeed
  for (const t of [
    'GAS_HIGH', 'TEMP_HIGH', 'GAS_SENSOR_FAULT', 'DHT_FAULT',
    'EMERGENCY_STOP', 'FAILSAFE', 'MOTOR_TIMEOUT', 'SAFE_MODE',
  ]) {
    await assertSucceeds(set(ref(devDb, `${base}/alerts/active/${t}`), validAlert(t)));
  }
  // Invalid alert type & mismatched body type denied
  await assertFails(set(ref(devDb, `${base}/alerts/active/BATTERY_LOW`), validAlert('GAS_HIGH')));
  await assertFails(set(ref(devDb, `${base}/alerts/active/GAS_HIGH`), validAlert('TEMP_HIGH')));

  // Valid and invalid alert log slots
  await assertSucceeds(set(ref(devDb, `${base}/alerts/log/a00`), validAlert('GAS_HIGH')));
  await assertSucceeds(set(ref(devDb, `${base}/alerts/log/a49`), validAlert('SAFE_MODE')));
  for (const slot of ['a0', 'a123', 'b01', 'a0x']) {
    await assertFails(set(ref(devDb, `${base}/alerts/log/${slot}`), validAlert('GAS_HIGH')));
  }
  await assertFails(set(ref(devDb, `${base}/alerts/extra`), { a: 1 }));

  // Display, settings, reportedState, emergency, heartbeat, ack bounds
  await assertSucceeds(set(ref(devDb, `${base}/display`), validDisplay({ mode: 'TEAM', text: '' })));
  await assertFails(set(ref(devDb, `${base}/display`), validDisplay({ text: 'A'.repeat(64) })));
  await assertFails(set(ref(devDb, `${base}/display`), validDisplay({ durationS: 3601 })));
  await assertFails(set(ref(devDb, `${base}/display`), validDisplay({ mode: 'INVALID' })));
  await assertFails(set(ref(devDb, `${base}/settings`), validSettings({ connectionMode: 'BLUETOOTH' })));
  await assertFails(set(ref(devDb, `${base}/settings`), validSettings({ failsafeAction: 'EXPLODE' })));
  await assertFails(set(ref(devDb, `${base}/reportedState`), validReportedState({ safetyLock: 'UNKNOWN' })));
  await assertFails(set(ref(devDb, `${base}/reportedState`), validReportedState({
    stage1: { on: true, speed: 101, rampPct: 70, outputVerified: false },
  })));
  await assertFails(set(ref(devDb, `${base}/emergency`), validEmergency({ reason: 'R'.repeat(81) })));
  await assertFails(set(ref(devDb, `${base}/heartbeat`), validHeartbeat({ seq: 'bad' })));
  await assertFails(set(ref(devDb, `${base}/acknowledgements/${VALID_CMD_ID}`), validAck(VALID_CMD_ID, { status: 'MAYBE' })));
  await assertFails(set(ref(devDb, `${base}/acknowledgements/${VALID_CMD_ID}`), validAck(VALID_CMD_ID_2)));
  // Unknown node under device denied
  await assertFails(set(ref(devDb, `${base}/unknownNode`), { x: 1 }));
});

// ================================================================
// 7. desiredState
// ================================================================
test('desiredState: operator and admin valid writes succeed; wrong by, client ts, extra fields, viewer, device denied', async () => {
  const opDb = ctxDb(UID_OP1);
  const adminDb = ctxDb(UID_ADMIN);
  const viewerDb = ctxDb(UID_VIEWER);
  const devDb = ctxDb(UID_DEV_A);
  const p = `/devices/${DEV_A}/desiredState`;

  await assertSucceeds(set(ref(opDb, p), {
    stage1: { on: true, speed: 70 },
    stage3: { on: false },
    stage4: { on: false, speed: 60 },
    stage5: { on: false },
    by: UID_OP1,
    at: serverTimestamp(),
    commandId: VALID_CMD_ID,
  }));

  await assertSucceeds(update(ref(adminDb, p), {
    stage1: { on: false, speed: 0 },
    by: UID_ADMIN,
    at: serverTimestamp(),
  }));

  await assertFails(set(ref(opDb, p), {
    stage1: { on: true, speed: 70 },
    by: UID_OP2,
    at: serverTimestamp(),
  }));
  await assertFails(set(ref(opDb, p), {
    stage1: { on: true, speed: 70 },
    by: UID_OP1,
    at: Date.now(),
  }));
  await assertFails(set(ref(opDb, p), {
    stage1: { on: true, speed: 120 },
    by: UID_OP1,
    at: serverTimestamp(),
  }));
  await assertFails(set(ref(opDb, p), {
    stage1: { on: true, speed: 70 },
    by: UID_OP1,
    at: serverTimestamp(),
    extra: 1,
  }));
  await assertFails(set(ref(viewerDb, p), {
    stage1: { on: true, speed: 70 },
    by: UID_VIEWER,
    at: serverTimestamp(),
  }));
  await assertFails(set(ref(devDb, p), {
    stage1: { on: true, speed: 70 },
    by: UID_DEV_A,
    at: serverTimestamp(),
  }));
});

// ================================================================
// 8. Acknowledgement cleanup
// ================================================================
test('acknowledgements: operator/admin can delete individual acks only; viewer denied', async () => {
  const devDb = ctxDb(UID_DEV_A);
  const opDb = ctxDb(UID_OP1);
  const adminDb = ctxDb(UID_ADMIN);
  const viewerDb = ctxDb(UID_VIEWER);
  const ackBase = `/devices/${DEV_A}/acknowledgements`;

  await assertSucceeds(set(ref(devDb, `${ackBase}/${VALID_CMD_ID}`), validAck(VALID_CMD_ID)));
  await assertSucceeds(set(ref(devDb, `${ackBase}/${VALID_CMD_ID_2}`), validAck(VALID_CMD_ID_2)));

  // Viewer cannot delete; operator cannot modify or wipe whole node
  await assertFails(remove(ref(viewerDb, `${ackBase}/${VALID_CMD_ID}`)));
  await assertFails(set(ref(opDb, `${ackBase}/${VALID_CMD_ID}`), validAck(VALID_CMD_ID, { status: 'REJECTED' })));
  await assertFails(remove(ref(opDb, ackBase)));
  await assertFails(remove(ref(adminDb, ackBase)));

  // Operator & admin can delete individual acks
  await assertSucceeds(remove(ref(opDb, `${ackBase}/${VALID_CMD_ID}`)));
  await assertSucceeds(remove(ref(adminDb, `${ackBase}/${VALID_CMD_ID_2}`)));
});

// ================================================================
// 9. TEST_BUZZER command & reportedState.buzzer validation
// ================================================================
test('TEST_BUZZER: admin/operator allowed with valid pattern; viewer/device/invalid pattern/p10 denied', async () => {
  const opDb = ctxDb(UID_OP1);
  const adminDb = ctxDb(UID_ADMIN);
  const viewerDb = ctxDb(UID_VIEWER);
  const devDb = ctxDb(UID_DEV_A);
  const base = `/devices/${DEV_A}/commands`;

  // Operator & admin allowed for GAS, TEMP, EMERGENCY, STOP
  for (const [idx, pattern] of ['GAS', 'TEMP', 'EMERGENCY', 'STOP'].entries()) {
    const id = `c176650000001${idx}-ab12cd34`;
    const db = idx === 3 ? adminDb : opDb;
    const sender = idx === 3 ? UID_ADMIN : UID_OP1;
    const role = idx === 3 ? 'admin' : 'operator';
    await assertSucceeds(set(
      ref(db, `${base}/${id}`),
      validCommand({
        commandId: id,
        sender,
        senderRole: role,
        action: 'TEST_BUZZER',
        params: { pattern },
        priority: 0,
      })
    ));
  }

  // Invalid pattern, missing pattern, priority 10 denied
  await assertFails(set(
    ref(opDb, `${base}/c1766500000020-ab12cd34`),
    validCommand({
      commandId: 'c1766500000020-ab12cd34',
      action: 'TEST_BUZZER',
      params: { pattern: 'SIREN' },
    })
  ));
  await assertFails(set(
    ref(opDb, `${base}/c1766500000021-ab12cd34`),
    validCommand({
      commandId: 'c1766500000021-ab12cd34',
      action: 'TEST_BUZZER',
      params: { durationS: 5 },
    })
  ));
  await assertFails(set(
    ref(opDb, `${base}/c1766500000022-ab12cd34`),
    validCommand({
      commandId: 'c1766500000022-ab12cd34',
      action: 'TEST_BUZZER',
      params: { pattern: 'GAS' },
      priority: 10,
    })
  ));

  // Viewer and device denied
  await assertFails(set(
    ref(viewerDb, `${base}/c1766500000023-ab12cd34`),
    validCommand({
      commandId: 'c1766500000023-ab12cd34',
      sender: UID_VIEWER,
      senderRole: 'viewer',
      action: 'TEST_BUZZER',
      params: { pattern: 'GAS' },
    })
  ));
  await assertFails(set(
    ref(devDb, `${base}/c1766500000024-ab12cd34`),
    validCommand({
      commandId: 'c1766500000024-ab12cd34',
      sender: UID_DEV_A,
      senderRole: 'operator',
      action: 'TEST_BUZZER',
      params: { pattern: 'GAS' },
    })
  ));

  // Device reportedState.buzzer bounds
  await assertSucceeds(set(
    ref(devDb, `/devices/${DEV_A}/reportedState`),
    validReportedState({
      buzzer: { silenced: true, silenceLeftS: 24, testPattern: 'GAS' },
    })
  ));
  await assertFails(set(
    ref(devDb, `/devices/${DEV_A}/reportedState`),
    validReportedState({
      buzzer: { silenced: true, silenceLeftS: 301, testPattern: 'NONE' },
    })
  ));
  await assertFails(set(
    ref(devDb, `/devices/${DEV_A}/reportedState`),
    validReportedState({
      buzzer: { silenced: false, silenceLeftS: 0, testPattern: 'FAULT' },
    })
  ));
});

test('SET_OLED_IMAGE and IMAGE display mode are rejected after removal', async () => {
  const opDb = ctxDb(UID_OP1);
  const devDb = ctxDb(UID_DEV_A);
  const base = `/devices/${DEV_A}/commands`;

  const validBytes = Buffer.alloc(1024, 0xAA);
  const validB64 = validBytes.toString('base64');
  const validHash = 'a'.repeat(64);

  await assertFails(set(
    ref(opDb, `${base}/c1766500000030-ab12cd34`),
    validCommand({
      commandId: 'c1766500000030-ab12cd34',
      action: 'SET_OLED_IMAGE',
      params: { image: validB64, sha256: validHash, width: 128, height: 64 },
      priority: 0,
    })
  ));

  await assertFails(set(
    ref(devDb, `/devices/${DEV_A}/display`),
    validDisplay({ mode: 'IMAGE' })
  ));

  // Existing device firmware sending harmless extra legacy keys still succeeds via lenientOther.
  await assertSucceeds(set(
    ref(devDb, `/devices/${DEV_A}/display`),
    validDisplay({ mode: 'AUTO', hasImage: true, imageHash: validHash })
  ));
  // Custom OLED EYES mode is allowed.
  await assertSucceeds(set(
    ref(devDb, `/devices/${DEV_A}/display`),
    validDisplay({ mode: 'EYES' })
  ));
});

test('RUN_DIAG command and device /diag node enforce roles and schema', async () => {
  const opDb = ctxDb(UID_OP1);
  const adminDb = ctxDb(UID_ADMIN);
  const viewerDb = ctxDb(UID_VIEWER);
  const devDb = ctxDb(UID_DEV_A);
  const base = `/devices/${DEV_A}`;

  // Operator & admin can send RUN_DIAG (with or without chirpBuzzer param)
  await assertSucceeds(set(
    ref(opDb, `${base}/commands/c1766500000040-ab12cd34`),
    validCommand({
      commandId: 'c1766500000040-ab12cd34',
      action: 'RUN_DIAG',
      params: { chirpBuzzer: true },
    })
  ));
  await assertSucceeds(set(
    ref(adminDb, `${base}/commands/c1766500000041-ab12cd34`),
    {
      commandId: 'c1766500000041-ab12cd34',
      deviceId: DEV_A,
      sender: UID_ADMIN,
      source: 'cloud',
      action: 'RUN_DIAG',
      createdAt: serverTimestamp(),
      ttlMs: 15000,
      priority: 0,
    }
  ));

  // Viewer cannot send RUN_DIAG
  await assertFails(set(
    ref(viewerDb, `${base}/commands/c1766500000042-ab12cd34`),
    validCommand({
      commandId: 'c1766500000042-ab12cd34',
      sender: UID_VIEWER,
      senderRole: 'viewer',
      action: 'RUN_DIAG',
    })
  ));

  const validDiag = (overrides = {}) => Object.assign({
    seq: 1,
    ts: 1766500000000,
    uptimeMs: 4200,
    overall: 'WARN',
    source: 'BOOT',
    freeHeap: 145000,
    resetReason: 'POWERON',
    abnormalResets: 0,
    buzzerChirped: false,
    checks: {
      oled: { status: 'PASS', detail: 'SH1106 0x3C OK' },
      dht11: { status: 'PASS', detail: '31.0C 58%' },
      mq2: { status: 'WARN', detail: 'Warmup 56s raw=412' },
      nvs: { status: 'PASS', detail: 'WiFi+Cloud+custom PIN OK' },
      network: { status: 'PASS', detail: 'RSSI -61 NTP+Cloud OK' },
      memory: { status: 'PASS', detail: 'heap 142KB, POWERON' },
      buzzer: { status: 'PASS', detail: 'Ready (no chirp)' },
    },
  }, overrides);

  // Device can write valid /diag; operator/viewer cannot
  await assertSucceeds(set(ref(devDb, `${base}/diag`), validDiag()));
  await assertFails(set(ref(opDb, `${base}/diag`), validDiag()));
  await assertFails(set(ref(viewerDb, `${base}/diag`), validDiag()));
  // Viewer can read /diag
  await assertSucceeds(get(ref(viewerDb, `${base}/diag`)));
  // Invalid overall / source / check status rejected
  await assertFails(set(ref(devDb, `${base}/diag`), validDiag({ overall: 'UNKNOWN' })));
  await assertFails(set(ref(devDb, `${base}/diag`), validDiag({ source: 'REMOTE' })));
  await assertFails(set(ref(devDb, `${base}/diag`), validDiag({
    checks: { oled: { status: 'BAD', detail: 'nope' } },
  })));
});

test('exhibition /feedback allows public create-only, viewer+ read, admin delete', async () => {
  const anonDb = testEnv.unauthenticatedContext().database();
  const viewerDb = ctxDb(UID_VIEWER);
  const opDb = ctxDb(UID_OP1);
  const adminDb = ctxDb(UID_ADMIN);

  const fbId = 'fb1766900000000-ab12cd';
  const validFb = (overrides = {}) => ({
    name: 'Aarav Verma',
    role: 'JUDGE',
    rating: 5,
    message: 'Great working demo and safety system!',
    createdAt: serverTimestamp(),
    project: 'smart-waste-to-wealth',
    ...overrides,
  });

  // Public visitor can submit a valid feedback entry (no login needed)
  await assertSucceeds(set(ref(anonDb, `/feedback/${fbId}`), validFb()));

  // Public visitor CANNOT read feedback list, overwrite existing, or delete
  await assertFails(get(ref(anonDb, '/feedback')));
  await assertFails(get(ref(anonDb, `/feedback/${fbId}`)));
  await assertFails(set(ref(anonDb, `/feedback/${fbId}`), validFb({ message: 'tampered' })));
  await assertFails(remove(ref(anonDb, `/feedback/${fbId}`)));

  // Validation rejects bad ID, role, rating, oversized message, or extra fields
  await assertFails(set(ref(anonDb, '/feedback/bad-id'), validFb()));
  await assertFails(set(ref(anonDb, '/feedback/fb1766900000001-cd34ef'), validFb({ role: 'SPAM' })));
  await assertFails(set(ref(anonDb, '/feedback/fb1766900000002-cd34ef'), validFb({ rating: 6 })));
  await assertFails(set(ref(anonDb, '/feedback/fb1766900000003-cd34ef'), validFb({ rating: 3.5 })));
  await assertFails(set(ref(anonDb, '/feedback/fb1766900000004-cd34ef'), validFb({ message: 'x'.repeat(401) })));
  await assertFails(set(ref(anonDb, '/feedback/fb1766900000005-cd34ef'), validFb({ extra: 'nope' })));
  await assertFails(set(ref(anonDb, '/feedback/fb1766900000006-cd34ef'), validFb({ createdAt: 1700000000000 })));

  // Authenticated viewer/operator/admin and default ESP32 device can read (device cannot write/delete)
  const devDb = ctxDb(UID_DEV_A);
  await assertSucceeds(get(ref(viewerDb, '/feedback')));
  await assertSucceeds(get(ref(opDb, '/feedback')));
  await assertSucceeds(get(ref(adminDb, '/feedback')));
  await assertSucceeds(get(ref(devDb, '/feedback')));
  await assertFails(remove(ref(devDb, `/feedback/${fbId}`)));

  // Only admin can delete; operator/viewer cannot delete or wipe root
  await assertFails(remove(ref(viewerDb, `/feedback/${fbId}`)));
  await assertFails(remove(ref(opDb, `/feedback/${fbId}`)));
  await assertFails(remove(ref(adminDb, '/feedback')));
  await assertSucceeds(remove(ref(adminDb, `/feedback/${fbId}`)));
});

test('adminSecrets/wifi is readable/writable only by admin and consumed/deleted by device', async () => {
  const adminDb = ctxDb(UID_ADMIN);
  const opDb = ctxDb(UID_OP1);
  const viewerDb = ctxDb(UID_VIEWER);
  const devDb = ctxDb(UID_DEV_A);
  const p = `/adminSecrets/${DEV_A}/wifi`;
  const payload = {
    ssid: 'Exhibition-WiFi',
    password: 'SecretPassword123',
    reboot: true,
    at: serverTimestamp(),
  };

  // Operator & viewer cannot write or read
  await assertFails(set(ref(opDb, p), payload));
  await assertFails(set(ref(viewerDb, p), payload));
  await assertSucceeds(set(ref(adminDb, p), payload));
  await assertFails(get(ref(viewerDb, p)));
  await assertFails(get(ref(opDb, p)));
  await assertFails(get(ref(viewerDb, `/adminSecrets/${DEV_A}`)));

  // Admin & device can read; device cannot overwrite, only delete
  await assertSucceeds(get(ref(adminDb, p)));
  await assertSucceeds(get(ref(devDb, p)));
  await assertFails(set(ref(devDb, p), payload));
  await assertSucceeds(remove(ref(devDb, p)));
});
