#include "protocol_logic.h"

#include <math.h>
#include <stdio.h>
#include <string.h>

namespace w2w {

namespace {

int32_t clampI32(int32_t v, int32_t lo, int32_t hi, bool& clamped) {
  if (v < lo) {
    clamped = true;
    return lo;
  }
  if (v > hi) {
    clamped = true;
    return hi;
  }
  return v;
}

float clampF(float v, float lo, float hi, bool& clamped) {
  if (isnan(v) || v < lo) {
    clamped = true;
    return lo;
  }
  if (v > hi) {
    clamped = true;
    return hi;
  }
  return v;
}

bool isDigit(char c) { return c >= '0' && c <= '9'; }
bool isLowerHex(char c) {
  return (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f');
}
bool isHexChar(char c) {
  return isLowerHex(c) || (c >= 'A' && c <= 'F');
}
char toLowerAscii(char c) {
  return (c >= 'A' && c <= 'Z') ? static_cast<char>(c - 'A' + 'a') : c;
}

uint32_t computeBootChecksum(const BootCrashState& s) {
  uint32_t h = s.magic ^ 0xA5A55A5Au;
  h = (h * 33u) ^ s.abnormalCount;
  h = (h * 33u) ^ s.accumulatedS;
  h = (h * 33u) ^ s.lastUptimeS;
  h = (h * 33u) ^ s.lastResetReason;
  return h;
}

constexpr uint32_t kBootMagic = 0x57325734u;  // "W2W4"

}  // namespace

void copyStr(char* dst, size_t dstSize, const char* src) {
  if (!dst || dstSize == 0) return;
  if (!src) {
    dst[0] = '\0';
    return;
  }
  size_t i = 0;
  while (i + 1 < dstSize && src[i] != '\0') {
    dst[i] = src[i];
    ++i;
  }
  dst[i] = '\0';
}

bool strEq(const char* a, const char* b) {
  if (!a || !b) return false;
  while (*a && *b) {
    if (*a++ != *b++) return false;
  }
  return *a == *b;
}

size_t sanitizePrintableAscii(const char* in, char* out, size_t outSize,
                              size_t maxLen) {
  if (!out || outSize == 0) return 0;
  if (!in) {
    out[0] = '\0';
    return 0;
  }
  const size_t limit = (maxLen < outSize - 1) ? maxLen : (outSize - 1);
  size_t o = 0;
  for (size_t i = 0; in[i] != '\0' && o < limit; ++i) {
    unsigned char c = static_cast<unsigned char>(in[i]);
    if (c >= 0x20 && c <= 0x7E) {
      out[o++] = static_cast<char>(c);
    }
  }
  out[o] = '\0';
  return o;
}

bool isValidCommandId(const char* id) {
  // Regex: ^c[0-9]{10,14}-[0-9a-f]{8}$
  if (!id || id[0] != 'c') return false;
  size_t pos = 1;
  size_t digits = 0;
  while (isDigit(id[pos])) {
    ++pos;
    ++digits;
  }
  if (digits < 10 || digits > 14) return false;
  if (id[pos] != '-') return false;
  ++pos;
  size_t hex = 0;
  while (isLowerHex(id[pos])) {
    ++pos;
    ++hex;
  }
  return hex == 8 && id[pos] == '\0';
}

bool isValidPinDigits(const char* pin) {
  if (!pin) return false;
  size_t len = strlen(pin);
  if (len < 6 || len > 8) return false;
  for (size_t i = 0; i < len; ++i) {
    if (!isDigit(pin[i])) return false;
  }
  return true;
}

bool isValidDeviceId(const char* id) {
  // Pattern: ^[a-z0-9-]{3,32}$
  if (!id) return false;
  size_t len = strlen(id);
  if (len < 3 || len > 32) return false;
  for (size_t i = 0; i < len; ++i) {
    char c = id[i];
    bool ok = (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '-';
    if (!ok) return false;
  }
  return true;
}

bool isValidHexString(const char* s, size_t exactLen) {
  if (!s) return false;
  size_t len = 0;
  while (s[len] != '\0') {
    if (!isHexChar(s[len])) return false;
    ++len;
  }
  return len == exactLen;
}

void bytesToHexLower(const uint8_t* bytes, size_t len, char* outHex) {
  static constexpr char kHex[] = "0123456789abcdef";
  for (size_t i = 0; i < len; ++i) {
    outHex[i * 2] = kHex[(bytes[i] >> 4) & 0x0F];
    outHex[i * 2 + 1] = kHex[bytes[i] & 0x0F];
  }
  outHex[len * 2] = '\0';
}

bool ctEqualStr(const char* a, const char* b) {
  if (!a || !b) return false;
  const size_t la = strlen(a);
  const size_t lb = strlen(b);
  uint8_t diff = static_cast<uint8_t>(la != lb);
  const size_t n = (la < lb) ? la : lb;
  for (size_t i = 0; i < n; ++i) {
    diff |= static_cast<uint8_t>(a[i] ^ b[i]);
  }
  return diff == 0;
}

bool ctEqualHexLower(const char* expectedLower, const char* providedHex) {
  if (!expectedLower || !providedHex) return false;
  const size_t la = strlen(expectedLower);
  const size_t lb = strlen(providedHex);
  uint8_t diff = static_cast<uint8_t>(la != lb);
  const size_t n = (la < lb) ? la : lb;
  for (size_t i = 0; i < n; ++i) {
    diff |= static_cast<uint8_t>(toLowerAscii(expectedLower[i]) ^
                                 toLowerAscii(providedHex[i]));
  }
  return diff == 0;
}

bool buildPairingProofMessage(const char* challenge, const char* clientNonce,
                              char* out, size_t outSize) {
  if (!challenge || !clientNonce || !out || outSize == 0) return false;
  int n = snprintf(out, outSize, "%s:%s", challenge, clientNonce);
  return n > 0 && static_cast<size_t>(n) < outSize;
}

bool buildSessionKeyMessage(const char* challenge, const char* clientNonce,
                            char* out, size_t outSize) {
  if (!challenge || !clientNonce || !out || outSize == 0) return false;
  int n = snprintf(out, outSize, "%s:%s:session", challenge, clientNonce);
  return n > 0 && static_cast<size_t>(n) < outSize;
}

bool buildRequestSigningString(const char* method, const char* path,
                               uint64_t counter, const char* body, char* out,
                               size_t outSize, size_t* outLen) {
  if (!method || !path || !out || outSize == 0) return false;
  const char* safeBody = body ? body : "";
  int n = snprintf(out, outSize, "%s\n%s\n%llu\n%s", method, path,
                   static_cast<unsigned long long>(counter), safeBody);
  if (n < 0 || static_cast<size_t>(n) >= outSize) return false;
  if (outLen) *outLen = static_cast<size_t>(n);
  return true;
}

// ---- Settings ----
void clampAllSettings(SystemSettings& s, bool hwPowerBudgetVerified) {
  bool dummy = false;
  s.gasThresholdRaw = clampI32(s.gasThresholdRaw, 200, 4000, dummy);
  s.gasHysteresisRaw = clampI32(s.gasHysteresisRaw, 20, 800, dummy);
  if (s.gasHysteresisRaw >= s.gasThresholdRaw - 50) {
    s.gasHysteresisRaw = s.gasThresholdRaw > 70 ? s.gasThresholdRaw - 50 : 20;
  }
  s.gasWarmupS = clampI32(s.gasWarmupS, 0, 600, dummy);
  s.tempThresholdC = clampF(s.tempThresholdC, 20.0f, 80.0f, dummy);
  s.tempHysteresisC = clampF(s.tempHysteresisC, 0.5f, 10.0f, dummy);
  if (s.tempHysteresisC >= s.tempThresholdC - 1.0f) {
    s.tempHysteresisC = 1.0f;
  }
  s.telemetryIntervalMs = clampI32(s.telemetryIntervalMs, 2000, 30000, dummy);
  s.commandPollMs = clampI32(s.commandPollMs, 1000, 10000, dummy);
  if (s.failsafeTimeoutS != 0) {
    s.failsafeTimeoutS = clampI32(s.failsafeTimeoutS, 10, 600, dummy);
  }
  s.motorMaxRunS = clampI32(s.motorMaxRunS, 10, 3600, dummy);
  s.controlLeaseS = clampI32(s.controlLeaseS, 0, 60, dummy);
  if (!hwPowerBudgetVerified) {
    s.allowSimultaneousMotors = false;
  }
}

SettingsApplyResult applySettingsPatch(SystemSettings& s,
                                       const SettingsPatch& p,
                                       bool hwPowerBudgetVerified,
                                       bool isAdmin) {
  SettingsApplyResult res;
  SystemSettings next = s;
  bool clamped = false;

  if (p.hasGasThresholdRaw) {
    next.gasThresholdRaw = clampI32(p.gasThresholdRaw, 200, 4000, clamped);
    res.changed = true;
  }
  if (p.hasGasHysteresisRaw) {
    next.gasHysteresisRaw = clampI32(p.gasHysteresisRaw, 20, 800, clamped);
    res.changed = true;
  }
  if (p.hasGasWarmupS) {
    next.gasWarmupS = clampI32(p.gasWarmupS, 0, 600, clamped);
    res.changed = true;
  }
  if (p.hasTempThresholdC) {
    next.tempThresholdC = clampF(p.tempThresholdC, 20.0f, 80.0f, clamped);
    res.changed = true;
  }
  if (p.hasTempHysteresisC) {
    next.tempHysteresisC = clampF(p.tempHysteresisC, 0.5f, 10.0f, clamped);
    res.changed = true;
  }
  if (p.hasTelemetryIntervalMs) {
    next.telemetryIntervalMs =
        clampI32(p.telemetryIntervalMs, 2000, 30000, clamped);
    res.changed = true;
  }
  if (p.hasCommandPollMs) {
    next.commandPollMs = clampI32(p.commandPollMs, 1000, 10000, clamped);
    res.changed = true;
  }
  if (p.hasFailsafeTimeoutS) {
    if (p.failsafeTimeoutS == 0) {
      if (!isAdmin) {
        res.unauthorizedRejected = true;
        copyStr(res.summary, sizeof(res.summary),
                "failsafeTimeoutS=0 requires admin role");
        return res;
      }
      next.failsafeTimeoutS = 0;
    } else {
      next.failsafeTimeoutS = clampI32(p.failsafeTimeoutS, 10, 600, clamped);
    }
    res.changed = true;
  }
  if (p.hasFailsafeAction) {
    next.failsafeAction = p.failsafeAction;
    res.changed = true;
  }
  if (p.hasMotorMaxRunS) {
    next.motorMaxRunS = clampI32(p.motorMaxRunS, 10, 3600, clamped);
    res.changed = true;
  }
  if (p.hasAutoShutdownOnGas) {
    next.autoShutdownOnGas = p.autoShutdownOnGas;
    res.changed = true;
  }
  if (p.hasAutoShutdownOnTemp) {
    next.autoShutdownOnTemp = p.autoShutdownOnTemp;
    res.changed = true;
  }
  if (p.hasConnectionMode) {
    next.connectionMode = p.connectionMode;
    res.changed = true;
  }
  if (p.hasControlLeaseS) {
    next.controlLeaseS = clampI32(p.controlLeaseS, 0, 60, clamped);
    res.changed = true;
  }
  if (p.hasAllowSimultaneousMotors) {
    if (p.allowSimultaneousMotors && !hwPowerBudgetVerified) {
      res.powerBudgetRejected = true;
      next.allowSimultaneousMotors = false;
      copyStr(res.summary, sizeof(res.summary),
              "allowSimultaneousMotors blocked: HW_POWER_BUDGET_VERIFIED=0");
      return res;
    }
    next.allowSimultaneousMotors = p.allowSimultaneousMotors;
    res.changed = true;
  }

  // Ensure hysteresis stays strictly below threshold
  if (next.gasHysteresisRaw >= next.gasThresholdRaw - 50) {
    next.gasHysteresisRaw =
        next.gasThresholdRaw > 70 ? next.gasThresholdRaw - 50 : 20;
    clamped = true;
  }
  if (next.tempHysteresisC >= next.tempThresholdC - 1.0f) {
    next.tempHysteresisC = 1.0f;
    clamped = true;
  }

  s = next;
  res.anyClamped = clamped;
  if (res.changed) {
    copyStr(res.summary, sizeof(res.summary),
            clamped ? "settings applied (clamped)" : "settings applied");
  }
  return res;
}

// ---- ControlLeaseTracker ----
void ControlLeaseTracker::clear() { state_ = ControlLeaseState{}; }

void ControlLeaseTracker::expireIfNeeded(uint32_t nowMonoMs) {
  if (!state_.active) return;
  if (static_cast<int32_t>(nowMonoMs - state_.expiresMonoMs) >= 0) {
    clear();
  }
}

bool ControlLeaseTracker::isConflict(LeaseSource reqSource, const char* holder,
                                     uint32_t nowMonoMs, int32_t leaseS) const {
  if (leaseS <= 0 || !state_.active) return false;
  if (static_cast<int32_t>(nowMonoMs - state_.expiresMonoMs) >= 0) return false;
  if (state_.source == LeaseSource::NONE) return false;
  if (state_.source != reqSource) return true;
  (void)holder;  // Same source (cloud/local) may continue controlling.
  return false;
}

void ControlLeaseTracker::touch(LeaseSource src, const char* holder,
                                uint32_t nowMonoMs, uint64_t nowEpochMs,
                                int32_t leaseS) {
  if (leaseS <= 0 || src == LeaseSource::NONE) {
    clear();
    return;
  }
  state_.active = true;
  state_.source = src;
  copyStr(state_.holder, sizeof(state_.holder), holder ? holder : "");
  const uint32_t leaseMs = static_cast<uint32_t>(leaseS) * 1000u;
  state_.expiresMonoMs = nowMonoMs + leaseMs;
  state_.untilMs = nowEpochMs > 0 ? nowEpochMs + leaseMs : 0;
}

// ---- GasLogic ----
void GasLogic::reset(uint32_t bootMonoMs, const GasConfig& cfg) {
  cfg_ = cfg;
  if (cfg_.windowSize == 0 || cfg_.windowSize > 16) cfg_.windowSize = 8;
  reading_ = GasReading{};
  reading_.state = GasState::WARMUP;
  memset(window_, 0, sizeof(window_));
  winCount_ = 0;
  winHead_ = 0;
  bootMonoMs_ = bootMonoMs;
  alarmLatched_ = false;
  faultCandidate_ = false;
  faultStartMonoMs_ = 0;
}

void GasLogic::ingest(uint16_t rawAdc, uint32_t pinMilliVolts,
                      uint32_t nowMonoMs, const SystemSettings& settings) {
  const uint16_t clampedRaw = rawAdc > 4095u ? 4095u : rawAdc;

  // Stuck-rail / disconnected check (> faultPersistMs at <= stuckLow or >= stuckHigh)
  const bool railStuck =
      (clampedRaw <= cfg_.stuckLowRaw || clampedRaw >= cfg_.stuckHighRaw);
  bool faultActive = false;
  if (railStuck) {
    if (!faultCandidate_) {
      faultCandidate_ = true;
      faultStartMonoMs_ = nowMonoMs;
    } else if (static_cast<uint32_t>(nowMonoMs - faultStartMonoMs_) >=
               cfg_.faultPersistMs) {
      faultActive = true;
    }
  } else {
    faultCandidate_ = false;
    faultStartMonoMs_ = 0;
  }

  // Moving average update
  window_[winHead_] = clampedRaw;
  winHead_ = static_cast<uint8_t>((winHead_ + 1) % cfg_.windowSize);
  if (winCount_ < cfg_.windowSize) ++winCount_;
  uint32_t sum = 0;
  for (uint8_t i = 0; i < winCount_; ++i) sum += window_[i];
  const uint16_t avgRaw =
      winCount_ > 0 ? static_cast<uint16_t>((sum + winCount_ / 2) / winCount_)
                    : clampedRaw;

  const float pinV = static_cast<float>(pinMilliVolts) / 1000.0f;
  reading_.raw = avgRaw;
  reading_.voltage = pinV;
  reading_.sensorVoltage = pinV * cfg_.dividerRatio;
  reading_.pct = (static_cast<float>(avgRaw) / 4095.0f) * 100.0f;
  reading_.threshold = settings.gasThresholdRaw;

  const uint32_t warmupMs =
      static_cast<uint32_t>(settings.gasWarmupS) * 1000u;
  const uint32_t elapsed = static_cast<uint32_t>(nowMonoMs - bootMonoMs_);
  if (elapsed < warmupMs) {
    reading_.warmupLeftS = (warmupMs - elapsed + 999u) / 1000u;
  } else {
    reading_.warmupLeftS = 0;
  }

  if (faultActive) {
    alarmLatched_ = false;
    reading_.state = GasState::FAULT;
    return;
  }

  if (reading_.warmupLeftS > 0) {
    alarmLatched_ = false;
    reading_.state = GasState::WARMUP;
    return;
  }

  const int32_t clearLevel =
      settings.gasThresholdRaw - settings.gasHysteresisRaw;
  if (!alarmLatched_) {
    if (static_cast<int32_t>(avgRaw) >= settings.gasThresholdRaw) {
      alarmLatched_ = true;
    }
  } else {
    if (static_cast<int32_t>(avgRaw) <= clearLevel) {
      alarmLatched_ = false;
    }
  }
  reading_.state = alarmLatched_ ? GasState::ALARM : GasState::NORMAL;
}

// ---- DhtLogic ----
void DhtLogic::reset(uint32_t nowMonoMs) {
  reading_ = DhtReading{};
  reading_.state = DhtState::NORMAL;
  reading_.ok = false;
  lastOkMonoMs_ = nowMonoMs;
  hasEverReadOk_ = false;
  consecutiveFailures_ = 0;
  alarmLatched_ = false;
}

void DhtLogic::ingest(bool readOk, float tempC, float humidity,
                      uint32_t nowMonoMs, const SystemSettings& settings,
                      uint8_t faultThreshold) {
  reading_.tempThresholdC = settings.tempThresholdC;
  const bool valid =
      readOk && !isnan(tempC) && !isnan(humidity) && tempC > -40.0f &&
      tempC < 120.0f && humidity >= 0.0f && humidity <= 100.0f;

  if (!valid) {
    if (consecutiveFailures_ < 255) ++consecutiveFailures_;
    reading_.ok = false;
    reading_.ageMs = hasEverReadOk_
                         ? static_cast<uint32_t>(nowMonoMs - lastOkMonoMs_)
                         : 0;
    if (consecutiveFailures_ >= faultThreshold) {
      alarmLatched_ = false;
      reading_.state = DhtState::FAULT;
    }
    return;
  }

  consecutiveFailures_ = 0;
  hasEverReadOk_ = true;
  lastOkMonoMs_ = nowMonoMs;
  reading_.tempC = tempC;
  reading_.humidity = humidity;
  reading_.ok = true;
  reading_.ageMs = 0;

  const float clearTemp = settings.tempThresholdC - settings.tempHysteresisC;
  if (!alarmLatched_) {
    if (tempC >= settings.tempThresholdC) {
      alarmLatched_ = true;
    }
  } else {
    if (tempC <= clearTemp) {
      alarmLatched_ = false;
    }
  }
  reading_.state = alarmLatched_ ? DhtState::ALARM : DhtState::NORMAL;
}

void DhtLogic::updateAge(uint32_t nowMonoMs) {
  if (hasEverReadOk_) {
    reading_.ageMs = static_cast<uint32_t>(nowMonoMs - lastOkMonoMs_);
  }
}

// ---- TurbidityCore ----
void TurbidityCore::reset(uint32_t nowMonoMs, float minNtu, float maxNtu) {
  minNtu_ = minNtu;
  maxNtu_ = maxNtu;
  baseNtu_ = maxNtu;
  lastUpdateMonoMs_ = nowMonoMs;
  rngState_ = 0x13572468u;
  reading_.ntu = maxNtu;
  reading_.simulated = true;
  copyStr(reading_.source, sizeof(reading_.source), "SIMULATION");
}

float TurbidityCore::nextNoise() {
  // Deterministic lightweight xorshift32 for reproducible simulation/tests.
  uint32_t x = rngState_;
  x ^= x << 13;
  x ^= x >> 17;
  x ^= x << 5;
  rngState_ = x;
  const int32_t signedVal = static_cast<int32_t>(x % 1001u) - 500;
  return static_cast<float>(signedVal) / 1000.0f;  // [-0.5, +0.5]
}

void TurbidityCore::update(bool pumpOn, uint32_t nowMonoMs,
                           uint32_t updateIntervalMs) {
  const uint32_t dtMs = static_cast<uint32_t>(nowMonoMs - lastUpdateMonoMs_);
  if (dtMs < updateIntervalMs) return;
  lastUpdateMonoMs_ = nowMonoMs;

  const float dtS = static_cast<float>(dtMs) / 1000.0f;
  // Exponential approach: pump ON clears toward ~5 NTU (tau ~12 s),
  // pump OFF drifts back toward ~80 NTU (tau ~35 s).
  const float target = pumpOn ? minNtu_ : maxNtu_;
  const float tauS = pumpOn ? 12.0f : 35.0f;
  const float alpha = 1.0f - expf(-dtS / tauS);
  baseNtu_ += (target - baseNtu_) * alpha;

  float noisy = baseNtu_ + nextNoise() * 1.2f;
  if (noisy < minNtu_) noisy = minNtu_;
  if (noisy > maxNtu_) noisy = maxNtu_;
  reading_.ntu = noisy;
  reading_.simulated = true;
  copyStr(reading_.source, sizeof(reading_.source), "SIMULATION");
}

// ---- SafetyLogic ----
void SafetyLogic::reset() {
  emergency_ = EmergencyState{};
  safeMode_ = false;
  lastGasAlarm_ = false;
  lastTempAlarm_ = false;
  failsafeActive_ = false;
  lastFailsafeActive_ = false;
  lastCommMonoMs_ = 0;
  commSeenOnce_ = false;
}

void SafetyLogic::enterBootSafeMode(uint64_t nowEpochMs) {
  safeMode_ = true;
  latchEmergency(EmergencyCause::BOOT_SAFE_MODE,
                 "Crash-loop detected (>=3 abnormal resets in 60s)", "device",
                 nowEpochMs);
}

void SafetyLogic::markCloudActivity(uint32_t nowMonoMs) {
  lastCommMonoMs_ = nowMonoMs;
  commSeenOnce_ = true;
  failsafeActive_ = false;
}

void SafetyLogic::markLocalActivity(uint32_t nowMonoMs) {
  lastCommMonoMs_ = nowMonoMs;
  commSeenOnce_ = true;
  failsafeActive_ = false;
}

void SafetyLogic::latchEmergency(EmergencyCause cause, const char* reason,
                                 const char* by, uint64_t nowEpochMs) {
  emergency_.latched = true;
  emergency_.cause = cause;
  copyStr(emergency_.reason, sizeof(emergency_.reason),
          reason ? reason : "Emergency stop");
  copyStr(emergency_.by, sizeof(emergency_.by), by ? by : "device");
  emergency_.since = nowEpochMs;
}

CommandError SafetyLogic::resetEmergency(const char* confirm,
                                         bool gasAlarmActive,
                                         bool tempAlarmActive, const char* by,
                                         uint64_t nowEpochMs) {
  if (safeMode_) return CommandError::SAFE_MODE;
  if (!strEq(confirm, "RESET-EMERGENCY")) return CommandError::BAD_CONFIRMATION;
  if (gasAlarmActive) return CommandError::SAFETY_LOCK_GAS;
  if (tempAlarmActive) return CommandError::SAFETY_LOCK_TEMP;

  emergency_.latched = false;
  emergency_.cause = EmergencyCause::NONE;
  emergency_.reason[0] = '\0';
  copyStr(emergency_.resetBy, sizeof(emergency_.resetBy), by ? by : "operator");
  emergency_.resetAt = nowEpochMs;
  failsafeActive_ = false;
  return CommandError::NONE;
}

SafetyLock SafetyLogic::currentLock(bool gasAlarmActive,
                                    bool tempAlarmActive) const {
  if (safeMode_) return SafetyLock::SAFE_MODE;
  if (gasAlarmActive && emergency_.latched &&
      emergency_.cause == EmergencyCause::GAS) {
    return SafetyLock::GAS;
  }
  if (tempAlarmActive && emergency_.latched &&
      emergency_.cause == EmergencyCause::TEMP) {
    return SafetyLock::TEMP;
  }
  if (gasAlarmActive) return SafetyLock::GAS;
  if (tempAlarmActive) return SafetyLock::TEMP;
  if (emergency_.latched) return SafetyLock::EMERGENCY;
  return SafetyLock::NONE;
}

SafetyEvents SafetyLogic::evaluate(bool gasAlarm, bool tempAlarm, bool gasFault,
                                   bool dhtFault, uint32_t nowMonoMs,
                                   uint64_t nowEpochMs,
                                   const SystemSettings& settings) {
  (void)gasFault;
  (void)dhtFault;
  SafetyEvents ev;

  if (gasAlarm != lastGasAlarm_) {
    ev.gasAlarmChanged = true;
    lastGasAlarm_ = gasAlarm;
  }
  if (tempAlarm != lastTempAlarm_) {
    ev.tempAlarmChanged = true;
    lastTempAlarm_ = tempAlarm;
  }

  if (gasAlarm && settings.autoShutdownOnGas) {
    ev.triggerShutdownAll = true;
    if (!emergency_.latched || emergency_.cause != EmergencyCause::GAS) {
      latchEmergency(EmergencyCause::GAS, "MQ-2 gas alarm threshold exceeded",
                     "device", nowEpochMs);
      ev.newlyLatchedEmergency = true;
      ev.newCause = EmergencyCause::GAS;
      copyStr(ev.reason, sizeof(ev.reason), emergency_.reason);
    }
  }

  if (tempAlarm && settings.autoShutdownOnTemp) {
    ev.triggerShutdownAll = true;
    if (!emergency_.latched) {
      latchEmergency(EmergencyCause::TEMP, "DHT11 temperature limit exceeded",
                     "device", nowEpochMs);
      ev.newlyLatchedEmergency = true;
      ev.newCause = EmergencyCause::TEMP;
      copyStr(ev.reason, sizeof(ev.reason), emergency_.reason);
    }
  }

  // Communication-loss failsafe (DATABASE_SCHEMA.md §3.6)
  // Triggers once per loss window; recovery clears failsafeActive_ ONLY and
  // NEVER restarts outputs.
  if (!safeMode_ && settings.failsafeTimeoutS > 0 && commSeenOnce_ &&
      !failsafeActive_) {
    const uint32_t timeoutMs =
        static_cast<uint32_t>(settings.failsafeTimeoutS) * 1000u;
    const int32_t elapsedSigned =
        static_cast<int32_t>(nowMonoMs - lastCommMonoMs_);
    if (elapsedSigned >= 0 &&
        static_cast<uint32_t>(elapsedSigned) >= timeoutMs) {
      failsafeActive_ = true;
      ev.failsafeTriggered = true;
      if (settings.failsafeAction == FailsafeAction::MOTORS_OFF) {
        ev.triggerShutdownMotors = true;
      } else {
        ev.triggerShutdownAll = true;
      }
    }
  }

  if (lastFailsafeActive_ && !failsafeActive_) {
    ev.failsafeCleared = true;
  }
  lastFailsafeActive_ = failsafeActive_;

  return ev;
}

// ---- CommandCore ----
void CommandCore::reset(const char* deviceId, const HwCapabilities& caps) {
  setDeviceId(deviceId);
  caps_ = caps;
  dupRing_.clear();
  lease_.clear();
}

void CommandCore::setDeviceId(const char* deviceId) {
  copyStr(deviceId_, sizeof(deviceId_),
          deviceId && deviceId[0] ? deviceId : "w2w-esp32-01");
}

bool CommandCore::stageEnabled(int32_t stage) const {
  switch (stage) {
    case 1: return caps_.stage1Verified;
    case 3: return caps_.stage3Verified;
    case 4: return caps_.stage4Verified;
    case 5: return caps_.stage5Verified;
    default: return false;
  }
}

bool CommandCore::simultaneousAllowed(const SystemSettings& settings) const {
  return caps_.powerBudgetVerified && settings.allowSimultaneousMotors;
}

CommandExecResult CommandCore::process(const CommandInput& cmd,
                                       const TimeContext& timeCtx,
                                       ReportedState& reported,
                                       SystemSettings& settings,
                                       DisplayState& display,
                                       SafetyLogic& safety,
                                       bool gasAlarmActive,
                                       bool tempAlarmActive) {
  CommandExecResult out;
  CommandAck& ack = out.ack;
  CommandEffects& fx = out.effects;

  copyStr(ack.commandId, sizeof(ack.commandId), cmd.commandId);
  copyStr(ack.action, sizeof(ack.action),
          cmd.rawAction[0] ? cmd.rawAction : toString(cmd.action));
  copyStr(ack.source, sizeof(ack.source), cmd.source);
  copyStr(ack.sender, sizeof(ack.sender), cmd.sender);
  ack.receivedAt = cmd.receivedEpochMs > 0 ? cmd.receivedEpochMs : timeCtx.nowEpochMs;
  ack.executedAt = timeCtx.nowEpochMs;
  ack.revision = reported.revision;
  ack.mirrorToCloud = cmd.fromLocal;

  auto reject = [&](CommandStatus st, CommandError err, const char* msg) {
    ack.status = st;
    ack.error = err;
    copyStr(ack.result, sizeof(ack.result), msg);
    ack.revision = reported.revision;
    ack.executedAt = timeCtx.nowEpochMs;
    return out;
  };

  lease_.expireIfNeeded(timeCtx.nowMonoMs);

  // 1. Schema validation
  const bool validSrc =
      strEq(cmd.source, "cloud") || strEq(cmd.source, "local");
  if (!cmd.schemaValid || !isValidCommandId(cmd.commandId) ||
      cmd.action == CommandAction::INVALID || !validSrc || !cmd.sender[0] ||
      cmd.ttlMs < 3000u || cmd.ttlMs > 60000u) {
    return reject(CommandStatus::REJECTED, CommandError::INVALID_COMMAND,
                  "invalid command schema");
  }
  if (!cmd.fromLocal && cmd.createdAt == 0) {
    return reject(CommandStatus::REJECTED, CommandError::INVALID_COMMAND,
                  "missing createdAt timestamp");
  }

  // 2. deviceId match
  if (!strEq(cmd.deviceId, deviceId_)) {
    return reject(CommandStatus::REJECTED, CommandError::INVALID_COMMAND,
                  "deviceId mismatch");
  }

  // 3. Duplicate ring (64 IDs)
  if (dupRing_.contains(cmd.commandId)) {
    return reject(CommandStatus::DUPLICATE, CommandError::DUPLICATE,
                  "duplicate commandId");
  }

  // 4. Pre-boot discard & expiry (DATABASE_SCHEMA.md §3.2)
  if (!cmd.fromLocal) {
    const uint64_t bootRef =
        timeCtx.ntpSynced ? timeCtx.bootEpochMs : timeCtx.bootServerEpochMs;
    if (bootRef == 0) {
      // No time anchor at all yet; refuse cloud commands rather than executing stale ones.
      return reject(CommandStatus::EXPIRED, CommandError::EXPIRED,
                    "device clock not anchored yet");
    }
    if (cmd.createdAt < bootRef) {
      return reject(CommandStatus::EXPIRED, CommandError::EXPIRED,
                    "discarded pre-boot command");
    }
    if (timeCtx.nowEpochMs > 0 &&
        cmd.createdAt + static_cast<uint64_t>(cmd.ttlMs) < timeCtx.nowEpochMs) {
      return reject(CommandStatus::EXPIRED, CommandError::EXPIRED,
                    "command expired");
    }
  }
  if (timeCtx.nowMonoMs64 > cmd.firstSeenMonoMs &&
      (timeCtx.nowMonoMs64 - cmd.firstSeenMonoMs) >
          static_cast<uint64_t>(cmd.ttlMs)) {
    return reject(CommandStatus::EXPIRED, CommandError::EXPIRED,
                  "command ttl elapsed since receipt");
  }

  // Record commandId now that schema/device/dup/expiry passed.
  dupRing_.insert(cmd.commandId);

  const LeaseSource reqLeaseSrc =
      cmd.fromLocal ? LeaseSource::LOCAL : LeaseSource::CLOUD;

  // Actions exempt from lease & safety locks:
  if (cmd.action == CommandAction::PING) {
    ack.status = CommandStatus::EXECUTED;
    ack.error = CommandError::NONE;
    copyStr(ack.result, sizeof(ack.result), "OK");
    return out;
  }

  if (cmd.action == CommandAction::EMERGENCY_STOP) {
    fx.cancelStagger = true;
    fx.allOff = true;
    fx.emergencyStop = true;
    fx.emergencyCause =
        cmd.fromLocal ? EmergencyCause::LOCAL : EmergencyCause::REMOTE;
    char cleanReason[84] = "";
    sanitizePrintableAscii(cmd.reason, cleanReason, sizeof(cleanReason), 80);
    copyStr(fx.emergencyReason, sizeof(fx.emergencyReason),
            cleanReason[0] ? cleanReason : "Manual emergency stop");
    safety.latchEmergency(fx.emergencyCause, fx.emergencyReason, cmd.sender,
                          timeCtx.nowEpochMs);
    reported.stage1On = false;
    reported.stage1RampPct = 0;
    reported.stage3On = false;
    reported.stage4On = false;
    reported.stage4RampPct = 0;
    reported.stage5On = false;
    reported.emergency = true;
    reported.safetyLock = safety.currentLock(gasAlarmActive, tempAlarmActive);
    reported.revision++;
    fx.stateChanged = true;

    ack.status = CommandStatus::EXECUTED;
    ack.error = CommandError::NONE;
    copyStr(ack.result, sizeof(ack.result), "EMERGENCY_STOP latched");
    ack.revision = reported.revision;
    return out;
  }

  if (cmd.action == CommandAction::ALL_OFF) {
    fx.cancelStagger = true;
    fx.allOff = true;
    reported.stage1On = false;
    reported.stage1RampPct = 0;
    reported.stage3On = false;
    reported.stage4On = false;
    reported.stage4RampPct = 0;
    reported.stage5On = false;
    reported.revision++;
    fx.stateChanged = true;

    ack.status = CommandStatus::EXECUTED;
    ack.error = CommandError::NONE;
    copyStr(ack.result, sizeof(ack.result), "all outputs OFF");
    ack.revision = reported.revision;
    return out;
  }

  if (cmd.action == CommandAction::SILENCE_BUZZER) {
    if (!cmd.hasDurationS ||
        (cmd.durationS != 0 && (cmd.durationS < 10 || cmd.durationS > 300))) {
      return reject(CommandStatus::REJECTED, CommandError::INVALID_PARAMS,
                    "durationS must be 0 (unmute) or 10..300");
    }
    fx.silenceBuzzer = true;
    fx.silenceDurationS = static_cast<uint32_t>(cmd.durationS);
    ack.status = CommandStatus::EXECUTED;
    ack.error = CommandError::NONE;
    if (cmd.durationS == 0) {
      copyStr(ack.result, sizeof(ack.result), "buzzer enabled (unmuted)");
    } else {
      snprintf(ack.result, sizeof(ack.result), "buzzer silenced for %lds",
               static_cast<long>(cmd.durationS));
    }
    return out;
  }

  if (cmd.action == CommandAction::TEST_BUZZER) {
    if (!cmd.hasBuzzerTestPattern) {
      return reject(CommandStatus::REJECTED, CommandError::INVALID_PARAMS,
                    "pattern must be GAS, TEMP, EMERGENCY, or STOP");
    }
    const bool authorized = cmd.fromLocal || strEq(cmd.senderRole, "admin") ||
                            strEq(cmd.senderRole, "operator");
    if (!authorized) {
      return reject(CommandStatus::REJECTED, CommandError::UNAUTHORIZED,
                    "admin or operator role required for buzzer test");
    }
    if (cmd.buzzerTestStop) {
      fx.testBuzzer = true;
      fx.testBuzzerPattern = BuzzerTestPattern::NONE;
      reported.buzzerTestPattern = BuzzerTestPattern::NONE;
      ack.status = CommandStatus::EXECUTED;
      ack.error = CommandError::NONE;
      copyStr(ack.result, sizeof(ack.result), "buzzer test stopped");
      return out;
    }
    if (safety.isSafeMode()) {
      return reject(CommandStatus::REJECTED, CommandError::SAFE_MODE,
                    "buzzer test blocked: SAFE_MODE active");
    }
    if (gasAlarmActive) {
      return reject(CommandStatus::REJECTED, CommandError::SAFETY_LOCK_GAS,
                    "buzzer test blocked: real gas alarm active");
    }
    if (tempAlarmActive) {
      return reject(CommandStatus::REJECTED, CommandError::SAFETY_LOCK_TEMP,
                    "buzzer test blocked: real temperature alarm active");
    }
    if (safety.isEmergencyLatched()) {
      return reject(CommandStatus::REJECTED, CommandError::EMERGENCY_LOCKED,
                    "buzzer test blocked: emergency stop latched");
    }
    fx.testBuzzer = true;
    fx.testBuzzerPattern = cmd.buzzerTestPattern;
    reported.buzzerTestPattern = cmd.buzzerTestPattern;
    ack.status = CommandStatus::EXECUTED;
    ack.error = CommandError::NONE;
    snprintf(ack.result, sizeof(ack.result), "buzzer test %s (5s)",
             toString(cmd.buzzerTestPattern));
    return out;
  }

  if (cmd.action == CommandAction::RUN_DIAG) {
    const bool authorized = cmd.fromLocal || strEq(cmd.senderRole, "admin") ||
                            strEq(cmd.senderRole, "operator");
    if (!authorized) {
      return reject(CommandStatus::REJECTED, CommandError::UNAUTHORIZED,
                    "admin or operator role required for diagnostics");
    }
    fx.runDiag = true;
    fx.diagChirpBuzzer = cmd.hasChirpBuzzer && cmd.chirpBuzzer;
    ack.status = CommandStatus::EXECUTED;
    ack.error = CommandError::NONE;
    copyStr(ack.result, sizeof(ack.result),
            fx.diagChirpBuzzer ? "diagnostics started (50ms chirp requested)"
                               : "diagnostics started (no motor/relay action)");
    return out;
  }

  if (cmd.action == CommandAction::EMERGENCY_RESET) {
    CommandError err = safety.resetEmergency(
        cmd.confirm, gasAlarmActive, tempAlarmActive, cmd.sender,
        timeCtx.nowEpochMs);
    if (err != CommandError::NONE) {
      const char* msg = "emergency reset refused";
      if (err == CommandError::SAFE_MODE) msg = "device in SAFE_MODE; reboot required";
      else if (err == CommandError::BAD_CONFIRMATION) msg = "confirm must equal RESET-EMERGENCY";
      else if (err == CommandError::SAFETY_LOCK_GAS) msg = "gas alarm still active";
      else if (err == CommandError::SAFETY_LOCK_TEMP) msg = "temperature alarm still active";
      return reject(CommandStatus::REJECTED, err, msg);
    }
    fx.emergencyReset = true;
    reported.emergency = false;
    reported.safetyLock = safety.currentLock(gasAlarmActive, tempAlarmActive);
    reported.revision++;
    fx.stateChanged = true;
    // Never restarts outputs!
    ack.status = CommandStatus::EXECUTED;
    ack.error = CommandError::NONE;
    copyStr(ack.result, sizeof(ack.result),
            "emergency reset; all outputs remain OFF");
    ack.revision = reported.revision;
    return out;
  }

  // SAFE_MODE blocks all remaining control/mutation commands.
  if (safety.isSafeMode()) {
    return reject(CommandStatus::REJECTED, CommandError::SAFE_MODE,
                  "SAFE_MODE active; actuators locked");
  }

  if (cmd.action == CommandAction::SET_SETTINGS) {
    if (cmd.hasSettingsError) {
      return reject(CommandStatus::REJECTED, CommandError::INVALID_PARAMS,
                    "invalid settings parameter type or value");
    }
    const bool isAdmin = cmd.fromLocal || strEq(cmd.senderRole, "admin");
    SettingsApplyResult sr = applySettingsPatch(
        settings, cmd.settingsPatch, caps_.powerBudgetVerified, isAdmin);
    if (sr.unauthorizedRejected) {
      return reject(CommandStatus::REJECTED, CommandError::UNAUTHORIZED,
                    sr.summary);
    }
    if (sr.powerBudgetRejected) {
      return reject(CommandStatus::REJECTED,
                    CommandError::POWER_BUDGET_UNVERIFIED, sr.summary);
    }
    fx.settingsChanged = sr.changed;
    ack.status = CommandStatus::EXECUTED;
    ack.error = CommandError::NONE;
    copyStr(ack.result, sizeof(ack.result), sr.summary);
    return out;
  }

  if (cmd.action == CommandAction::SET_DISPLAY) {
    if (!cmd.hasDisplayMode) {
      return reject(CommandStatus::REJECTED, CommandError::INVALID_PARAMS,
                    "display mode required");
    }
    if (cmd.hasDisplayDuration &&
        (cmd.displayDurationS < 0 || cmd.displayDurationS > 3600)) {
      return reject(CommandStatus::REJECTED, CommandError::INVALID_PARAMS,
                    "durationS must be 0..3600");
    }
    display.mode = cmd.displayMode;
    if (cmd.hasDisplayText) {
      sanitizePrintableAscii(cmd.displayText, display.text,
                             sizeof(display.text), 63);
    }
    if (cmd.hasDisplayDuration) {
      display.durationS = static_cast<uint32_t>(cmd.displayDurationS);
    } else {
      display.durationS = 0;
    }
    if (cmd.hasDisplayDriver) {
      display.driver = cmd.displayDriver;
    }
    display.appliedAt = timeCtx.nowEpochMs;
    display.appliedMonoMs = timeCtx.nowMonoMs;
    display.revision++;
    fx.displayChanged = true;

    ack.status = CommandStatus::EXECUTED;
    ack.error = CommandError::NONE;
    snprintf(ack.result, sizeof(ack.result), "display mode %s",
             toString(display.mode));
    return out;
  }

  // Helper to check safety lock before starting any actuator
  auto safetyStartBlock = [&]() -> CommandError {
    if (safety.isSafeMode()) return CommandError::SAFE_MODE;
    if (gasAlarmActive) return CommandError::SAFETY_LOCK_GAS;
    if (tempAlarmActive) return CommandError::SAFETY_LOCK_TEMP;
    if (safety.isEmergencyLatched()) return CommandError::EMERGENCY_LOCKED;
    return CommandError::NONE;
  };

  if (cmd.action == CommandAction::STAGE_SET) {
    if (!cmd.hasStage || !cmd.hasOn ||
        (cmd.stage != 1 && cmd.stage != 3 && cmd.stage != 4 && cmd.stage != 5)) {
      return reject(CommandStatus::REJECTED, CommandError::INVALID_PARAMS,
                    "stage must be 1/3/4/5 and on bool required");
    }
    if (cmd.hasSpeed && (cmd.speed < 0 || cmd.speed > 100)) {
      return reject(CommandStatus::REJECTED, CommandError::INVALID_PARAMS,
                    "speed must be 0..100");
    }
    if (cmd.on && cmd.hasSpeed && (cmd.stage == 1 || cmd.stage == 4) &&
        cmd.speed == 0) {
      return reject(CommandStatus::REJECTED, CommandError::INVALID_PARAMS,
                    "speed must be 1..100 when turning motor ON");
    }

    // Turning a stage OFF is never blocked by lease or emergency.
    if (!cmd.on) {
      fx.cancelStagger = true;
      if (cmd.stage == 1) {
        fx.setStage1 = true;
        fx.stage1On = false;
        reported.stage1On = false;
        reported.stage1RampPct = 0;
        if (cmd.hasSpeed) {
          fx.setStage1Speed = true;
          fx.stage1Speed = static_cast<uint8_t>(cmd.speed);
          reported.stage1Speed = static_cast<uint8_t>(cmd.speed);
        }
      } else if (cmd.stage == 3) {
        fx.setStage3 = true;
        fx.stage3On = false;
        reported.stage3On = false;
      } else if (cmd.stage == 4) {
        fx.setStage4 = true;
        fx.stage4On = false;
        reported.stage4On = false;
        reported.stage4RampPct = 0;
        if (cmd.hasSpeed) {
          fx.setStage4Speed = true;
          fx.stage4Speed = static_cast<uint8_t>(cmd.speed);
          reported.stage4Speed = static_cast<uint8_t>(cmd.speed);
        }
      } else if (cmd.stage == 5) {
        fx.setStage5 = true;
        fx.stage5On = false;
        reported.stage5On = false;
      }
      reported.revision++;
      fx.stateChanged = true;
      ack.status = CommandStatus::EXECUTED;
      ack.error = CommandError::NONE;
      snprintf(ack.result, sizeof(ack.result), "stage%ld OFF",
               static_cast<long>(cmd.stage));
      ack.revision = reported.revision;
      return out;
    }

    // Start command: check lease -> safety -> HW gate -> power budget
    if (lease_.isConflict(reqLeaseSrc, cmd.sender, timeCtx.nowMonoMs,
                          settings.controlLeaseS)) {
      return reject(CommandStatus::REJECTED,
                    CommandError::CONFLICT_CONTROL_LEASE,
                    "control lease held by other source");
    }
    CommandError block = safetyStartBlock();
    if (block != CommandError::NONE) {
      const char* msg = "start blocked by emergency latch";
      if (block == CommandError::SAFETY_LOCK_GAS) msg = "start blocked by gas alarm";
      else if (block == CommandError::SAFETY_LOCK_TEMP) msg = "start blocked by temp alarm";
      return reject(CommandStatus::REJECTED, block, msg);
    }
    if (!stageEnabled(cmd.stage)) {
      return reject(CommandStatus::REJECTED, CommandError::STAGE_NOT_ENABLED,
                    "stage disabled in firmware build");
    }
    if ((cmd.stage == 1 && reported.stage4On && !simultaneousAllowed(settings)) ||
        (cmd.stage == 4 && reported.stage1On && !simultaneousAllowed(settings))) {
      return reject(CommandStatus::REJECTED,
                    CommandError::POWER_BUDGET_UNVERIFIED,
                    "Stage 1 and Stage 4 cannot run simultaneously");
    }

    lease_.touch(reqLeaseSrc, cmd.sender, timeCtx.nowMonoMs, timeCtx.nowEpochMs,
                 settings.controlLeaseS);
    reported.controlLease = lease_.state();

    if (cmd.stage == 1) {
      const uint8_t spd =
          cmd.hasSpeed ? static_cast<uint8_t>(cmd.speed) : reported.stage1Speed;
      fx.setStage1 = true;
      fx.stage1On = true;
      fx.setStage1Speed = true;
      fx.stage1Speed = spd;
      reported.stage1On = true;
      reported.stage1Speed = spd;
      snprintf(ack.result, sizeof(ack.result), "stage1 ON speed %u", spd);
    } else if (cmd.stage == 3) {
      fx.setStage3 = true;
      fx.stage3On = true;
      reported.stage3On = true;
      copyStr(ack.result, sizeof(ack.result), "stage3 ON");
    } else if (cmd.stage == 4) {
      const uint8_t spd =
          cmd.hasSpeed ? static_cast<uint8_t>(cmd.speed) : reported.stage4Speed;
      fx.setStage4 = true;
      fx.stage4On = true;
      fx.setStage4Speed = true;
      fx.stage4Speed = spd;
      reported.stage4On = true;
      reported.stage4Speed = spd;
      snprintf(ack.result, sizeof(ack.result), "stage4 ON speed %u", spd);
    } else if (cmd.stage == 5) {
      fx.setStage5 = true;
      fx.stage5On = true;
      reported.stage5On = true;
      copyStr(ack.result, sizeof(ack.result), "stage5 ON");
    }

    reported.revision++;
    fx.stateChanged = true;
    ack.status = CommandStatus::EXECUTED;
    ack.error = CommandError::NONE;
    ack.revision = reported.revision;
    return out;
  }

  if (cmd.action == CommandAction::SET_SPEED) {
    if (!cmd.hasStage || !cmd.hasSpeed ||
        (cmd.stage != 1 && cmd.stage != 4) || cmd.speed < 0 ||
        cmd.speed > 100) {
      return reject(CommandStatus::REJECTED, CommandError::INVALID_PARAMS,
                    "stage must be 1 or 4 and speed 0..100");
    }
    if (lease_.isConflict(reqLeaseSrc, cmd.sender, timeCtx.nowMonoMs,
                          settings.controlLeaseS)) {
      return reject(CommandStatus::REJECTED,
                    CommandError::CONFLICT_CONTROL_LEASE,
                    "control lease held by other source");
    }
    lease_.touch(reqLeaseSrc, cmd.sender, timeCtx.nowMonoMs, timeCtx.nowEpochMs,
                 settings.controlLeaseS);
    reported.controlLease = lease_.state();

    const uint8_t spd = static_cast<uint8_t>(cmd.speed);
    if (cmd.stage == 1) {
      fx.setStage1Speed = true;
      fx.stage1Speed = spd;
      reported.stage1Speed = spd;
      if (spd == 0 && reported.stage1On) {
        fx.setStage1 = true;
        fx.stage1On = false;
        reported.stage1On = false;
        reported.stage1RampPct = 0;
      }
    } else {
      fx.setStage4Speed = true;
      fx.stage4Speed = spd;
      reported.stage4Speed = spd;
      if (spd == 0 && reported.stage4On) {
        fx.setStage4 = true;
        fx.stage4On = false;
        reported.stage4On = false;
        reported.stage4RampPct = 0;
      }
    }
    reported.revision++;
    fx.stateChanged = true;
    ack.status = CommandStatus::EXECUTED;
    ack.error = CommandError::NONE;
    snprintf(ack.result, sizeof(ack.result), "stage%ld speed %u",
             static_cast<long>(cmd.stage), spd);
    ack.revision = reported.revision;
    return out;
  }

  if (cmd.action == CommandAction::ALL_ON) {
    if (lease_.isConflict(reqLeaseSrc, cmd.sender, timeCtx.nowMonoMs,
                          settings.controlLeaseS)) {
      return reject(CommandStatus::REJECTED,
                    CommandError::CONFLICT_CONTROL_LEASE,
                    "control lease held by other source");
    }
    CommandError block = safetyStartBlock();
    if (block != CommandError::NONE) {
      const char* msg = "ALL_ON blocked by emergency latch";
      if (block == CommandError::SAFETY_LOCK_GAS) msg = "ALL_ON blocked by gas alarm";
      else if (block == CommandError::SAFETY_LOCK_TEMP) msg = "ALL_ON blocked by temp alarm";
      return reject(CommandStatus::REJECTED, block, msg);
    }

    lease_.touch(reqLeaseSrc, cmd.sender, timeCtx.nowMonoMs, timeCtx.nowEpochMs,
                 settings.controlLeaseS);
    reported.controlLease = lease_.state();

    const bool inc1 = caps_.stage1Verified;
    const bool inc3 = caps_.stage3Verified;
    const bool inc5 = caps_.stage5Verified;
    const bool powerBlocked1 =
        inc1 && reported.stage4On && !simultaneousAllowed(settings);
    const bool effectiveInc1 = inc1 && !powerBlocked1;
    const bool powerBlocked4 =
        caps_.stage4Verified && effectiveInc1 && !simultaneousAllowed(settings);
    const bool inc4 = caps_.stage4Verified && !powerBlocked4 &&
                      !(reported.stage4On && powerBlocked1);
    const bool anyHwSkipped = !caps_.stage1Verified || !caps_.stage3Verified ||
                              !caps_.stage4Verified || !caps_.stage5Verified;

    fx.startAllStaggered = true;
    fx.staggerIncludeStage1 = effectiveInc1;
    fx.staggerIncludeStage3 = inc3;
    fx.staggerIncludeStage4 = inc4;
    fx.staggerIncludeStage5 = inc5;
    fx.stateChanged = true;

    if (powerBlocked1) {
      ack.status = CommandStatus::PARTIAL;
      ack.error = CommandError::POWER_BUDGET_UNVERIFIED;
      copyStr(ack.result, sizeof(ack.result),
              "staggered start; stage1 skipped (stage4 ON, power budget unverified)");
    } else if (powerBlocked4) {
      ack.status = CommandStatus::PARTIAL;
      ack.error = CommandError::POWER_BUDGET_UNVERIFIED;
      copyStr(ack.result, sizeof(ack.result),
              "staggered start; stage4 skipped (power budget unverified)");
    } else if (anyHwSkipped) {
      ack.status = CommandStatus::PARTIAL;
      ack.error = CommandError::STAGE_NOT_ENABLED;
      copyStr(ack.result, sizeof(ack.result),
              "staggered start; disabled stage(s) skipped");
    } else {
      ack.status = CommandStatus::EXECUTED;
      ack.error = CommandError::NONE;
      copyStr(ack.result, sizeof(ack.result), "ALL_ON staggered start queued");
    }
    ack.revision = reported.revision;
    return out;
  }

  return reject(CommandStatus::REJECTED, CommandError::INVALID_COMMAND,
                "unsupported command");
}

// ---- Crash-loop safe mode ----
void clearBootCrashState(BootCrashState& state) {
  state.magic = kBootMagic;
  state.abnormalCount = 0;
  state.accumulatedS = 0;
  state.lastUptimeS = 0;
  state.lastResetReason = 0;
  state.checksum = computeBootChecksum(state);
}

bool evaluateBootCrashLoop(BootCrashState& state, bool isAbnormalReset,
                           uint32_t resetReasonCode, uint32_t threshold,
                           uint32_t windowS) {
  const bool valid =
      state.magic == kBootMagic && state.checksum == computeBootChecksum(state);
  if (!valid || !isAbnormalReset) {
    clearBootCrashState(state);
    if (isAbnormalReset) {
      state.abnormalCount = 1;
      state.accumulatedS = 0;
      state.lastUptimeS = 0;
      state.lastResetReason = resetReasonCode;
      state.checksum = computeBootChecksum(state);
    }
    return state.abnormalCount >= threshold;
  }

  state.accumulatedS += state.lastUptimeS;
  state.lastUptimeS = 0;
  state.lastResetReason = resetReasonCode;
  if (state.accumulatedS > windowS) {
    state.abnormalCount = 1;
    state.accumulatedS = 0;
  } else {
    state.abnormalCount += 1;
  }
  state.checksum = computeBootChecksum(state);
  return state.abnormalCount >= threshold;
}

void recordBootUptime(BootCrashState& state, uint32_t uptimeS) {
  if (state.magic != kBootMagic) {
    clearBootCrashState(state);
  }
  state.lastUptimeS = uptimeS;
  state.checksum = computeBootChecksum(state);
}

// ---- Cloud link policy helpers ----
namespace {
bool containsCaseInsensitive(const char* haystack, const char* needle) {
  if (!haystack || !needle || !needle[0]) return false;
  for (size_t i = 0; haystack[i] != '\0'; ++i) {
    size_t j = 0;
    while (needle[j] != '\0' && haystack[i + j] != '\0' &&
           toLowerAscii(haystack[i + j]) == toLowerAscii(needle[j])) {
      ++j;
    }
    if (needle[j] == '\0') return true;
  }
  return false;
}
}  // namespace

HttpAuthErrorKind classifyHttpAuthError(int httpCode, const char* respBody) {
  if (httpCode == 403) return HttpAuthErrorKind::PERMISSION_DENIED;
  if (httpCode != 401) return HttpAuthErrorKind::NONE;
  if (!respBody || !respBody[0]) return HttpAuthErrorKind::UNKNOWN_401;

  if (containsCaseInsensitive(respBody, "permission denied") ||
      containsCaseInsensitive(respBody, "permission_denied")) {
    return HttpAuthErrorKind::PERMISSION_DENIED;
  }
  if (containsCaseInsensitive(respBody, "expired") ||
      containsCaseInsensitive(respBody, "invalid auth") ||
      containsCaseInsensitive(respBody, "invalid token") ||
      containsCaseInsensitive(respBody, "could not parse") ||
      containsCaseInsensitive(respBody, "auth token") ||
      containsCaseInsensitive(respBody, "unauthorized")) {
    return HttpAuthErrorKind::TOKEN_EXPIRED;
  }
  return HttpAuthErrorKind::UNKNOWN_401;
}

void extractUrlPathNoQuery(const char* url, char* out, size_t outSize) {
  if (!out || outSize == 0) return;
  out[0] = '\0';
  if (!url || !url[0]) {
    copyStr(out, outSize, "/");
    return;
  }
  const char* p = strstr(url, "://");
  p = p ? (p + 3) : url;
  // Advance past host[:port] to first '/' (or query/fragment/end)
  while (*p && *p != '/' && *p != '?' && *p != '#') ++p;
  if (*p != '/') {
    copyStr(out, outSize, "/");
    return;
  }
  size_t i = 0;
  while (p[i] && p[i] != '?' && p[i] != '#' && i + 1 < outSize) {
    out[i] = p[i];
    ++i;
  }
  out[i] = '\0';
}

bool shouldRetryDeadKeepAlive(const char* method, bool wasReused, int httpCode) {
  if (!wasReused || httpCode > 0 || !method) return false;
  return strEq(method, "GET") || strEq(method, "PUT") ||
         strEq(method, "DELETE");
}

bool shouldWriteTelemetryHistory(uint32_t publishSeq, uint32_t everyN) {
  if (publishSeq == 0) return false;
  if (publishSeq == 1) return true;
  if (everyN == 0) return false;
  return (publishSeq % everyN) == 0;
}

void CloudRetryPolicy::reset() { consecutiveFailures = 0; }

bool CloudRetryPolicy::recordFailure() {
  if (consecutiveFailures < 255) {
    ++consecutiveFailures;
  }
  return consecutiveFailures >= kBackoffThreshold;
}

uint32_t CloudRetryPolicy::nextRetryDelayMs(uint32_t randPermille) const {
  uint32_t base = 0;
  switch (consecutiveFailures) {
    case 0: return 0;
    case 1: base = 1000u; break;
    case 2: base = 2000u; break;
    case 3: base = 3000u; break;
    case 4: base = 5000u; break;
    case 5: base = 8000u; break;
    default: base = kMaxBaseBackoffMs; break;
  }
  const uint32_t clampedPermille = randPermille % 1001u;
  // Add 0..25% jitter (base=12000 -> 12000..15000 ms).
  const uint32_t jitter = (base * clampedPermille) / 4000u;
  return base + jitter;
}

DiagReport evaluateDiagnostics(const DiagInputs& in) {
  DiagReport r;
  r.seq = in.seq;
  r.ts = in.ts;
  r.uptimeMs = in.uptimeMs;
  r.source = in.source;
  r.freeHeap = in.freeHeap;
  copyStr(r.resetReason, sizeof(r.resetReason),
          in.resetReason ? in.resetReason : "UNKNOWN");
  r.abnormalResets = in.abnormalResets;
  r.buzzerChirped = in.buzzerChirped;

  // 1. OLED Display
  if (in.oledProbeOk) {
    r.oled.status = DiagStatus::PASS;
    snprintf(r.oled.detail, sizeof(r.oled.detail), "%s 0x%02X OK",
             toString(in.oledDriver), in.oledAddress);
  } else if (in.oledWasDetected) {
    r.oled.status = DiagStatus::WARN;
    snprintf(r.oled.detail, sizeof(r.oled.detail), "I2C lost (%s 0x%02X)",
             toString(in.oledDriver), in.oledAddress);
  } else {
    r.oled.status = DiagStatus::WARN;
    copyStr(r.oled.detail, sizeof(r.oled.detail),
            "Not found (check SDA21/SCL22)");
  }

  // 2. DHT11
  if (in.dhtFault) {
    r.dht11.status = DiagStatus::FAIL;
    copyStr(r.dht11.detail, sizeof(r.dht11.detail),
            "3+ NaN (check GPIO4/wiring)");
  } else if (in.dhtOk) {
    r.dht11.status = DiagStatus::PASS;
    snprintf(r.dht11.detail, sizeof(r.dht11.detail), "%.1fC %.0f%%",
             in.dhtTempC, in.dhtHumidity);
  } else if (in.uptimeMs < 4000u) {
    r.dht11.status = DiagStatus::WARN;
    copyStr(r.dht11.detail, sizeof(r.dht11.detail), "Waiting first read");
  } else {
    r.dht11.status = DiagStatus::WARN;
    copyStr(r.dht11.detail, sizeof(r.dht11.detail),
            "No valid read yet (GPIO4)");
  }

  // 3. MQ-2
  if (in.gasState == GasState::FAULT) {
    r.mq2.status = DiagStatus::FAIL;
    snprintf(r.mq2.detail, sizeof(r.mq2.detail), "Stuck raw=%u (%.2fV)",
             in.gasRaw, in.gasSensorVoltage);
  } else if (in.gasState == GasState::WARMUP) {
    r.mq2.status = DiagStatus::WARN;
    snprintf(r.mq2.detail, sizeof(r.mq2.detail), "Warmup %lus raw=%u",
             static_cast<unsigned long>(in.gasWarmupLeftS), in.gasRaw);
  } else if (in.gasState == GasState::ALARM) {
    r.mq2.status = DiagStatus::WARN;
    snprintf(r.mq2.detail, sizeof(r.mq2.detail), "ALARM raw=%u >= %ld",
             in.gasRaw, static_cast<long>(in.gasThreshold));
  } else if (in.gasRaw <= 10u) {
    r.mq2.status = DiagStatus::WARN;
    snprintf(r.mq2.detail, sizeof(r.mq2.detail), "Very low raw=%u (check 5V)",
             in.gasRaw);
  } else {
    r.mq2.status = DiagStatus::PASS;
    snprintf(r.mq2.detail, sizeof(r.mq2.detail), "raw=%u (%.2fV)",
             in.gasRaw, in.gasSensorVoltage);
  }

  // 4. Config / NVS
  if (!in.nvsOk) {
    r.nvs.status = DiagStatus::FAIL;
    copyStr(r.nvs.detail, sizeof(r.nvs.detail), "NVS open failed");
  } else if (!in.hasWifi && !in.hasCloud) {
    r.nvs.status = DiagStatus::WARN;
    copyStr(r.nvs.detail, sizeof(r.nvs.detail), "No WiFi/Cloud saved");
  } else if (in.isDefaultPin) {
    r.nvs.status = DiagStatus::WARN;
    copyStr(r.nvs.detail, sizeof(r.nvs.detail), "Default PIN (change it)");
  } else if (!in.hasWifi) {
    r.nvs.status = DiagStatus::WARN;
    copyStr(r.nvs.detail, sizeof(r.nvs.detail), "WiFi not saved");
  } else if (!in.hasCloud) {
    r.nvs.status = DiagStatus::WARN;
    copyStr(r.nvs.detail, sizeof(r.nvs.detail), "Cloud not saved (LAN ok)");
  } else {
    r.nvs.status = DiagStatus::PASS;
    copyStr(r.nvs.detail, sizeof(r.nvs.detail), "WiFi+Cloud+custom PIN OK");
  }

  // 5. Network & Cloud
  if (in.connectionMode == ConnectionMode::LOCAL) {
    if (in.apActive || in.wifiConnected) {
      r.network.status = DiagStatus::PASS;
      snprintf(r.network.detail, sizeof(r.network.detail),
               "LOCAL mode (%s)", in.wifiConnected ? "WiFi" : "SoftAP");
    } else {
      r.network.status = DiagStatus::FAIL;
      copyStr(r.network.detail, sizeof(r.network.detail), "No AP or WiFi link");
    }
  } else {
    if (!in.wifiConnected) {
      if (in.apActive) {
        r.network.status = DiagStatus::WARN;
        copyStr(r.network.detail, sizeof(r.network.detail),
                "STA down, SoftAP active");
      } else {
        r.network.status = DiagStatus::FAIL;
        copyStr(r.network.detail, sizeof(r.network.detail),
                "WiFi & SoftAP down");
      }
    } else if (in.rssi <= -80) {
      r.network.status = DiagStatus::WARN;
      snprintf(r.network.detail, sizeof(r.network.detail),
               "Weak WiFi (%ld dBm)", static_cast<long>(in.rssi));
    } else if (!in.ntpSynced) {
      r.network.status = DiagStatus::WARN;
      snprintf(r.network.detail, sizeof(r.network.detail),
               "RSSI %ld, NTP pending", static_cast<long>(in.rssi));
    } else if (!in.cloudOnline) {
      r.network.status = DiagStatus::WARN;
      snprintf(r.network.detail, sizeof(r.network.detail),
               "RSSI %ld, Cloud %s", static_cast<long>(in.rssi),
               toString(in.cloudState));
    } else {
      r.network.status = DiagStatus::PASS;
      snprintf(r.network.detail, sizeof(r.network.detail),
               "RSSI %ld NTP+Cloud OK", static_cast<long>(in.rssi));
    }
  }

  // 6. Memory & Stability
  const uint32_t heapKb = in.freeHeap / 1024u;
  if (in.freeHeap < 30000u) {
    r.memory.status = DiagStatus::FAIL;
    snprintf(r.memory.detail, sizeof(r.memory.detail), "Low heap %luKB",
             static_cast<unsigned long>(heapKb));
  } else if (in.safeMode) {
    r.memory.status = DiagStatus::FAIL;
    snprintf(r.memory.detail, sizeof(r.memory.detail), "SAFE_MODE (%lu resets)",
             static_cast<unsigned long>(in.abnormalResets));
  } else if (in.abnormalResets > 0) {
    r.memory.status = DiagStatus::WARN;
    snprintf(r.memory.detail, sizeof(r.memory.detail), "heap %luKB, %s x%lu",
             static_cast<unsigned long>(heapKb), r.resetReason,
             static_cast<unsigned long>(in.abnormalResets));
  } else if (in.freeHeap < 50000u) {
    r.memory.status = DiagStatus::WARN;
    snprintf(r.memory.detail, sizeof(r.memory.detail), "Heap tight %luKB, %s",
             static_cast<unsigned long>(heapKb), r.resetReason);
  } else {
    r.memory.status = DiagStatus::PASS;
    snprintf(r.memory.detail, sizeof(r.memory.detail), "heap %luKB, %s",
             static_cast<unsigned long>(heapKb), r.resetReason);
  }

  // 7. Buzzer
  if (in.buzzerChirped) {
    r.buzzer.status = DiagStatus::PASS;
    copyStr(r.buzzer.detail, sizeof(r.buzzer.detail),
            "50ms chirp sent (GPIO23)");
  } else if (in.buzzerChirpBlocked) {
    r.buzzer.status = DiagStatus::WARN;
    copyStr(r.buzzer.detail, sizeof(r.buzzer.detail),
            "Chirp skipped (alarm/safe)");
  } else if (in.buzzerSilenced) {
    r.buzzer.status = DiagStatus::WARN;
    snprintf(r.buzzer.detail, sizeof(r.buzzer.detail), "Muted (%lus left)",
             static_cast<unsigned long>(in.buzzerSilenceLeftS));
  } else {
    r.buzzer.status = DiagStatus::PASS;
    copyStr(r.buzzer.detail, sizeof(r.buzzer.detail), "Ready (no chirp)");
  }

  // 8. Water Lower (D34)
  if (!in.waterEnabled) {
    r.waterLower.status = DiagStatus::WARN;
    copyStr(r.waterLower.detail, sizeof(r.waterLower.detail), "Disabled in config");
  } else if (in.waterLowerFault) {
    r.waterLower.status = DiagStatus::FAIL;
    snprintf(r.waterLower.detail, sizeof(r.waterLower.detail),
             "FAULT off=%u on=%u (D34)", in.waterLowerOffRaw, in.waterLowerRaw);
  } else if (in.waterLowerRaw >= 4080u) {
    r.waterLower.status = DiagStatus::WARN;
    snprintf(r.waterLower.detail, sizeof(r.waterLower.detail),
             "MAX %u (check S/+/wet)", in.waterLowerRaw);
  } else {
    r.waterLower.status = DiagStatus::PASS;
    snprintf(r.waterLower.detail, sizeof(r.waterLower.detail),
             "%u%% (off=%u on=%u)", in.waterLowerPct, in.waterLowerOffRaw,
             in.waterLowerRaw);
  }

  // 9. Water Upper (VP / GPIO36)
  if (!in.waterEnabled) {
    r.waterUpper.status = DiagStatus::WARN;
    copyStr(r.waterUpper.detail, sizeof(r.waterUpper.detail), "Disabled in config");
  } else if (in.waterUpperFault) {
    r.waterUpper.status = DiagStatus::FAIL;
    snprintf(r.waterUpper.detail, sizeof(r.waterUpper.detail),
             "FAULT off=%u on=%u (VP)", in.waterUpperOffRaw, in.waterUpperRaw);
  } else if (in.waterUpperRaw >= 4080u) {
    r.waterUpper.status = DiagStatus::WARN;
    snprintf(r.waterUpper.detail, sizeof(r.waterUpper.detail),
             "MAX %u (check S/+/full)", in.waterUpperRaw);
  } else {
    r.waterUpper.status = DiagStatus::PASS;
    snprintf(r.waterUpper.detail, sizeof(r.waterUpper.detail),
             "%u%% (off=%u on=%u)", in.waterUpperPct, in.waterUpperOffRaw,
             in.waterUpperRaw);
  }

  // 10. L298N Motor Driver (no hardware feedback/current sensor installed)
  if (in.safeMode) {
    r.l298n.status = DiagStatus::WARN;
    copyStr(r.l298n.detail, sizeof(r.l298n.detail),
            "Locked OFF (SAFE_MODE)");
  } else {
    r.l298n.status = DiagStatus::PASS;
    snprintf(r.l298n.detail, sizeof(r.l298n.detail),
             "S1=%s S4=%s (no FB sensor)", in.stage1On ? "ON" : "OFF",
             in.stage4On ? "ON" : "OFF");
  }

  // 11. 2-Channel Relay Module (no hardware feedback sensor installed)
  if (in.safeMode) {
    r.relays.status = DiagStatus::WARN;
    copyStr(r.relays.detail, sizeof(r.relays.detail),
            "Locked OFF (SAFE_MODE)");
  } else {
    r.relays.status = DiagStatus::PASS;
    snprintf(r.relays.detail, sizeof(r.relays.detail),
             "S3=%s S5=%s (no FB sensor)", in.stage3On ? "ON" : "OFF",
             in.stage5On ? "ON" : "OFF");
  }

  // Overall rollup
  DiagStatus all[] = {r.oled.status,       r.dht11.status,      r.mq2.status,
                      r.nvs.status,        r.network.status,    r.memory.status,
                      r.buzzer.status,     r.waterLower.status, r.waterUpper.status,
                      r.l298n.status,      r.relays.status};
  r.overall = DiagStatus::PASS;
  for (DiagStatus st : all) {
    if (st == DiagStatus::FAIL) {
      r.overall = DiagStatus::FAIL;
      break;
    }
    if (st == DiagStatus::WARN) {
      r.overall = DiagStatus::WARN;
    }
  }
  return r;
}

void DualTankWaterLogic::reset(const WaterLevelConfig& cfg) {
  cfg_ = cfg;
  state_ = WaterLevelState::IDLE_WAIT;
  autoMode_ = false;
  lowCandidate_ = false;
  lowSinceMs_ = 0;
  highCandidate_ = false;
  highSinceMs_ = 0;
  pumpStartMs_ = 0;
  lastOffMs_ = 0;
  waitStartMs_ = 0;
}

void DualTankWaterLogic::clearLocks(uint32_t nowMonoMs) {
  if (state_ == WaterLevelState::LOCK_LOW_WATER ||
      state_ == WaterLevelState::LOCK_OVERFLOW) {
    state_ = WaterLevelState::IDLE_WAIT;
    lowCandidate_ = false;
    highCandidate_ = false;
    waitStartMs_ = nowMonoMs;
  }
}

uint8_t DualTankWaterLogic::rawToPct(uint16_t raw, uint16_t dryRaw,
                                     uint16_t wetRaw) {
  if (wetRaw <= dryRaw) return 0;
  if (raw <= dryRaw) return 0;
  if (raw >= wetRaw) return 100;
  const uint32_t span = static_cast<uint32_t>(wetRaw - dryRaw);
  const uint32_t pct = (static_cast<uint32_t>(raw - dryRaw) * 100u) / span;
  return static_cast<uint8_t>(pct > 100u ? 100u : pct);
}

WaterLevelDecision DualTankWaterLogic::update(uint16_t lowerRaw,
                                              uint16_t upperRaw,
                                              bool pumpCurrentlyOn,
                                              bool safetyLocked,
                                              uint32_t nowMonoMs) {
  WaterLevelDecision d;
  d.lowerPct = rawToPct(lowerRaw, cfg_.lowerDryRaw, cfg_.lowerWetRaw);
  d.upperPct = rawToPct(upperRaw, cfg_.upperDryRaw, cfg_.upperWetRaw);

  // Debounce Lower Tank dry-run condition.
  bool lowerLow = false;
  if (d.lowerPct <= cfg_.lowerLowPct) {
    if (!lowCandidate_) {
      lowCandidate_ = true;
      lowSinceMs_ = nowMonoMs;
    }
    lowerLow = static_cast<uint32_t>(nowMonoMs - lowSinceMs_) >=
               cfg_.lowerDebounceMs;
  } else {
    lowCandidate_ = false;
  }

  // Debounce Upper Tank overflow/leakage condition (faster cutoff!).
  bool upperHigh = false;
  if (d.upperPct >= cfg_.upperHighPct) {
    if (!highCandidate_) {
      highCandidate_ = true;
      highSinceMs_ = nowMonoMs;
    }
    upperHigh = static_cast<uint32_t>(nowMonoMs - highSinceMs_) >=
                cfg_.upperDebounceMs;
  } else {
    highCandidate_ = false;
  }

  // Safety locks ALWAYS override pump control.
  if (safetyLocked) {
    if (state_ == WaterLevelState::PUMPING) {
      state_ = WaterLevelState::IDLE_WAIT;
      lastOffMs_ = nowMonoMs;
    }
    d.stopNow = pumpCurrentlyOn;
    d.state = state_;
    return d;
  }

  // Hard dry-run & overflow protection applies in both MANUAL and AUTO.
  if (pumpCurrentlyOn && (lowerLow || upperHigh)) {
    d.stopNow = true;
    state_ = WaterLevelState::DRAIN_WAIT;
    lastOffMs_ = nowMonoMs;
    waitStartMs_ = nowMonoMs;
    d.state = state_;
    return d;
  }

  if (!autoMode_) {
    d.wantPumpOn = pumpCurrentlyOn;
    d.state = state_;
    return d;
  }

  const bool lowerOk = d.lowerPct >= cfg_.lowerResumePct;
  const bool upperOk = d.upperPct < cfg_.upperResumePct;
  const bool cooldownDone =
      lastOffMs_ == 0 ||
      static_cast<uint32_t>(nowMonoMs - lastOffMs_) >= cfg_.minOffS * 1000u;

  switch (state_) {
    case WaterLevelState::IDLE_WAIT:
      if (lowerOk && upperOk && cooldownDone) {
        state_ = WaterLevelState::PUMPING;
        pumpStartMs_ = nowMonoMs;
        d.wantPumpOn = true;
      }
      break;
    case WaterLevelState::PUMPING: {
      const bool maxOnHit =
          static_cast<uint32_t>(nowMonoMs - pumpStartMs_) >= cfg_.maxOnS * 1000u;
      if (lowerLow || upperHigh || maxOnHit) {
        state_ = WaterLevelState::DRAIN_WAIT;
        lastOffMs_ = nowMonoMs;
        waitStartMs_ = nowMonoMs;
        d.stopNow = true;
        d.wantPumpOn = false;
      } else {
        d.wantPumpOn = true;
      }
      break;
    }
    case WaterLevelState::DRAIN_WAIT:
      if (lowerOk && upperOk && cooldownDone) {
        state_ = WaterLevelState::PUMPING;
        pumpStartMs_ = nowMonoMs;
        d.wantPumpOn = true;
      } else if (static_cast<uint32_t>(nowMonoMs - waitStartMs_) >=
                 cfg_.lockTimeoutS * 1000u) {
        if (!upperOk) {
          state_ = WaterLevelState::LOCK_OVERFLOW;
          d.lockOverflow = true;
        } else {
          state_ = WaterLevelState::LOCK_LOW_WATER;
          d.lockLowWater = true;
        }
        d.stopNow = pumpCurrentlyOn;
      }
      break;
    case WaterLevelState::LOCK_LOW_WATER:
      d.lockLowWater = true;
      d.stopNow = pumpCurrentlyOn;
      break;
    case WaterLevelState::LOCK_OVERFLOW:
      d.lockOverflow = true;
      d.stopNow = pumpCurrentlyOn;
      break;
  }

  d.state = state_;
  return d;
}

}  // namespace w2w
