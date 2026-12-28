#!/usr/bin/env node
/*
 * Generator for Firebase/database.rules.json (Smart Waste-to-Wealth, schema v4.0).
 *
 * RTDB rules JSON has no functions, so the role helpers would otherwise be copy-pasted
 * dozens of times. Edit THIS file, then run:
 *     node tools/build_rules.js          (from the Firebase/ folder)
 * The committed database.rules.json must match the generator output; the test suite
 * (tests/test/rules-sync.test.js) fails if they drift apart.
 *
 * Contract: Documentation/DATABASE_SCHEMA.md
 */
'use strict';
const fs = require('fs');
const path = require('path');

// ---------------------------------------------------------------- helpers (expressions)
const ROLE = "root.child('roles').child(auth.uid).val()";
const isAdmin = `(auth != null && ${ROLE} === 'admin')`;
const isOperator = `(auth != null && (${ROLE} === 'admin' || ${ROLE} === 'operator'))`;
const isViewer = `(auth != null && (${ROLE} === 'admin' || ${ROLE} === 'operator' || ${ROLE} === 'viewer'))`;
const isDevice = "(auth != null && root.child('deviceAccounts').child($deviceId).val() === auth.uid)";

const DEVICE_ID_RE = '/^[a-z0-9-]{3,32}$/';
const COMMAND_ID_RE = '/^c[0-9]{10,14}-[0-9a-f]{8}$/';
const FEEDBACK_ID_RE = '/^fb[0-9]{10,14}-[a-z0-9]{4,12}$/';
const ACK_ID_RE = '/^[A-Za-z0-9_-]{1,64}$/'; // cloud ids + local ids mirrored by the device
const ACTIONS = ['STAGE_SET', 'SET_SPEED', 'ALL_ON', 'ALL_OFF', 'EMERGENCY_STOP', 'EMERGENCY_RESET',
  'SET_SETTINGS', 'SET_DISPLAY', 'SILENCE_BUZZER', 'TEST_BUZZER', 'RUN_DIAG', 'PING'];
const ALERT_TYPES = ['GAS_HIGH', 'TEMP_HIGH', 'GAS_SENSOR_FAULT', 'DHT_FAULT', 'EMERGENCY_STOP',
  'FAILSAFE', 'MOTOR_TIMEOUT', 'SAFE_MODE'];

// ---------------------------------------------------------------- helpers (rule nodes)
const v = (expr) => ({ '.validate': expr });
const num = v('newData.isNumber()');
const bool = v('newData.isBoolean()');
const str = (max) => v(`newData.isString() && newData.val().length <= ${max}`);
const range = (lo, hi) => v(`newData.isNumber() && newData.val() >= ${lo} && newData.val() <= ${hi}`);
const oneOf = (list) => v(`newData.isString() && newData.val().matches(/^(${list.join('|')})$/)`);
const deny = v('false');
const obj = (children, extra) => Object.assign(
  { '.validate': extra ? `newData.hasChildren() && ${extra}` : 'newData.hasChildren()' }, children);
// Lenient catch-all for forward-compatible device fields: scalars (short strings) or objects.
const lenientOther = v('newData.isNumber() || newData.isBoolean() || (newData.isString() && newData.val().length <= 128) || newData.hasChildren()');

// ---------------------------------------------------------------- telemetry sample (§2.2)
const telemetrySample = (extraValidate) => Object.assign(obj({
  seq: num,
  ts: num,
  uptimeMs: num,
  heap: num,
  gas: obj({
    raw: num, voltage: num, sensorVoltage: num, pct: num, state: str(16), threshold: num,
    warmupLeftS: num, $other: lenientOther,
  }),
  dht: obj({
    tempC: num, humidity: num, ok: bool, state: str(16), tempThresholdC: num, ageMs: num,
    $other: lenientOther,
  }),
  turbidity: obj({ ntu: num, simulated: bool, source: str(16), $other: lenientOther }),
  net: obj({
    rssi: num, mode: str(16), ip: str(64), cloud: bool, wifi: bool, $other: lenientOther,
  }),
  $other: lenientOther,
}, extraValidate ? `newData.hasChild('seq') && ${extraValidate}` : "newData.hasChild('seq')"));

