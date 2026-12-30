// Host C++17 unit tests for Smart Waste-to-Wealth v4.0 pure firmware logic.
// Compiles directly against ESP32_Firmware/include/{types,protocol_logic}.h
// and ESP32_Firmware/src/protocol_logic.cpp (no Arduino dependencies).
// On Windows, verifies HMAC-SHA256 vectors against Windows CNG (bcrypt.lib).

#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#ifdef _WIN32
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#include <bcrypt.h>
#pragma comment(lib, "bcrypt.lib")
#endif

#include "protocol_logic.h"

using namespace w2w;

namespace {

int gPassed = 0;
int gFailed = 0;

#define EXPECT_TRUE(cond, msg)                                              \
  do {                                                                      \
    if (!(cond)) {                                                          \
      fprintf(stderr, "FAIL [%s:%d]: %s\n", __FILE__, __LINE__, msg);       \
      gFailed++;                                                            \
      return;                                                               \
    }                                                                       \
  } while (0)

#define EXPECT_EQ_INT(actual, expected, msg)                                \
  do {                                                                      \
    long long _a = static_cast<long long>(actual);                          \
    long long _e = static_cast<long long>(expected);                        \
    if (_a != _e) {                                                         \
      fprintf(stderr, "FAIL [%s:%d]: %s (got %lld, expected %lld)\n",       \
              __FILE__, __LINE__, msg, _a, _e);                             \
      gFailed++;                                                            \
      return;                                                               \
    }                                                                       \
  } while (0)

#define EXPECT_STR_EQ(actual, expected, msg)                                \
  do {                                                                      \
    if (!strEq((actual), (expected))) {                                     \
      fprintf(stderr, "FAIL [%s:%d]: %s (got '%s', expected '%s')\n",       \
              __FILE__, __LINE__, msg, (actual), (expected));               \
      gFailed++;                                                            \
      return;                                                               \
    }                                                                       \
  } while (0)

void pass(const char* name) {
  printf("PASS %s\n", name);
  gPassed++;
}

CommandInput makeCmd(const char* id, const char* src, const char* sender,
                     CommandAction action, uint64_t createdAt, uint32_t ttlMs,
                     uint64_t firstSeenMono) {
  CommandInput c;
  copyStr(c.commandId, sizeof(c.commandId), id);
  copyStr(c.deviceId, sizeof(c.deviceId), "w2w-esp32-01");
  copyStr(c.source, sizeof(c.source), src);
  copyStr(c.sender, sizeof(c.sender), sender);
  copyStr(c.senderRole, sizeof(c.senderRole), "operator");
  c.action = action;
  copyStr(c.rawAction, sizeof(c.rawAction), toString(action));
  c.createdAt = createdAt;
  c.ttlMs = ttlMs;
  c.firstSeenMonoMs = firstSeenMono;
  c.receivedMonoMs = static_cast<uint32_t>(firstSeenMono);
  c.receivedEpochMs = createdAt;
  c.fromLocal = strEq(src, "local");
  return c;
}

TimeContext makeTime(bool ntpSynced, uint64_t bootMs, uint64_t nowEpochMs,
                     uint32_t nowMonoMs) {
  TimeContext tc;
  tc.ntpSynced = ntpSynced;
  tc.bootEpochMs = ntpSynced ? bootMs : 0;
  tc.bootServerEpochMs = ntpSynced ? 0 : bootMs;
  tc.nowEpochMs = nowEpochMs;
  tc.nowMonoMs = nowMonoMs;
  tc.nowMonoMs64 = nowMonoMs;
  return tc;
}

#ifdef _WIN32
bool hostHmacSha256Hex(const char* key, const char* msg, char outHex[65]) {
  BCRYPT_ALG_HANDLE hAlg = nullptr;
  BCRYPT_HASH_HANDLE hHash = nullptr;
  if (BCryptOpenAlgorithmProvider(&hAlg, BCRYPT_SHA256_ALGORITHM, nullptr,
                                  BCRYPT_ALG_HANDLE_HMAC_FLAG) != 0) {
    return false;
  }
  DWORD objSize = 0, cbData = 0;
  BCryptGetProperty(hAlg, BCRYPT_OBJECT_LENGTH,
                    reinterpret_cast<PUCHAR>(&objSize), sizeof(objSize),
                    &cbData, 0);
  uint8_t* hashObj = static_cast<uint8_t*>(malloc(objSize));
  uint8_t digest[32]{};
  bool ok = hashObj != nullptr;
  if (ok && BCryptCreateHash(
                hAlg, &hHash, hashObj, objSize,
                reinterpret_cast<PUCHAR>(const_cast<char*>(key)),
                static_cast<ULONG>(strlen(key)), 0) != 0) {
    ok = false;
  }
  if (ok && BCryptHashData(
                hHash, reinterpret_cast<PUCHAR>(const_cast<char*>(msg)),
                static_cast<ULONG>(strlen(msg)), 0) != 0) {
    ok = false;
  }
  if (ok && BCryptFinishHash(hHash, digest, sizeof(digest), 0) != 0) {
    ok = false;
  }
  if (hHash) BCryptDestroyHash(hHash);
  if (hAlg) BCryptCloseAlgorithmProvider(hAlg, 0);
  free(hashObj);
  if (!ok) return false;
  bytesToHexLower(digest, sizeof(digest), outHex);
  return true;
}
#endif

void testCommandIdAndSchema() {
  EXPECT_TRUE(isValidCommandId("c1766500000000-ab12cd34"), "valid cmd id");
  EXPECT_TRUE(isValidCommandId("c1766500000-01234567"), "11 digit epoch valid");
  EXPECT_TRUE(!isValidCommandId("c1766500000000-AB12CD34"), "uppercase hex invalid");
  EXPECT_TRUE(!isValidCommandId("x1766500000000-ab12cd34"), "wrong prefix invalid");
  EXPECT_TRUE(!isValidCommandId("c12345-ab12cd34"), "too few digits invalid");
  EXPECT_TRUE(!isValidCommandId("c1766500000000-ab12cd3"), "7 hex invalid");
  EXPECT_TRUE(isValidDeviceId("w2w-esp32-01"), "valid deviceId");
  EXPECT_TRUE(!isValidDeviceId("W2W_BAD"), "uppercase/underscore deviceId invalid");
  EXPECT_TRUE(isValidPinDigits("246810"), "6 digit pin valid");
  EXPECT_TRUE(!isValidPinDigits("12345"), "5 digit pin invalid");
  EXPECT_TRUE(!isValidPinDigits("12345a"), "non-digit pin invalid");

  CommandCore core;
  HwCapabilities caps;
  core.reset("w2w-esp32-01", caps);
  ReportedState rep;
  SystemSettings set;
  DisplayState disp;
  SafetyLogic safety;
  safety.reset();

  // deviceId mismatch
  auto badDev = makeCmd("c1766500001000-00000001", "cloud", "uid1",
                        CommandAction::PING, 1766500001000ULL, 15000, 1000);
  copyStr(badDev.deviceId, sizeof(badDev.deviceId), "other-device");
  auto r = core.process(badDev, makeTime(true, 1766500000000ULL, 1766500002000ULL, 2000),
                        rep, set, disp, safety, false, false);
  EXPECT_EQ_INT(static_cast<int>(r.ack.status), static_cast<int>(CommandStatus::REJECTED), "mismatch rejected");
  EXPECT_EQ_INT(static_cast<int>(r.ack.error), static_cast<int>(CommandError::INVALID_COMMAND), "mismatch error");

  pass("command_id_and_schema");
}

void testExpiredAndPreBoot() {
  CommandCore core;
  HwCapabilities caps;
  core.reset("w2w-esp32-01", caps);
  ReportedState rep;
  SystemSettings set;
  DisplayState disp;
  SafetyLogic safety;
  safety.reset();

  const uint64_t boot = 1766500000000ULL;

  // Pre-boot command discarded (created before boot)
  auto pre = makeCmd("c1766499999000-00000001", "cloud", "uid1",
                     CommandAction::PING, boot - 1000, 15000, 5000);
  auto r1 = core.process(pre, makeTime(true, boot, boot + 5000, 5000),
                         rep, set, disp, safety, false, false);
  EXPECT_EQ_INT(static_cast<int>(r1.ack.status), static_cast<int>(CommandStatus::EXPIRED), "pre-boot status");
  EXPECT_EQ_INT(static_cast<int>(r1.ack.error), static_cast<int>(CommandError::EXPIRED), "pre-boot error");

  // Expired via createdAt + ttlMs < nowEpochMs
  auto exp = makeCmd("c1766500001000-00000002", "cloud", "uid1",
                     CommandAction::PING, boot + 1000, 5000, 8000);
  auto r2 = core.process(exp, makeTime(true, boot, boot + 8000, 8000),
                         rep, set, disp, safety, false, false);
  EXPECT_EQ_INT(static_cast<int>(r2.ack.status), static_cast<int>(CommandStatus::EXPIRED), "expired status");

  // Unsynced NTP using server-calibrated boot time: pre-boot rejected, fresh accepted
  auto preUnsync = makeCmd("c1766499999500-00000003", "cloud", "uid1",
                           CommandAction::PING, boot - 500, 15000, 2000);
  auto r3 = core.process(preUnsync, makeTime(false, boot, 0, 2000),
                         rep, set, disp, safety, false, false);
  EXPECT_EQ_INT(static_cast<int>(r3.ack.status), static_cast<int>(CommandStatus::EXPIRED), "unsynced pre-boot");

  auto freshUnsync = makeCmd("c1766500002000-00000004", "cloud", "uid1",
                             CommandAction::PING, boot + 2000, 15000, 2000);
  auto r4 = core.process(freshUnsync, makeTime(false, boot, 0, 3000),
                         rep, set, disp, safety, false, false);
  EXPECT_EQ_INT(static_cast<int>(r4.ack.status), static_cast<int>(CommandStatus::EXECUTED), "unsynced fresh accepted");

  // Monotonic TTL elapsed since first seen
  auto monoExp = makeCmd("c1766500002000-00000005", "cloud", "uid1",
                         CommandAction::PING, boot + 2000, 4000, 1000);
  auto r5 = core.process(monoExp, makeTime(false, boot, 0, 6000),
                         rep, set, disp, safety, false, false);
  EXPECT_EQ_INT(static_cast<int>(r5.ack.status), static_cast<int>(CommandStatus::EXPIRED), "mono ttl elapsed");

  // No clock anchor at all refuses cloud command
  TimeContext unanchored;
  unanchored.nowMonoMs = 2000;
  unanchored.nowMonoMs64 = 2000;
  auto r6 = core.process(makeCmd("c1766500003000-00000006", "cloud", "uid1",
                                 CommandAction::PING, boot + 3000, 15000, 2000),
                         unanchored, rep, set, disp, safety, false, false);
  EXPECT_EQ_INT(static_cast<int>(r6.ack.status), static_cast<int>(CommandStatus::EXPIRED), "unanchored refused");

  pass("expired_and_preboot");
}

void testDuplicateRing() {
  CommandCore core;
  HwCapabilities caps;
  core.reset("w2w-esp32-01", caps);
  ReportedState rep;
  SystemSettings set;
  DisplayState disp;
  SafetyLogic safety;
  safety.reset();

  const uint64_t boot = 1766500000000ULL;
  auto c = makeCmd("c1766500001000-deadbeef", "cloud", "uid1",
                   CommandAction::PING, boot + 1000, 15000, 1000);
  auto r1 = core.process(c, makeTime(true, boot, boot + 1500, 1500),
                         rep, set, disp, safety, false, false);
  EXPECT_EQ_INT(static_cast<int>(r1.ack.status), static_cast<int>(CommandStatus::EXECUTED), "first ok");
  auto r2 = core.process(c, makeTime(true, boot, boot + 1600, 1600),
                         rep, set, disp, safety, false, false);
  EXPECT_EQ_INT(static_cast<int>(r2.ack.status), static_cast<int>(CommandStatus::DUPLICATE), "dup rejected");
  EXPECT_EQ_INT(static_cast<int>(r2.ack.error), static_cast<int>(CommandError::DUPLICATE), "dup error");

  // Push 64 more unique IDs so the oldest gets evicted from the 64-entry ring
  DuplicateRing<64> ring;
  ring.insert("c1766500000000-00000000");
  for (int i = 1; i <= 64; ++i) {
    char id[32];
    snprintf(id, sizeof(id), "c1766500000000-%08x", i);
    ring.insert(id);
  }
  EXPECT_EQ_INT(ring.size(), 64, "ring capped at 64");
  EXPECT_TRUE(!ring.contains("c1766500000000-00000000"), "oldest evicted");
  EXPECT_TRUE(ring.contains("c1766500000000-00000040"), "newest retained");

  pass("duplicate_ring");
}

void testEmergencyLatchAndReset() {
  CommandCore core;
  HwCapabilities caps;
  core.reset("w2w-esp32-01", caps);
  ReportedState rep;
  SystemSettings set;
  DisplayState disp;
  SafetyLogic safety;
  safety.reset();
  const uint64_t boot = 1766500000000ULL;

  // Start stage 1 first
  auto s1 = makeCmd("c1766500001000-00000001", "cloud", "uid1",
                    CommandAction::STAGE_SET, boot + 1000, 15000, 1000);
  s1.hasStage = true; s1.stage = 1; s1.hasOn = true; s1.on = true;
  s1.hasSpeed = true; s1.speed = 70;
  auto r1 = core.process(s1, makeTime(true, boot, boot + 1100, 1100),
                         rep, set, disp, safety, false, false);
  EXPECT_EQ_INT(static_cast<int>(r1.ack.status), static_cast<int>(CommandStatus::EXECUTED), "stage1 started");
  EXPECT_TRUE(rep.stage1On, "stage1 ON");

  // Emergency stop from local overrides cloud lease immediately
  auto estop = makeCmd("c1766500001000-00000002", "local", "pair1",
                       CommandAction::EMERGENCY_STOP, boot + 1200, 15000, 1200);
  copyStr(estop.reason, sizeof(estop.reason), "exhibition demo");
  auto r2 = core.process(estop, makeTime(true, boot, boot + 1200, 1200),
                         rep, set, disp, safety, false, false);
  EXPECT_EQ_INT(static_cast<int>(r2.ack.status), static_cast<int>(CommandStatus::EXECUTED), "estop ok");
  EXPECT_TRUE(!rep.stage1On && rep.emergency && safety.isEmergencyLatched(), "estop latched & outputs off");

  // Start rejected during emergency
  auto s3 = makeCmd("c1766500001000-00000003", "cloud", "uid1",
                    CommandAction::STAGE_SET, boot + 1300, 15000, 1300);
  s3.hasStage = true; s3.stage = 3; s3.hasOn = true; s3.on = true;
  auto r3 = core.process(s3, makeTime(true, boot, boot + 1300, 1300),
                         rep, set, disp, safety, false, false);
  EXPECT_EQ_INT(static_cast<int>(r3.ack.status), static_cast<int>(CommandStatus::REJECTED), "start blocked");
  EXPECT_EQ_INT(static_cast<int>(r3.ack.error), static_cast<int>(CommandError::EMERGENCY_LOCKED), "emergency locked");

  // Reset with bad confirm rejected
  auto badRst = makeCmd("c1766500001000-00000004", "cloud", "uid1",
                        CommandAction::EMERGENCY_RESET, boot + 1400, 15000, 1400);
  copyStr(badRst.confirm, sizeof(badRst.confirm), "NOPE");
  auto r4 = core.process(badRst, makeTime(true, boot, boot + 1400, 1400),
                         rep, set, disp, safety, false, false);
  EXPECT_EQ_INT(static_cast<int>(r4.ack.error), static_cast<int>(CommandError::BAD_CONFIRMATION), "bad confirm");

  // Reset blocked while gas alarm active
  auto rstGas = makeCmd("c1766500001000-00000005", "cloud", "uid1",
                        CommandAction::EMERGENCY_RESET, boot + 1500, 15000, 1500);
  copyStr(rstGas.confirm, sizeof(rstGas.confirm), "RESET-EMERGENCY");
  auto r5 = core.process(rstGas, makeTime(true, boot, boot + 1500, 1500),
                         rep, set, disp, safety, true, false);
  EXPECT_EQ_INT(static_cast<int>(r5.ack.error), static_cast<int>(CommandError::SAFETY_LOCK_GAS), "gas blocks reset");

  // Valid reset clears latch and NEVER restarts outputs
  auto rstOk = makeCmd("c1766500001000-00000006", "cloud", "uid1",
                       CommandAction::EMERGENCY_RESET, boot + 1600, 15000, 1600);
  copyStr(rstOk.confirm, sizeof(rstOk.confirm), "RESET-EMERGENCY");
  auto r6 = core.process(rstOk, makeTime(true, boot, boot + 1600, 1600),
                         rep, set, disp, safety, false, false);
  EXPECT_EQ_INT(static_cast<int>(r6.ack.status), static_cast<int>(CommandStatus::EXECUTED), "reset ok");
  EXPECT_TRUE(!rep.emergency && !rep.stage1On && !rep.stage3On && !rep.stage4On && !rep.stage5On,
              "reset never restarts outputs");

  pass("emergency_latch_and_reset");
}

void testAllOnPowerBudget() {
  CommandCore core;
  HwCapabilities caps;
  caps.powerBudgetVerified = false;
  core.reset("w2w-esp32-01", caps);
  ReportedState rep;
  SystemSettings set;
  DisplayState disp;
  SafetyLogic safety;
  safety.reset();
  const uint64_t boot = 1766500000000ULL;

  // ALL_ON returns PARTIAL and skips Stage 4
  auto allOn = makeCmd("c1766500001000-00000001", "cloud", "uid1",
                       CommandAction::ALL_ON, boot + 1000, 15000, 1000);
  auto r1 = core.process(allOn, makeTime(true, boot, boot + 1000, 1000),
                         rep, set, disp, safety, false, false);
  EXPECT_EQ_INT(static_cast<int>(r1.ack.status), static_cast<int>(CommandStatus::PARTIAL), "ALL_ON partial");
  EXPECT_EQ_INT(static_cast<int>(r1.ack.error), static_cast<int>(CommandError::POWER_BUDGET_UNVERIFIED), "power budget error");
  EXPECT_TRUE(r1.effects.staggerIncludeStage1 && r1.effects.staggerIncludeStage3 &&
                  r1.effects.staggerIncludeStage5 && !r1.effects.staggerIncludeStage4,
              "stage4 skipped");

  // Running Stage 1 blocks Stage 4
  rep.stage1On = true;
  auto s4 = makeCmd("c1766500001000-00000002", "cloud", "uid1",
                    CommandAction::STAGE_SET, boot + 1200, 15000, 1200);
  s4.hasStage = true; s4.stage = 4; s4.hasOn = true; s4.on = true;
  auto r2 = core.process(s4, makeTime(true, boot, boot + 1200, 1200),
                         rep, set, disp, safety, false, false);
  EXPECT_EQ_INT(static_cast<int>(r2.ack.error), static_cast<int>(CommandError::POWER_BUDGET_UNVERIFIED), "s4 blocked while s1 on");

  // Running Stage 4 blocks Stage 1 during ALL_ON (never energize both motors)
  rep.stage1On = false;
  rep.stage4On = true;
  auto allOnS4 = makeCmd("c1766500001000-00000004", "cloud", "uid1",
                         CommandAction::ALL_ON, boot + 1300, 15000, 1300);
  auto rS4 = core.process(allOnS4, makeTime(true, boot, boot + 1300, 1300),
                          rep, set, disp, safety, false, false);
  EXPECT_EQ_INT(static_cast<int>(rS4.ack.status), static_cast<int>(CommandStatus::PARTIAL),
                "ALL_ON partial when stage4 ON");
  EXPECT_EQ_INT(static_cast<int>(rS4.ack.error),
                static_cast<int>(CommandError::POWER_BUDGET_UNVERIFIED),
                "power budget error when stage4 ON");
  EXPECT_TRUE(!rS4.effects.staggerIncludeStage1 && !rS4.effects.staggerIncludeStage4 &&
                  rS4.effects.staggerIncludeStage3 && rS4.effects.staggerIncludeStage5,
              "stage1 skipped and stage4 untouched when stage4 already ON");

  // When both compile flag & runtime flag are true, ALL_ON is EXECUTED with Stage 4
  caps.powerBudgetVerified = true;
  core.setCapabilities(caps);
  set.allowSimultaneousMotors = true;
  rep.stage1On = false;
  rep.stage4On = false;
  auto allOn2 = makeCmd("c1766500001000-00000003", "cloud", "uid1",
                        CommandAction::ALL_ON, boot + 1500, 15000, 1500);
  auto r3 = core.process(allOn2, makeTime(true, boot, boot + 1500, 1500),
                         rep, set, disp, safety, false, false);
  EXPECT_EQ_INT(static_cast<int>(r3.ack.status), static_cast<int>(CommandStatus::EXECUTED), "ALL_ON full");
  EXPECT_TRUE(r3.effects.staggerIncludeStage4, "stage4 included");

  pass("all_on_power_budget");
}

void testControlLeaseConflict() {
  CommandCore core;
  HwCapabilities caps;
  core.reset("w2w-esp32-01", caps);
  ReportedState rep;
  SystemSettings set;
  set.controlLeaseS = 10;
  DisplayState disp;
  SafetyLogic safety;
  safety.reset();
  const uint64_t boot = 1766500000000ULL;

  // Cloud starts Stage 3 -> acquires lease for 10 s
  auto cStart = makeCmd("c1766500001000-00000001", "cloud", "uidA",
                        CommandAction::STAGE_SET, boot + 1000, 15000, 1000);
  cStart.hasStage = true; cStart.stage = 3; cStart.hasOn = true; cStart.on = true;
  auto r1 = core.process(cStart, makeTime(true, boot, boot + 1000, 1000),
                         rep, set, disp, safety, false, false);
  EXPECT_EQ_INT(static_cast<int>(r1.ack.status), static_cast<int>(CommandStatus::EXECUTED), "cloud acquired lease");

  // Local start at t=5s rejected with CONFLICT_CONTROL_LEASE
  auto lStart = makeCmd("c1766500005000-00000002", "local", "pair1",
                        CommandAction::STAGE_SET, boot + 5000, 15000, 5000);
  lStart.hasStage = true; lStart.stage = 5; lStart.hasOn = true; lStart.on = true;
  auto r2 = core.process(lStart, makeTime(true, boot, boot + 5000, 5000),
                         rep, set, disp, safety, false, false);
  EXPECT_EQ_INT(static_cast<int>(r2.ack.error), static_cast<int>(CommandError::CONFLICT_CONTROL_LEASE), "lease conflict");

  // Local PING & ALL_OFF are NOT blocked by lease
  auto lPing = makeCmd("c1766500005000-00000003", "local", "pair1",
                       CommandAction::PING, boot + 5500, 15000, 5500);
  auto r3 = core.process(lPing, makeTime(true, boot, boot + 5500, 5500),
                         rep, set, disp, safety, false, false);
  EXPECT_EQ_INT(static_cast<int>(r3.ack.status), static_cast<int>(CommandStatus::EXECUTED), "ping bypasses lease");

  auto lOff = makeCmd("c1766500005000-00000004", "local", "pair1",
                      CommandAction::ALL_OFF, boot + 6000, 15000, 6000);
  auto r4 = core.process(lOff, makeTime(true, boot, boot + 6000, 6000),
                         rep, set, disp, safety, false, false);
  EXPECT_EQ_INT(static_cast<int>(r4.ack.status), static_cast<int>(CommandStatus::EXECUTED), "all_off bypasses lease");

  // After 10 s lease expires, local start succeeds
  auto lStart2 = makeCmd("c1766500012000-00000005", "local", "pair1",
                         CommandAction::STAGE_SET, boot + 12000, 15000, 12000);
  lStart2.hasStage = true; lStart2.stage = 5; lStart2.hasOn = true; lStart2.on = true;
  auto r5 = core.process(lStart2, makeTime(true, boot, boot + 12000, 12000),
                         rep, set, disp, safety, false, false);
  EXPECT_EQ_INT(static_cast<int>(r5.ack.status), static_cast<int>(CommandStatus::EXECUTED), "lease expired ok");

  pass("control_lease_conflict");
}

void testFailsafe() {
  SafetyLogic safety;
  safety.reset();
  SystemSettings set;
  set.failsafeTimeoutS = 30;
  set.failsafeAction = FailsafeAction::ALL_OFF;

  safety.markCloudActivity(1000);
  auto e1 = safety.evaluate(false, false, false, false, 29000, 0, set);
  EXPECT_TRUE(!e1.failsafeTriggered, "not triggered before timeout");

  auto e2 = safety.evaluate(false, false, false, false, 31000, 0, set);
  EXPECT_TRUE(e2.failsafeTriggered && e2.triggerShutdownAll, "ALL_OFF failsafe triggered");

  // Recovery clears active flag, emits failsafeCleared, and NEVER triggers restart
  safety.markCloudActivity(35000);
  auto e3 = safety.evaluate(false, false, false, false, 35500, 0, set);
  EXPECT_TRUE(!safety.isFailsafeActive() && !e3.failsafeTriggered &&
                  e3.failsafeCleared && !e3.triggerShutdownAll &&
                  !e3.triggerShutdownMotors,
              "recovered cleanly with failsafeCleared and without restart");

  // MOTORS_OFF failsafe mode
  set.failsafeAction = FailsafeAction::MOTORS_OFF;
  auto e4 = safety.evaluate(false, false, false, false, 66000, 0, set);
  EXPECT_TRUE(e4.failsafeTriggered && e4.triggerShutdownMotors && !e4.triggerShutdownAll,
              "MOTORS_OFF failsafe triggered");

  // Cross-core skew: lastCommMonoMs slightly ahead of nowMonoMs must NOT underflow
  SafetyLogic skewSafety;
  skewSafety.reset();
  set.failsafeAction = FailsafeAction::ALL_OFF;
  skewSafety.markCloudActivity(1005);
  auto eSkew = skewSafety.evaluate(false, false, false, false, 1000, 0, set);
  EXPECT_TRUE(!eSkew.failsafeTriggered && !skewSafety.isFailsafeActive(),
              "cross-core timestamp skew does not trigger false failsafe");

  // 32-bit millis() wraparound works accurately
  SafetyLogic wrapSafety;
  wrapSafety.reset();
  wrapSafety.markCloudActivity(0xFFFFFF00u);
  auto eWrapOk = wrapSafety.evaluate(false, false, false, false, 100u, 0, set);
  EXPECT_TRUE(!eWrapOk.failsafeTriggered, "wraparound short elapsed stays healthy");
  auto eWrapTo = wrapSafety.evaluate(false, false, false, false, 30000u, 0, set);
  EXPECT_TRUE(eWrapTo.failsafeTriggered && eWrapTo.triggerShutdownAll,
              "wraparound >=30s triggers failsafe");

  pass("failsafe_trigger_and_recovery");
}

void testGasAndTempHysteresisAndFaults() {
  SystemSettings set;
  set.gasWarmupS = 10;
  set.gasThresholdRaw = 1800;
  set.gasHysteresisRaw = 150;
  set.tempThresholdC = 45.0f;
  set.tempHysteresisC = 2.0f;

  GasConfig cfg;
  cfg.windowSize = 1;  // direct step testing
  cfg.dividerRatio = 2.0f;
  GasLogic gas;
  gas.reset(0, cfg);

  // Warmup suppresses alarm
  gas.ingest(2200, 1700, 5000, set);
  EXPECT_EQ_INT(static_cast<int>(gas.reading().state), static_cast<int>(GasState::WARMUP), "warmup active");
  EXPECT_TRUE(gas.reading().warmupLeftS == 5, "warmupLeftS=5");

  // Post-warmup triggers ALARM and computes divider sensorVoltage
  gas.ingest(1850, 1500, 11000, set);
  EXPECT_EQ_INT(static_cast<int>(gas.reading().state), static_cast<int>(GasState::ALARM), "gas alarm on");
  EXPECT_TRUE(fabsf(gas.reading().sensorVoltage - 3.0f) < 0.01f, "divider ratio 2.0x");

  // Inside hysteresis band (1700 > 1650) -> stays ALARM
  gas.ingest(1700, 1300, 12000, set);
  EXPECT_EQ_INT(static_cast<int>(gas.reading().state), static_cast<int>(GasState::ALARM), "gas stays alarm in band");

  // Below threshold - hysteresis (1640 <= 1650) -> NORMAL
  gas.ingest(1640, 1250, 13000, set);
  EXPECT_EQ_INT(static_cast<int>(gas.reading().state), static_cast<int>(GasState::NORMAL), "gas clears below band");

  // Stuck-low fault after > 10 s
  gas.ingest(2, 0, 20000, set);
  EXPECT_TRUE(!gas.isFault(), "fault not instant");
  gas.ingest(2, 0, 30500, set);
  EXPECT_EQ_INT(static_cast<int>(gas.reading().state), static_cast<int>(GasState::FAULT), "stuck low fault");
  // Recovery on valid sample
  gas.ingest(900, 700, 31000, set);
  EXPECT_EQ_INT(static_cast<int>(gas.reading().state), static_cast<int>(GasState::NORMAL), "gas fault recovers");

  // DHT11 alarm + hysteresis + 3 consecutive NaN fault
  DhtLogic dht;
  dht.reset(0);
  dht.ingest(true, 45.5f, 55.0f, 2500, set);
  EXPECT_EQ_INT(static_cast<int>(dht.reading().state), static_cast<int>(DhtState::ALARM), "temp alarm on");
  dht.ingest(true, 44.0f, 55.0f, 5000, set);
  EXPECT_EQ_INT(static_cast<int>(dht.reading().state), static_cast<int>(DhtState::ALARM), "temp stays alarm in band");
  dht.ingest(true, 42.9f, 55.0f, 7500, set);
  EXPECT_EQ_INT(static_cast<int>(dht.reading().state), static_cast<int>(DhtState::NORMAL), "temp clears below band");

  dht.ingest(false, NAN, NAN, 10000, set);
  dht.ingest(false, NAN, NAN, 12500, set);
  EXPECT_TRUE(!dht.isFault(), "2 NaNs not yet fault");
  dht.ingest(false, NAN, NAN, 15000, set);
  EXPECT_EQ_INT(static_cast<int>(dht.reading().state), static_cast<int>(DhtState::FAULT), "3 NaNs triggers fault");
  dht.ingest(true, 30.0f, 50.0f, 17500, set);
  EXPECT_EQ_INT(static_cast<int>(dht.reading().state), static_cast<int>(DhtState::NORMAL), "dht recovers");

  pass("gas_temp_hysteresis_and_faults");
}

void testTurbiditySimulation() {
  TurbidityCore sim;
  sim.reset(0, 5.0f, 80.0f);
  EXPECT_TRUE(sim.reading().simulated, "labelled simulated");
  EXPECT_STR_EQ(sim.reading().source, "SIMULATION", "source SIMULATION");

  float startNtu = sim.reading().ntu;
  for (uint32_t t = 500; t <= 40000; t += 500) {
    sim.update(true, t, 500);
  }
  float afterPumpOn = sim.reading().ntu;
  EXPECT_TRUE(afterPumpOn < 15.0f && afterPumpOn < startNtu, "decays toward ~5 NTU when pump ON");
  EXPECT_TRUE(afterPumpOn >= 5.0f && afterPumpOn <= 80.0f, "clamped inside [5,80]");

  for (uint32_t t = 40500; t <= 120000; t += 500) {
    sim.update(false, t, 500);
  }
  float afterPumpOff = sim.reading().ntu;
  EXPECT_TRUE(afterPumpOff > afterPumpOn && afterPumpOff > 60.0f, "drifts back toward ~80 NTU when pump OFF");
  EXPECT_TRUE(afterPumpOff <= 80.0f, "upper clamped at 80");

  pass("turbidity_simulation");
}

void testSettingsClampingAndDisplaySanitize() {
  SystemSettings s;
  SettingsPatch p;
  p.hasGasThresholdRaw = true; p.gasThresholdRaw = 9999;   // -> 4000
  p.hasGasHysteresisRaw = true; p.gasHysteresisRaw = 5;    // -> 20
  p.hasTempThresholdC = true; p.tempThresholdC = 10.0f;    // -> 20.0
  p.hasTelemetryIntervalMs = true; p.telemetryIntervalMs = 100; // -> 2000
  p.hasCommandPollMs = true; p.commandPollMs = 50000;      // -> 10000
  p.hasControlLeaseS = true; p.controlLeaseS = 999;        // -> 60
  p.hasMotorMaxRunS = true; p.motorMaxRunS = 1;            // -> 10
  auto res = applySettingsPatch(s, p, false, false);
  EXPECT_TRUE(res.changed && res.anyClamped, "clamped flag set");
  EXPECT_EQ_INT(s.gasThresholdRaw, 4000, "gasThreshold clamped");
  EXPECT_EQ_INT(s.gasHysteresisRaw, 20, "gasHysteresis clamped");
  EXPECT_TRUE(fabsf(s.tempThresholdC - 20.0f) < 0.01f, "tempThreshold clamped");
  EXPECT_EQ_INT(s.telemetryIntervalMs, 2000, "telemetryInterval clamped");
  EXPECT_EQ_INT(s.commandPollMs, 10000, "commandPoll clamped");
  EXPECT_EQ_INT(s.controlLeaseS, 60, "lease clamped");
  EXPECT_EQ_INT(s.motorMaxRunS, 10, "motorMaxRunS clamped");

  // Non-admin cannot disable failsafe (0)
  SettingsPatch pAdm;
  pAdm.hasFailsafeTimeoutS = true; pAdm.failsafeTimeoutS = 0;
  auto rNonAdm = applySettingsPatch(s, pAdm, false, false);
  EXPECT_TRUE(rNonAdm.unauthorizedRejected, "non-admin failsafe=0 rejected");
  auto rAdm = applySettingsPatch(s, pAdm, false, true);
  EXPECT_TRUE(rAdm.changed && s.failsafeTimeoutS == 0, "admin failsafe=0 allowed");

  // allowSimultaneousMotors rejected when HW_POWER_BUDGET_VERIFIED=0
  SettingsPatch pSim;
  pSim.hasAllowSimultaneousMotors = true; pSim.allowSimultaneousMotors = true;
  auto rPow = applySettingsPatch(s, pSim, false, true);
  EXPECT_TRUE(rPow.powerBudgetRejected && !s.allowSimultaneousMotors, "power budget gate enforced");

  // Display ASCII sanitization + 63-char cap
  char out[64];
  sanitizePrintableAscii("Hi\x01\nLCIT 123456789012345678901234567890123456789012345678901234567890",
                         out, sizeof(out), 63);
  EXPECT_EQ_INT(static_cast<int>(strlen(out)), 63, "display text capped at 63");
  EXPECT_TRUE(out[0] == 'H' && out[1] == 'i' && out[2] == 'L', "non-printable stripped");

  // TEAM display mode enum & SET_DISPLAY handling
  DisplayMode dm = DisplayMode::AUTO;
  EXPECT_TRUE(parseDisplayMode("TEAM", dm) && dm == DisplayMode::TEAM,
              "parseDisplayMode TEAM");
  EXPECT_STR_EQ(toString(DisplayMode::TEAM), "TEAM", "toString TEAM");

  CommandCore core;
  HwCapabilities caps;
  core.reset("w2w-esp32-01", caps);
  ReportedState rep;
  DisplayState disp;
  SafetyLogic safety;
  safety.reset();
  auto teamCmd = makeCmd("c1766500001000-00000099", "cloud", "uid-op",
                         CommandAction::SET_DISPLAY, 1766500001000ULL, 15000, 1000);
  teamCmd.hasDisplayMode = true;
  teamCmd.displayMode = DisplayMode::TEAM;
  teamCmd.hasDisplayText = true;
  copyStr(teamCmd.displayText, sizeof(teamCmd.displayText), "");
  auto rTeam = core.process(teamCmd,
                            makeTime(true, 1766500000000ULL, 1766500001000ULL, 1000),
                            rep, s, disp, safety, false, false);
  EXPECT_EQ_INT(static_cast<int>(rTeam.ack.status),
                static_cast<int>(CommandStatus::EXECUTED), "SET_DISPLAY TEAM executed");
  EXPECT_TRUE(disp.mode == DisplayMode::TEAM, "display mode set to TEAM");

  pass("settings_clamping_and_display");
}

void testCrashLoopSafeMode() {
  BootCrashState st;
  clearBootCrashState(st);
  EXPECT_TRUE(!evaluateBootCrashLoop(st, true, 4, 3, 60), "1st panic");
  recordBootUptime(st, 10);
  EXPECT_TRUE(!evaluateBootCrashLoop(st, true, 4, 3, 60), "2nd panic at 10s");
  recordBootUptime(st, 15);
  EXPECT_TRUE(evaluateBootCrashLoop(st, true, 4, 3, 60), "3rd panic at 25s triggers SAFE_MODE");

  // Normal reset clears counter
  EXPECT_TRUE(!evaluateBootCrashLoop(st, false, 1, 3, 60), "poweron resets counter");

  // Slow crashes (>60s apart) don't trip safe mode
  EXPECT_TRUE(!evaluateBootCrashLoop(st, true, 4, 3, 60), "slow 1");
  recordBootUptime(st, 40);
  EXPECT_TRUE(!evaluateBootCrashLoop(st, true, 4, 3, 60), "slow 2 at 40s");
  recordBootUptime(st, 30);
  EXPECT_TRUE(!evaluateBootCrashLoop(st, true, 4, 3, 60), "slow 3 at 70s resets window");

  pass("crash_loop_safe_mode");
}

void testHmacVectors() {
  const char* pin = "246810";
  const char* challenge = "00112233445566778899aabbccddeeff";
  const char* clientNonce = "ffeeddccbbaa99887766554433221100";
  const char* expectedProof =
      "d663edcaa9b3756f60e95a89c4ad34fe34e42e5efdece1bc211c3a35aee57d13";
  const char* expectedSessionKey =
      "0d70f8777f222547228a86e19543ff1c965d3a325a3282d14d55165fdd40f2e0";
  const char* method = "POST";
  const char* path = "/api/command";
  const uint64_t counter = 7;
  const char* body =
      "{\"commandId\":\"c1766500000000-ab12cd34\",\"action\":\"PING\",\"params\":{},\"ttlMs\":15000}";
  const char* expectedSig =
      "46a232bad7464cc9aebf1bb63173cb9f3f79a159aecdb049a1188c581696c090";

  char proofMsg[96];
  char sessionMsg[112];
  char signStr[256];
  EXPECT_TRUE(buildPairingProofMessage(challenge, clientNonce, proofMsg, sizeof(proofMsg)), "proof msg built");
  EXPECT_TRUE(buildSessionKeyMessage(challenge, clientNonce, sessionMsg, sizeof(sessionMsg)), "session msg built");
  EXPECT_TRUE(buildRequestSigningString(method, path, counter, body, signStr, sizeof(signStr)), "sign str built");

#ifdef _WIN32
  char proof[65], sessionKey[65], sig[65];
  EXPECT_TRUE(hostHmacSha256Hex(pin, proofMsg, proof), "hmac proof computed");
  EXPECT_TRUE(ctEqualHexLower(expectedProof, proof), "proof matches Python vector");
  EXPECT_TRUE(hostHmacSha256Hex(pin, sessionMsg, sessionKey), "hmac session computed");
  EXPECT_TRUE(ctEqualHexLower(expectedSessionKey, sessionKey), "sessionKey matches Python vector");
  EXPECT_TRUE(hostHmacSha256Hex(sessionKey, signStr, sig), "hmac sig computed");
  EXPECT_TRUE(ctEqualHexLower(expectedSig, sig), "request sig matches Python vector");
  EXPECT_TRUE(!ctEqualHexLower(expectedSig, "0000000000000000000000000000000000000000000000000000000000000000"),
              "ctEqual rejects wrong sig");
#endif

  pass("hmac_test_vectors");
}

void testCloudLinkPolicy() {
  // 401 vs 403 classification (token expired vs rules permission denied)
  EXPECT_EQ_INT(static_cast<int>(classifyHttpAuthError(403, "{\"error\":\"Permission denied\"}")),
                static_cast<int>(HttpAuthErrorKind::PERMISSION_DENIED), "403 is permission denied");
  EXPECT_EQ_INT(static_cast<int>(classifyHttpAuthError(401, "{\"error\":\"Permission denied\"}")),
                static_cast<int>(HttpAuthErrorKind::PERMISSION_DENIED), "401 permission denied kept separate");
  EXPECT_EQ_INT(static_cast<int>(classifyHttpAuthError(401, "{\"error\":\"Auth token is expired\"}")),
                static_cast<int>(HttpAuthErrorKind::TOKEN_EXPIRED), "401 expired classified");
  EXPECT_EQ_INT(static_cast<int>(classifyHttpAuthError(401, "{\"error\":\"Could not parse auth token.\"}")),
                static_cast<int>(HttpAuthErrorKind::TOKEN_EXPIRED), "401 parse error classified");
  EXPECT_EQ_INT(static_cast<int>(classifyHttpAuthError(401, "{\"error\":\"Invalid auth token\"}")),
                static_cast<int>(HttpAuthErrorKind::TOKEN_EXPIRED), "401 invalid token classified");
  EXPECT_EQ_INT(static_cast<int>(classifyHttpAuthError(401, "{\"error\":\"mystery\"}")),
                static_cast<int>(HttpAuthErrorKind::UNKNOWN_401), "401 unknown classified");
  EXPECT_EQ_INT(static_cast<int>(classifyHttpAuthError(401, "")),
                static_cast<int>(HttpAuthErrorKind::UNKNOWN_401), "401 empty body unknown");
  EXPECT_EQ_INT(static_cast<int>(classifyHttpAuthError(200, "null")),
                static_cast<int>(HttpAuthErrorKind::NONE), "200 is NONE");
  EXPECT_EQ_INT(static_cast<int>(classifyHttpAuthError(500, "err")),
                static_cast<int>(HttpAuthErrorKind::NONE), "500 is NONE");

  // URL path sanitization must never leak ?auth= or ?key=
  char path[128];
  extractUrlPathNoQuery(
      "https://smart-waste-to-wealth-default-rtdb.firebaseio.com/devices/w2w-esp32-01/commands.json?auth=SECRET_TOKEN_123",
      path, sizeof(path));
  EXPECT_STR_EQ(path, "/devices/w2w-esp32-01/commands.json", "auth query stripped");
  EXPECT_TRUE(strstr(path, "SECRET") == nullptr && strstr(path, "auth=") == nullptr,
              "no secret in sanitized path");
  extractUrlPathNoQuery(
      "https://identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=AIzaFakeKey#frag",
      path, sizeof(path));
  EXPECT_STR_EQ(path, "/v1/accounts:signInWithPassword", "api key query stripped");
  extractUrlPathNoQuery("https://example.com", path, sizeof(path));
  EXPECT_STR_EQ(path, "/", "empty path defaults to /");

  // Dead keep-alive socket retry eligibility
  EXPECT_TRUE(shouldRetryDeadKeepAlive("GET", true, -1), "GET reused retry");
  EXPECT_TRUE(shouldRetryDeadKeepAlive("PUT", true, -11), "PUT reused retry");
  EXPECT_TRUE(shouldRetryDeadKeepAlive("DELETE", true, -3), "DELETE reused retry");
  EXPECT_TRUE(!shouldRetryDeadKeepAlive("POST", true, -1), "POST never retried");
  EXPECT_TRUE(!shouldRetryDeadKeepAlive("GET", false, -1), "fresh socket not retried here");
  EXPECT_TRUE(!shouldRetryDeadKeepAlive("GET", true, 401), "HTTP response not dead socket");

  // Telemetry history cadence (first publish + every 5th)
  EXPECT_TRUE(!shouldWriteTelemetryHistory(0, 5), "seq 0 skip");
  EXPECT_TRUE(shouldWriteTelemetryHistory(1, 5), "seq 1 writes");
  EXPECT_TRUE(!shouldWriteTelemetryHistory(2, 5), "seq 2 skip");
  EXPECT_TRUE(!shouldWriteTelemetryHistory(4, 5), "seq 4 skip");
  EXPECT_TRUE(shouldWriteTelemetryHistory(5, 5), "seq 5 writes");
  EXPECT_TRUE(shouldWriteTelemetryHistory(10, 5), "seq 10 writes");

  // Backoff only after 3 consecutive failures, jittered & capped at 15s (< 30s failsafe)
  CloudRetryPolicy policy;
  EXPECT_TRUE(!policy.shouldShowBackoff(), "initial not backoff");
  EXPECT_TRUE(!policy.recordFailure(), "fail 1 does not show backoff");
  EXPECT_EQ_INT(policy.nextRetryDelayMs(0), 1000, "fail 1 min 1000ms");
  EXPECT_EQ_INT(policy.nextRetryDelayMs(1000), 1250, "fail 1 max 1250ms");

  EXPECT_TRUE(!policy.recordFailure(), "fail 2 does not show backoff");
  EXPECT_EQ_INT(policy.nextRetryDelayMs(0), 2000, "fail 2 min 2000ms");
  EXPECT_EQ_INT(policy.nextRetryDelayMs(1000), 2500, "fail 2 max 2500ms");

  EXPECT_TRUE(policy.recordFailure(), "fail 3 enters backoff");
  EXPECT_EQ_INT(policy.nextRetryDelayMs(0), 3000, "fail 3 min 3000ms");
  EXPECT_EQ_INT(policy.nextRetryDelayMs(1000), 3750, "fail 3 max 3750ms");

  policy.recordFailure();  // 4
  EXPECT_EQ_INT(policy.nextRetryDelayMs(0), 5000, "fail 4 min 5000ms");
  policy.recordFailure();  // 5
  EXPECT_EQ_INT(policy.nextRetryDelayMs(0), 8000, "fail 5 min 8000ms");
  for (int i = 0; i < 6; ++i) policy.recordFailure();
  EXPECT_EQ_INT(policy.nextRetryDelayMs(0), 12000, "capped min 12000ms");
  EXPECT_EQ_INT(policy.nextRetryDelayMs(1000), 15000, "capped max 15000ms");
  EXPECT_TRUE(policy.nextRetryDelayMs(1000) < 30000u, "strictly below 30s failsafe");

  policy.reset();
  EXPECT_TRUE(!policy.shouldShowBackoff() && policy.consecutiveFailures == 0,
              "reset clears backoff");

  pass("cloud_link_policy");
}

void testPendingLiveEstopRejectedAfterReboot() {
  // Exact timestamps/IDs from the two pending cloud EMERGENCY_STOP commands
  // observed in Phase 0 (2026-12-24 20:06 IST).
  const uint64_t cmd1CreatedAt = 1798122991471ULL;
  const uint64_t cmd2CreatedAt = 1798122994589ULL;
  const uint64_t rebootAt = 1798169000000ULL;

  auto cmd1 = makeCmd("c1798122990618-9bae8b2f", "cloud",
                      "MRyqlV9rSZUaNogfnKpp7pdQfDK2",
                      CommandAction::EMERGENCY_STOP, cmd1CreatedAt, 20000, 100);
  cmd1.priority = 10;
  copyStr(cmd1.reason, sizeof(cmd1.reason), "Operator emergency stop");

  auto cmd2 = makeCmd("c1798122993728-7b2c58f3", "cloud",
                      "MRyqlV9rSZUaNogfnKpp7pdQfDK2",
                      CommandAction::EMERGENCY_STOP, cmd2CreatedAt, 20000, 100);
  cmd2.priority = 10;
  copyStr(cmd2.reason, sizeof(cmd2.reason), "Operator emergency stop");

  auto verifyCase = [&](const TimeContext& tc, const char* label) {
    CommandCore core;
    HwCapabilities caps;
    core.reset("w2w-esp32-01", caps);
    ReportedState rep;
    SystemSettings set;
    DisplayState disp;
    SafetyLogic safety;
    safety.reset();

    auto r1 = core.process(cmd1, tc, rep, set, disp, safety, false, false);
    auto r2 = core.process(cmd2, tc, rep, set, disp, safety, false, false);
    EXPECT_EQ_INT(static_cast<int>(r1.ack.status),
                  static_cast<int>(CommandStatus::EXPIRED), label);
    EXPECT_EQ_INT(static_cast<int>(r2.ack.status),
                  static_cast<int>(CommandStatus::EXPIRED), label);
    EXPECT_TRUE(!r1.effects.emergencyStop && !r2.effects.emergencyStop, label);
    EXPECT_TRUE(!rep.emergency && !safety.isEmergencyLatched(), label);
  };

  verifyCase(makeTime(true, rebootAt, rebootAt + 5000, 5000),
             "ntp reboot rejects pending estops");
  verifyCase(makeTime(false, rebootAt, 0, 5000),
             "server-anchored unsynced reboot rejects pending estops");
  TimeContext unanchored;
  unanchored.nowMonoMs = 5000;
  unanchored.nowMonoMs64 = 5000;
  verifyCase(unanchored, "unanchored clock rejects pending estops");

  pass("pending_live_estops_rejected_after_reboot");
}

void testBuzzerTestCommandCore() {
  CommandCore core;
  HwCapabilities caps;
  core.reset("w2w-esp32-01", caps);
  ReportedState rep;
  rep.stage1On = false;
  rep.stage3On = true;
  rep.stage1Speed = 65;
  SystemSettings set;
  DisplayState disp;
  SafetyLogic safety;
  safety.reset();
  const uint64_t boot = 1766500000000ULL;

  // Viewer rejected
  auto viewerCmd = makeCmd("c1766500001000-00000010", "cloud", "uid-v",
                           CommandAction::TEST_BUZZER, boot + 1000, 15000, 1000);
  copyStr(viewerCmd.senderRole, sizeof(viewerCmd.senderRole), "viewer");
  viewerCmd.hasBuzzerTestPattern = true;
  viewerCmd.buzzerTestPattern = BuzzerTestPattern::GAS;
  auto rv = core.process(viewerCmd, makeTime(true, boot, boot + 1000, 1000),
                         rep, set, disp, safety, false, false);
  EXPECT_EQ_INT(static_cast<int>(rv.ack.error),
                static_cast<int>(CommandError::UNAUTHORIZED), "viewer blocked");

  // Missing pattern rejected
  auto badCmd = makeCmd("c1766500001000-00000011", "cloud", "uid-op",
                        CommandAction::TEST_BUZZER, boot + 1000, 15000, 1000);
  auto rb = core.process(badCmd, makeTime(true, boot, boot + 1000, 1000),
                         rep, set, disp, safety, false, false);
  EXPECT_EQ_INT(static_cast<int>(rb.ack.error),
                static_cast<int>(CommandError::INVALID_PARAMS), "missing pattern");

  // Operator GAS test succeeds without changing outputs, thresholds, or lease
  auto gasCmd = makeCmd("c1766500001000-00000012", "cloud", "uid-op",
                        CommandAction::TEST_BUZZER, boot + 1000, 15000, 1000);
  gasCmd.hasBuzzerTestPattern = true;
  gasCmd.buzzerTestPattern = BuzzerTestPattern::GAS;
  auto rg = core.process(gasCmd, makeTime(true, boot, boot + 1000, 1000),
                         rep, set, disp, safety, false, false);
  EXPECT_EQ_INT(static_cast<int>(rg.ack.status),
                static_cast<int>(CommandStatus::EXECUTED), "gas test executed");
  EXPECT_TRUE(rg.effects.testBuzzer &&
                  rg.effects.testBuzzerPattern == BuzzerTestPattern::GAS,
              "gas test effect set");
  EXPECT_TRUE(!rep.stage1On && rep.stage3On && rep.stage1Speed == 65 &&
                  !rep.emergency && !safety.isEmergencyLatched(),
              "test never mutates outputs/emergency");
  EXPECT_TRUE(!rg.effects.silenceBuzzer, "test does not alter mute state");

  // Real gas/temp alarms reject tests
  auto tGas = makeCmd("c1766500001000-00000013", "cloud", "uid-op",
                      CommandAction::TEST_BUZZER, boot + 1100, 15000, 1100);
  tGas.hasBuzzerTestPattern = true;
  tGas.buzzerTestPattern = BuzzerTestPattern::TEMP;
  auto rBlockedGas = core.process(tGas, makeTime(true, boot, boot + 1100, 1100),
                                  rep, set, disp, safety, true, false);
  EXPECT_EQ_INT(static_cast<int>(rBlockedGas.ack.error),
                static_cast<int>(CommandError::SAFETY_LOCK_GAS),
                "real gas alarm blocks test");

  auto tTemp = makeCmd("c1766500001000-00000014", "cloud", "uid-op",
                       CommandAction::TEST_BUZZER, boot + 1200, 15000, 1200);
  tTemp.hasBuzzerTestPattern = true;
  tTemp.buzzerTestPattern = BuzzerTestPattern::EMERGENCY;
  auto rBlockedTemp = core.process(tTemp, makeTime(true, boot, boot + 1200, 1200),
                                   rep, set, disp, safety, false, true);
  EXPECT_EQ_INT(static_cast<int>(rBlockedTemp.ack.error),
                static_cast<int>(CommandError::SAFETY_LOCK_TEMP),
                "real temp alarm blocks test");

  // STOP allowed even during real alarm
  auto stopCmd = makeCmd("c1766500001000-00000015", "cloud", "uid-op",
                         CommandAction::TEST_BUZZER, boot + 1300, 15000, 1300);
  stopCmd.hasBuzzerTestPattern = true;
  stopCmd.buzzerTestStop = true;
  stopCmd.buzzerTestPattern = BuzzerTestPattern::NONE;
  auto rStop = core.process(stopCmd, makeTime(true, boot, boot + 1300, 1300),
                            rep, set, disp, safety, true, false);
  EXPECT_EQ_INT(static_cast<int>(rStop.ack.status),
                static_cast<int>(CommandStatus::EXECUTED),
                "STOP allowed during real alarm");
  EXPECT_TRUE(rStop.effects.testBuzzer &&
                  rStop.effects.testBuzzerPattern == BuzzerTestPattern::NONE,
              "STOP clears test pattern");

  // Emergency latch rejects test
  safety.latchEmergency(EmergencyCause::REMOTE, "estop", "uid-op", boot + 1400);
  auto tEm = makeCmd("c1766500001000-00000016", "cloud", "uid-op",
                     CommandAction::TEST_BUZZER, boot + 1500, 15000, 1500);
  tEm.hasBuzzerTestPattern = true;
  tEm.buzzerTestPattern = BuzzerTestPattern::EMERGENCY;
  auto rBlockedEm = core.process(tEm, makeTime(true, boot, boot + 1500, 1500),
                                 rep, set, disp, safety, false, false);
  EXPECT_EQ_INT(static_cast<int>(rBlockedEm.ack.error),
                static_cast<int>(CommandError::EMERGENCY_LOCKED),
                "emergency latch blocks test");

  pass("buzzer_test_command_core");
}

void testSelfRunDiagnosticsCore() {
  // 1. All healthy inputs -> PASS
  DiagInputs ok;
  ok.seq = 1;
  ok.uptimeMs = 5000;
  ok.source = DiagSource::BOOT;
  ok.oledProbeOk = true;
  ok.oledDriver = OledDriver::SH1106;
  ok.oledAddress = 0x3C;
  ok.dhtOk = true;
  ok.dhtTempC = 29.5f;
  ok.dhtHumidity = 55.0f;
  ok.gasState = GasState::NORMAL;
  ok.gasRaw = 750;
  ok.gasSensorVoltage = 1.2f;
  ok.nvsOk = true;
  ok.hasWifi = true;
  ok.hasCloud = true;
  ok.isDefaultPin = false;
  ok.connectionMode = ConnectionMode::HYBRID;
  ok.wifiConnected = true;
  ok.rssi = -58;
  ok.ntpSynced = true;
  ok.cloudOnline = true;
  ok.cloudState = CloudState::ONLINE;
  ok.freeHeap = 140000;
  ok.resetReason = "POWERON";
  ok.waterEnabled = true;
  ok.waterLowerRaw = 1200;
  ok.waterLowerOffRaw = 0;
  ok.waterLowerPct = 44;
  ok.waterUpperRaw = 1000;
  ok.waterUpperOffRaw = 0;
  ok.waterUpperPct = 36;
  DiagReport rOk = evaluateDiagnostics(ok);
  EXPECT_EQ_INT(static_cast<int>(rOk.overall), static_cast<int>(DiagStatus::PASS),
                "healthy diag overall PASS");
  EXPECT_EQ_INT(static_cast<int>(rOk.waterLower.status), static_cast<int>(DiagStatus::PASS),
                "water lower PASS");
  EXPECT_EQ_INT(static_cast<int>(rOk.waterUpper.status), static_cast<int>(DiagStatus::PASS),
                "water upper PASS");
  EXPECT_EQ_INT(static_cast<int>(rOk.l298n.status), static_cast<int>(DiagStatus::PASS),
                "l298n PASS");
  EXPECT_EQ_INT(static_cast<int>(rOk.relays.status), static_cast<int>(DiagStatus::PASS),
                "relays PASS");

  // 2. Default PIN + weak Wi-Fi -> WARN
  DiagInputs warnIn = ok;
  warnIn.isDefaultPin = true;
  warnIn.rssi = -85;
  DiagReport rWarn = evaluateDiagnostics(warnIn);
  EXPECT_EQ_INT(static_cast<int>(rWarn.overall), static_cast<int>(DiagStatus::WARN),
                "warn diag rollup");
  EXPECT_EQ_INT(static_cast<int>(rWarn.nvs.status), static_cast<int>(DiagStatus::WARN),
                "default PIN warns");
  EXPECT_EQ_INT(static_cast<int>(rWarn.network.status), static_cast<int>(DiagStatus::WARN),
                "weak Wi-Fi warns");

  // 3. DHT fault or low heap -> FAIL
  DiagInputs failIn = ok;
  failIn.dhtOk = false;
  failIn.dhtFault = true;
  failIn.freeHeap = 20000;
  DiagReport rFail = evaluateDiagnostics(failIn);
  EXPECT_EQ_INT(static_cast<int>(rFail.overall), static_cast<int>(DiagStatus::FAIL),
                "fail diag rollup");
  EXPECT_EQ_INT(static_cast<int>(rFail.dht11.status), static_cast<int>(DiagStatus::FAIL),
                "dht fault fails");
  EXPECT_EQ_INT(static_cast<int>(rFail.memory.status), static_cast<int>(DiagStatus::FAIL),
                "low heap fails");

  // 4. RUN_DIAG command allowed even in SAFE_MODE; viewer rejected; no motor effects
  CommandCore core;
  HwCapabilities caps;
  core.reset("w2w-esp32-01", caps);
  ReportedState rep;
  SystemSettings set;
  DisplayState disp;
  SafetyLogic safety;
  safety.enterBootSafeMode(1766500000000ULL);
  const uint64_t boot = 1766500000000ULL;

  auto dCmd = makeCmd("c1766500001000-00000020", "cloud", "uid-op",
                      CommandAction::RUN_DIAG, boot + 1000, 15000, 1000);
  dCmd.hasChirpBuzzer = true;
  dCmd.chirpBuzzer = true;
  auto rCmd = core.process(dCmd, makeTime(true, boot, boot + 1000, 1000),
                           rep, set, disp, safety, false, false);
  EXPECT_EQ_INT(static_cast<int>(rCmd.ack.status),
                static_cast<int>(CommandStatus::EXECUTED),
                "RUN_DIAG allowed in SAFE_MODE");
  EXPECT_TRUE(rCmd.effects.runDiag && rCmd.effects.diagChirpBuzzer,
              "RUN_DIAG sets effects");
  EXPECT_TRUE(!rCmd.effects.setStage1 && !rCmd.effects.setStage3 &&
                  !rCmd.effects.setStage4 && !rCmd.effects.setStage5 &&
                  !rCmd.effects.startAllStaggered,
              "RUN_DIAG never actuates motors/relays");

  auto vCmd = makeCmd("c1766500001000-00000021", "cloud", "uid-view",
                      CommandAction::RUN_DIAG, boot + 1100, 15000, 1100);
  copyStr(vCmd.senderRole, sizeof(vCmd.senderRole), "viewer");
  auto rViewer = core.process(vCmd, makeTime(true, boot, boot + 1100, 1100),
                              rep, set, disp, safety, false, false);
  EXPECT_EQ_INT(static_cast<int>(rViewer.ack.error),
                static_cast<int>(CommandError::UNAUTHORIZED),
                "viewer cannot RUN_DIAG");

  pass("self_run_diagnostics_core");
}

void testDualTankWaterLevelCore() {
  DualTankWaterLogic wl;
  WaterLevelConfig cfg;
  wl.reset(cfg);
  // Boot defaults to MANUAL (never auto-starts)
  auto d0 = wl.update(2000, 200, false, false, 1000);
  EXPECT_TRUE(!wl.autoMode() && !d0.wantPumpOn, "MANUAL default never auto-starts");

  // Enable AUTO: starts when lower >= 35% and upper < 70%
  wl.setAutoMode(true);
  auto dStart = wl.update(2000, 200, false, false, 2000);
  EXPECT_TRUE(dStart.wantPumpOn && dStart.state == WaterLevelState::PUMPING,
              "AUTO starts pump when lower OK and upper has headroom");

  // Upper tank overflow fast cutoff (0.5s debounce)
  auto dPre = wl.update(2000, 2300, true, false, 3000);
  EXPECT_TRUE(!dPre.stopNow, "upper spike <500ms does not false-trip");
  auto dOver = wl.update(2000, 2300, true, false, 3550);
  EXPECT_TRUE(dOver.stopNow && dOver.state == WaterLevelState::DRAIN_WAIT,
              "upper >=80% for 500ms stops pump immediately");

  // Lower tank dry-run cutoff (1.5s debounce) even in MANUAL mode
  wl.reset(cfg);
  auto lPre = wl.update(200, 200, true, false, 1000);
  EXPECT_TRUE(!lPre.stopNow, "lower dip <1500ms does not false-trip");
  auto lCut = wl.update(200, 200, true, false, 2600);
  EXPECT_TRUE(lCut.stopNow, "lower <=25% for 1500ms stops pump even in MANUAL");

  // Safety lock overrides AUTO
  wl.reset(cfg);
  wl.setAutoMode(true);
  wl.update(2000, 200, false, false, 1000);
  auto dLock = wl.update(2000, 200, true, true, 2000);
  EXPECT_TRUE(dLock.stopNow && !dLock.wantPumpOn, "safety lock overrides AUTO");

  // Stuck upper high >120s raises overflow lock
  wl.reset(cfg);
  wl.setAutoMode(true);
  wl.update(2000, 200, false, false, 1000);
  wl.update(2000, 2400, true, false, 2000);
  wl.update(2000, 2400, true, false, 2600);  // -> DRAIN_WAIT
  auto dLockOver = wl.update(2000, 2400, false, false, 123000);
  EXPECT_TRUE(dLockOver.lockOverflow &&
                  dLockOver.state == WaterLevelState::LOCK_OVERFLOW,
              "stuck high upper triggers LOCK_OVERFLOW after 120s");

  pass("dual_tank_water_level_core");
}

}  // namespace

int main() {
  testCommandIdAndSchema();
  testExpiredAndPreBoot();
  testDuplicateRing();
  testEmergencyLatchAndReset();
  testAllOnPowerBudget();
  testControlLeaseConflict();
  testFailsafe();
  testGasAndTempHysteresisAndFaults();
  testTurbiditySimulation();
  testSettingsClampingAndDisplaySanitize();
  testCrashLoopSafeMode();
  testHmacVectors();
  testCloudLinkPolicy();
  testPendingLiveEstopRejectedAfterReboot();
  testBuzzerTestCommandCore();
  testSelfRunDiagnosticsCore();
  testDualTankWaterLevelCore();

  printf("\nHost tests summary: %d passed, %d failed\n", gPassed, gFailed);
  return gFailed == 0 ? 0 : 1;
}