// ---------------------------------------------------------------- stage objects (§2.3/2.4)
const reportedStage = obj({
  on: bool, speed: range(0, 100), rampPct: range(0, 100), outputVerified: bool, monitoring: bool,
  $other: lenientOther,
});
const desiredStage = obj({ on: bool, speed: range(0, 100), $other: deny });

// ---------------------------------------------------------------- diag node (§2.13)
const diagCheckNode = obj({
  status: oneOf(['PASS', 'WARN', 'FAIL']),
  detail: str(64),
  $other: lenientOther,
}, "newData.hasChild('status')");

// ---------------------------------------------------------------- alert object (§2.12)
const alertFields = {
  type: oneOf(ALERT_TYPES),
  active: bool,
  level: oneOf(['INFO', 'WARNING', 'CRITICAL']),
  message: str(120),
  value: num,
  since: num,
  clearedAt: num,
  $other: lenientOther,
};

// ---------------------------------------------------------------- the tree
const rules = {
  rules: {
    '.read': false,
    '.write': false,

    // /roles/{uid} = "admin" | "operator" | "viewer"   (admins only)
    roles: {
      '.read': isAdmin,
      $uid: {
        '.read': 'auth != null && auth.uid === $uid',
        '.write': isAdmin,
        '.validate': "newData.isString() && newData.val().matches(/^(admin|operator|viewer)$/)",
      },
    },

    // /deviceAccounts/{deviceId} = "<uid of the ESP32 device account>"   (admins only)
    deviceAccounts: {
      '.read': isAdmin,
      $deviceId: {
        '.read': 'auth != null && data.val() === auth.uid',
        '.write': isAdmin,
        '.validate': `$deviceId.matches(${DEVICE_ID_RE}) && newData.isString() && newData.val().length >= 1 && newData.val().length <= 128`,
      },
    },

    // optional per-user profile
    users: {
      $uid: {
        '.read': 'auth != null && auth.uid === $uid',
        '.write': 'auth != null && auth.uid === $uid',
        profile: obj({ displayName: str(64), $other: deny }),
        $other: deny,
      },
    },

    // /feedback/{entryId} — exhibition QR feedback (public create-only, viewer+/default-device read, admin delete)
    feedback: {
      '.read': `${isViewer} || (auth != null && root.child('deviceAccounts').child('w2w-esp32-01').val() === auth.uid)`,
      '.write': false,
      $entryId: {
        '.write': `(!data.exists() && newData.exists() && $entryId.matches(${FEEDBACK_ID_RE})) || (${isAdmin} && !newData.exists())`,
        '.validate': "newData.hasChildren(['name', 'role', 'rating', 'message', 'createdAt'])",
        name: v('newData.isString() && newData.val().length >= 2 && newData.val().length <= 60'),
        role: oneOf(['JUDGE', 'FACULTY', 'STUDENT', 'VISITOR']),
        rating: v('newData.isNumber() && (newData.val() === 1 || newData.val() === 2 || newData.val() === 3 || newData.val() === 4 || newData.val() === 5)'),
        message: v('newData.isString() && newData.val().length >= 1 && newData.val().length <= 400'),
        createdAt: v('newData.isNumber() && newData.val() === now'),
        project: str(40),
        $other: deny,
      },
    },

    // /adminSecrets/{deviceId}/wifi — top-level so /devices/$deviceId/.read (viewer+) never cascades!
    adminSecrets: {
      '.read': false,
      '.write': false,
      $deviceId: {
        '.validate': `$deviceId.matches(${DEVICE_ID_RE})`,
        wifi: {
          '.read': `${isAdmin} || ${isDevice}`,
          '.write': `(${isAdmin} && newData.exists()) || (${isDevice} && !newData.exists())`,
          '.validate': "newData.hasChildren(['ssid', 'password', 'reboot', 'at'])",
          ssid: v('newData.isString() && newData.val().length >= 1 && newData.val().length <= 32'),
          password: str(63),
          reboot: bool,
          at: v('newData.isNumber() && newData.val() === now'),
          $other: deny,
        },
        $other: deny,
      },
    },

    devices: {
      '.read': isViewer,
      $deviceId: {
        '.read': `${isViewer} || ${isDevice}`,
        '.validate': `$deviceId.matches(${DEVICE_ID_RE})`,

        // ---- device-owned nodes ------------------------------------------------
        meta: Object.assign(obj({
          deviceId: v('newData.isString() && newData.val() === $deviceId'),
          name: str(64), fwVersion: str(32), board: str(32), pinProfile: str(32),
          bootAt: num, resetReason: str(32), $other: lenientOther,
        }), { '.write': isDevice }),

        telemetry: {
          '.write': isDevice,
          latest: telemetrySample(),
          history: {
            $slot: telemetrySample('$slot.matches(/^s[0-9]{3}$/)'),
          },
          $other: deny,
        },

        reportedState: Object.assign(obj({
          revision: num,
          ts: num,
          stage1: reportedStage, stage2: reportedStage, stage3: reportedStage,
          stage4: reportedStage, stage5: reportedStage,
          emergency: bool,
          safetyLock: oneOf(['NONE', 'EMERGENCY', 'GAS', 'TEMP', 'SAFE_MODE']),
          powerBudgetVerified: bool,
          buzzer: obj({
            silenced: bool,
            silenceLeftS: range(0, 300),
            testPattern: oneOf(['NONE', 'GAS', 'TEMP', 'EMERGENCY']),
            $other: lenientOther,
          }),
          controlLease: obj({
            source: oneOf(['cloud', 'local', 'none']), holder: str(128), untilMs: num, $other: lenientOther,
          }),
          $other: lenientOther,
        }), { '.write': isDevice }),

        acknowledgements: {
          '.write': isDevice, // device writes acks, prunes them, clears the node on boot
          $commandId: {
            '.write': `${isOperator} && !newData.exists()`, // operator/admin cleanup (delete only)
            '.validate': `$commandId.matches(${ACK_ID_RE}) && newData.hasChildren(['commandId', 'status'])`,
            commandId: v('newData.isString() && newData.val() === $commandId'),
            action: str(32),
            source: oneOf(['cloud', 'local']),
            sender: str(128),
            status: oneOf(['EXECUTED', 'REJECTED', 'EXPIRED', 'DUPLICATE', 'PARTIAL']),
            result: str(200),
            error: str(48),
            revision: num,
            receivedAt: num,
            executedAt: num,
            $other: lenientOther,
          },
        },

        alerts: {
          '.write': isDevice,
          active: {
            $type: obj(alertFields,
              `$type.matches(/^(${ALERT_TYPES.join('|')})$/) && (!newData.child('type').exists() || newData.child('type').val() === $type)`),
          },
          log: {
            $slot: obj(alertFields, '$slot.matches(/^a[0-9]{2}$/)'),
          },
          $other: deny,
        },

        settings: Object.assign(obj({
          gasThresholdRaw: num, gasHysteresisRaw: num, gasWarmupS: num,
          tempThresholdC: num, tempHysteresisC: num,
          telemetryIntervalMs: num, commandPollMs: num,
          failsafeTimeoutS: num, failsafeAction: oneOf(['ALL_OFF', 'MOTORS_OFF']),
          motorMaxRunS: num, autoShutdownOnGas: bool, autoShutdownOnTemp: bool,
          connectionMode: oneOf(['CLOUD', 'LOCAL', 'HYBRID']),
          controlLeaseS: num, allowSimultaneousMotors: bool,
          $other: lenientOther,
        }), { '.write': isDevice }),

        display: Object.assign(obj({
          mode: oneOf(['AUTO', 'LOGO', 'DEVELOPER', 'TELEMETRY', 'CUSTOM', 'ALERTS', 'TEAM', 'EYES']),
          text: str(63),
          durationS: range(0, 3600),
          driver: str(16), i2cAddress: str(8), detected: bool,
          appliedAt: num, revision: num,
          $other: lenientOther,
        }), { '.write': isDevice }),

        diag: Object.assign(obj({
          seq: num,
          ts: num,
          uptimeMs: num,
          overall: oneOf(['PASS', 'WARN', 'FAIL']),
          source: oneOf(['BOOT', 'COMMAND', 'SERIAL']),
          freeHeap: num,
          resetReason: str(32),
          abnormalResets: num,
          buzzerChirped: bool,
          checks: obj({
            oled: diagCheckNode,
            dht11: diagCheckNode,
            mq2: diagCheckNode,
            nvs: diagCheckNode,
            network: diagCheckNode,
            memory: diagCheckNode,
            buzzer: diagCheckNode,
            $other: lenientOther,
          }),
          $other: lenientOther,
        }, "newData.hasChildren(['seq', 'overall'])"), { '.write': isDevice }),

        heartbeat: Object.assign(obj({
          seq: num, uptimeMs: num, ts: num, serverTs: num, online: bool,
          fw: str(32), mode: str(16), rssi: num,
          $other: lenientOther,
        }, "newData.hasChild('seq')"), { '.write': isDevice }),

        emergency: Object.assign(obj({
          latched: bool, cause: str(32), reason: str(80), by: str(128),
          since: num, resetBy: str(128), resetAt: num,
          $other: lenientOther,
        }), { '.write': isDevice }),

        // ---- operator-owned nodes ----------------------------------------------
        desiredState: Object.assign(obj({
          stage1: desiredStage, stage2: desiredStage, stage3: desiredStage,
          stage4: desiredStage, stage5: desiredStage,
          by: v('newData.isString() && newData.val() === auth.uid'),
          at: v('newData.isNumber() && newData.val() === now'),
          commandId: str(40),
          $other: deny,
        }, "newData.hasChildren(['by', 'at'])"), { '.write': isOperator }),

        commands: {
          // device may only clear the whole queue (boot cleanup)
          '.write': `${isDevice} && !newData.exists()`,
          $commandId: {
            // create-only by operator/admin (no overwrite) | delete-only by the device
            '.write': `(${isOperator} && !data.exists() && newData.exists() && $deviceId.matches(${DEVICE_ID_RE})) || (${isDevice} && !newData.exists())`,
            '.validate': `$commandId.matches(${COMMAND_ID_RE}) && newData.hasChildren(['commandId', 'deviceId', 'sender', 'source', 'action', 'createdAt', 'ttlMs', 'priority']) && (newData.child('action').val() !== 'TEST_BUZZER' || (newData.child('params/pattern').isString() && newData.child('params/pattern').val().matches(/^(GAS|TEMP|EMERGENCY|STOP)$/)))`,
            commandId: v('newData.isString() && newData.val() === $commandId'),
            deviceId: v('newData.isString() && newData.val() === $deviceId'),
            sender: v('newData.isString() && newData.val() === auth.uid'),
            senderRole: v(`newData.isString() && newData.val() === ${ROLE}`),
            source: v("newData.isString() && newData.val() === 'cloud'"),
            action: oneOf(ACTIONS),
            params: {
              '.validate': 'newData.hasChildren()',
              $param: v('newData.isNumber() || newData.isBoolean() || (newData.isString() && newData.val().length <= 80)'),
            },
            createdAt: v('newData.isNumber() && newData.val() === now'),
            ttlMs: range(3000, 60000),
            expiresAt: v('newData.isNumber() && newData.val() > 0'),
            priority: v("newData.isNumber() && (newData.val() === 0 || (newData.val() === 10 && newData.parent().child('action').val() === 'EMERGENCY_STOP'))"),
            $other: deny,
          },
        },

        $other: deny,
      },
    },
  },
};

function build() {
  return JSON.stringify(rules, null, 2) + '\n';
}

module.exports = { build };

if (require.main === module) {
  const out = path.join(__dirname, '..', 'database.rules.json');
  fs.writeFileSync(out, build());
  console.log(`wrote ${out}`);
}
