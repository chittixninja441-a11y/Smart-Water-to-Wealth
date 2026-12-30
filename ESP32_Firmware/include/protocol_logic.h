#pragma once
// Hardware-independent firmware core logic (standard C/C++ headers only).
// Directly unit-tested on host in Tests/firmware_host/.

#include <stddef.h>
#include <stdint.h>

#include "types.h"

namespace w2w {

// ---- Text / Hex / Command ID helpers ----
void copyStr(char* dst, size_t dstSize, const char* src);
bool strEq(const char* a, const char* b);
size_t sanitizePrintableAscii(const char* in, char* out, size_t outSize,
                              size_t maxLen = 63);
bool isValidCommandId(const char* id);
bool isValidPinDigits(const char* pin);
bool isValidDeviceId(const char* id);
bool isValidHexString(const char* s, size_t exactLen);
void bytesToHexLower(const uint8_t* bytes, size_t len, char* outHex);
bool ctEqualStr(const char* a, const char* b);
bool ctEqualHexLower(const char* expectedLower, const char* providedHex);

// ---- HMAC message builders (DATABASE_SCHEMA.md §4) ----
bool buildPairingProofMessage(const char* challenge, const char* clientNonce,
                              char* out, size_t outSize);
bool buildSessionKeyMessage(const char* challenge, const char* clientNonce,
                            char* out, size_t outSize);
bool buildRequestSigningString(const char* method, const char* path,
                               uint64_t counter, const char* body, char* out,
                               size_t outSize, size_t* outLen = nullptr);

// ---- Duplicate ID ring buffer ----
template <size_t N = 64>
class DuplicateRing {
 public:
  void clear() {
    head_ = 0;
    count_ = 0;
    for (size_t i = 0; i < N; ++i) ids_[i][0] = '\0';
  }

  bool contains(const char* id) const {
    if (!id || !id[0]) return false;
    for (size_t i = 0; i < count_; ++i) {
      if (strEq(ids_[i], id)) return true;
    }
    return false;
  }

  void insert(const char* id) {
    if (!id || !id[0]) return;
    if (contains(id)) return;
    copyStr(ids_[head_], sizeof(ids_[head_]), id);
    head_ = (head_ + 1) % N;
    if (count_ < N) ++count_;
  }

  size_t size() const { return count_; }

 private:
  char ids_[N][32]{};
  size_t head_ = 0;
  size_t count_ = 0;
};

// ---- Settings clamping & validation (DATABASE_SCHEMA.md §2.8) ----
struct SettingsApplyResult {
  bool changed = false;
  bool anyClamped = false;
  bool powerBudgetRejected = false;
  bool unauthorizedRejected = false;
  char summary[96] = "settings unchanged";
};

SettingsApplyResult applySettingsPatch(SystemSettings& settings,
                                       const SettingsPatch& patch,
                                       bool hwPowerBudgetVerified,
                                       bool isAdmin);
void clampAllSettings(SystemSettings& settings, bool hwPowerBudgetVerified);

// ---- Control Lease tracker (DATABASE_SCHEMA.md §3.3) ----
class ControlLeaseTracker {
 public:
  void clear();
  bool isConflict(LeaseSource reqSource, const char* holder, uint32_t nowMonoMs,
                  int32_t leaseS) const;
  void touch(LeaseSource src, const char* holder, uint32_t nowMonoMs,
             uint64_t nowEpochMs, int32_t leaseS);
  void expireIfNeeded(uint32_t nowMonoMs);
  const ControlLeaseState& state() const { return state_; }

 private:
  ControlLeaseState state_;
};

// ---- MQ-2 Gas sensor pure logic ----
struct GasConfig {
  float dividerRatio = 2.0f;
  uint8_t windowSize = 8;
  uint16_t stuckLowRaw = 5;
  uint16_t stuckHighRaw = 4090;
  uint32_t faultPersistMs = 10000;
};

class GasLogic {
 public:
  void reset(uint32_t bootMonoMs, const GasConfig& cfg = GasConfig{});
  void ingest(uint16_t rawAdc, uint32_t pinMilliVolts, uint32_t nowMonoMs,
              const SystemSettings& settings);
  const GasReading& reading() const { return reading_; }
  bool isAlarm() const { return reading_.state == GasState::ALARM; }
  bool isFault() const { return reading_.state == GasState::FAULT; }
  bool isWarmup() const { return reading_.state == GasState::WARMUP; }
  uint16_t filteredRaw() const { return reading_.raw; }

 private:
  GasConfig cfg_;
  GasReading reading_;
  uint16_t window_[16]{};
  uint8_t winCount_ = 0;
  uint8_t winHead_ = 0;
  uint32_t bootMonoMs_ = 0;
  bool alarmLatched_ = false;
  bool faultCandidate_ = false;
  uint32_t faultStartMonoMs_ = 0;
};

// ---- DHT11 sensor pure logic ----
class DhtLogic {
 public:
  void reset(uint32_t nowMonoMs);
  void ingest(bool readOk, float tempC, float humidity, uint32_t nowMonoMs,
              const SystemSettings& settings, uint8_t faultThreshold = 3);
  void updateAge(uint32_t nowMonoMs);
  const DhtReading& reading() const { return reading_; }
  bool isAlarm() const { return reading_.state == DhtState::ALARM; }
  bool isFault() const { return reading_.state == DhtState::FAULT; }

 private:
  DhtReading reading_;
  uint32_t lastOkMonoMs_ = 0;
  bool hasEverReadOk_ = false;
  uint8_t consecutiveFailures_ = 0;
  bool alarmLatched_ = false;
};

// ---- Turbidity simulator pure logic ----
class TurbidityCore {
 public:
  void reset(uint32_t nowMonoMs, float minNtu = 5.0f, float maxNtu = 80.0f);
  void update(bool pumpOn, uint32_t nowMonoMs, uint32_t updateIntervalMs = 500);
  const TurbidityReading& reading() const { return reading_; }

 private:
  float nextNoise();
  TurbidityReading reading_;
  float baseNtu_ = 80.0f;
  float minNtu_ = 5.0f;
  float maxNtu_ = 80.0f;
  uint32_t lastUpdateMonoMs_ = 0;
  uint32_t rngState_ = 0x13572468u;
};

// ---- Safety & emergency latch pure logic ----
struct SafetyEvents {
  bool triggerShutdownAll = false;
  bool triggerShutdownMotors = false;
  bool newlyLatchedEmergency = false;
  bool gasAlarmChanged = false;
  bool tempAlarmChanged = false;
  bool failsafeTriggered = false;
  bool failsafeCleared = false;
  EmergencyCause newCause = EmergencyCause::NONE;
  char reason[84] = "";
};

class SafetyLogic {
 public:
  void reset();
  void enterBootSafeMode(uint64_t nowEpochMs);
  void markCloudActivity(uint32_t nowMonoMs);
  void markLocalActivity(uint32_t nowMonoMs);

  SafetyEvents evaluate(bool gasAlarm, bool tempAlarm, bool gasFault,
                        bool dhtFault, uint32_t nowMonoMs, uint64_t nowEpochMs,
                        const SystemSettings& settings);

  void latchEmergency(EmergencyCause cause, const char* reason, const char* by,
                      uint64_t nowEpochMs);
  CommandError resetEmergency(const char* confirm, bool gasAlarmActive,
                              bool tempAlarmActive, const char* by,
                              uint64_t nowEpochMs);

  bool isSafeMode() const { return safeMode_; }
  bool isEmergencyLatched() const { return emergency_.latched; }
  bool isFailsafeActive() const { return failsafeActive_; }
  bool wasGasAlarm() const { return lastGasAlarm_; }
  bool wasTempAlarm() const { return lastTempAlarm_; }
  SafetyLock currentLock(bool gasAlarmActive, bool tempAlarmActive) const;
  const EmergencyState& emergency() const { return emergency_; }
  void setEmergencyRef(const EmergencyState& e) { emergency_ = e; }

 private:
  EmergencyState emergency_;
  bool safeMode_ = false;
  bool lastGasAlarm_ = false;
  bool lastTempAlarm_ = false;
  bool failsafeActive_ = false;
  bool lastFailsafeActive_ = false;
  uint32_t lastCommMonoMs_ = 0;
  bool commSeenOnce_ = false;
};

// ---- Command core (validates & decides effects without Arduino deps) ----
struct HwCapabilities {
  bool stage1Verified = true;
  bool stage3Verified = true;
  bool stage4Verified = true;
  bool stage5Verified = true;
  bool powerBudgetVerified = false;
};

struct TimeContext {
  bool ntpSynced = false;
  uint64_t nowEpochMs = 0;
  uint64_t bootEpochMs = 0;        // NTP boot epoch ms (0 if unsynced)
  uint64_t bootServerEpochMs = 0;  // server-calibrated boot epoch ms fallback
  uint32_t nowMonoMs = 0;
  uint64_t nowMonoMs64 = 0;
};

struct CommandEffects {
  bool cancelStagger = false;
  bool setStage1 = false;
  bool stage1On = false;
  bool setStage1Speed = false;
  uint8_t stage1Speed = 70;
  bool setStage3 = false;
  bool stage3On = false;
  bool setStage4 = false;
  bool stage4On = false;
  bool setStage4Speed = false;
  uint8_t stage4Speed = 60;
  bool setStage5 = false;
  bool stage5On = false;
  bool startAllStaggered = false;
  bool staggerIncludeStage1 = false;
  bool staggerIncludeStage3 = false;
  bool staggerIncludeStage4 = false;
  bool staggerIncludeStage5 = false;
  bool allOff = false;
  bool emergencyStop = false;
  EmergencyCause emergencyCause = EmergencyCause::NONE;
  char emergencyReason[84] = "";
  bool emergencyReset = false;
  bool settingsChanged = false;
  bool displayChanged = false;
  bool silenceBuzzer = false;
  uint32_t silenceDurationS = 0;
  bool testBuzzer = false;
  BuzzerTestPattern testBuzzerPattern = BuzzerTestPattern::NONE;
  bool runDiag = false;
  bool diagChirpBuzzer = false;
  bool stateChanged = false;
};

struct CommandExecResult {
  CommandAck ack;
  CommandEffects effects;
};

class CommandCore {
 public:
  void reset(const char* deviceId, const HwCapabilities& caps);
  void setDeviceId(const char* deviceId);
  void setCapabilities(const HwCapabilities& caps) { caps_ = caps; }

  CommandExecResult process(const CommandInput& cmd,
                            const TimeContext& timeCtx,
                            ReportedState& reported,
                            SystemSettings& settings,
                            DisplayState& display,
                            SafetyLogic& safety,
                            bool gasAlarmActive,
                            bool tempAlarmActive);

  ControlLeaseTracker& lease() { return lease_; }
  const DuplicateRing<64>& dupRing() const { return dupRing_; }

 private:
  bool stageEnabled(int32_t stage) const;
  bool simultaneousAllowed(const SystemSettings& settings) const;

  char deviceId_[40] = "w2w-esp32-01";
  HwCapabilities caps_;
  DuplicateRing<64> dupRing_;
  ControlLeaseTracker lease_;
};

// ---- Crash-loop safe mode helper (pure) ----
struct BootCrashState {
  uint32_t magic = 0;
  uint32_t abnormalCount = 0;
  uint32_t accumulatedS = 0;
  uint32_t lastUptimeS = 0;
  uint32_t lastResetReason = 0;
  uint32_t checksum = 0;
};

bool evaluateBootCrashLoop(BootCrashState& state, bool isAbnormalReset,
                           uint32_t resetReasonCode, uint32_t threshold,
                           uint32_t windowS);
void recordBootUptime(BootCrashState& state, uint32_t uptimeS);
void clearBootCrashState(BootCrashState& state);

// ---- Self-run diagnostics evaluator (pure, no hardware actuation) ----
struct DiagInputs {
  uint32_t seq = 0;
  uint64_t ts = 0;
  uint32_t uptimeMs = 0;
  DiagSource source = DiagSource::BOOT;

  bool oledProbeOk = false;
  bool oledWasDetected = false;
  OledDriver oledDriver = OledDriver::SH1106;
  uint8_t oledAddress = 0;

  bool dhtOk = false;
  bool dhtFault = false;
  float dhtTempC = 0.0f;
  float dhtHumidity = 0.0f;

  GasState gasState = GasState::WARMUP;
  uint16_t gasRaw = 0;
  float gasSensorVoltage = 0.0f;
  int32_t gasThreshold = 1800;
  uint32_t gasWarmupLeftS = 0;

  bool nvsOk = true;
  bool hasWifi = false;
  bool hasCloud = false;
  bool isDefaultPin = false;

  ConnectionMode connectionMode = ConnectionMode::HYBRID;
  bool wifiConnected = false;
  bool apActive = false;
  int32_t rssi = 0;
  bool ntpSynced = false;
  bool cloudOnline = false;
  CloudState cloudState = CloudState::DISCONNECTED;

  uint32_t freeHeap = 0;
  const char* resetReason = "UNKNOWN";
  uint32_t abnormalResets = 0;
  bool safeMode = false;

  bool buzzerChirped = false;
  bool buzzerChirpBlocked = false;
  bool buzzerSilenced = false;
  uint32_t buzzerSilenceLeftS = 0;

  bool waterEnabled = false;
  uint16_t waterLowerRaw = 0;
  uint16_t waterLowerOffRaw = 0;
  uint8_t waterLowerPct = 0;
  bool waterLowerFault = false;
  uint16_t waterUpperRaw = 0;
  uint16_t waterUpperOffRaw = 0;
  uint8_t waterUpperPct = 0;
  bool waterUpperFault = false;
  bool stage1On = false;
  bool stage4On = false;
  bool stage3On = false;
  bool stage5On = false;
};

DiagReport evaluateDiagnostics(const DiagInputs& in);

// ---- Dual-tank Stage 3 water level pure logic (dry-run + overflow guard) ----
// WaterLevelState is defined in types.h so TelemetrySnapshot can hold it.
struct WaterLevelConfig {
  uint16_t lowerDryRaw = 100;
  uint16_t lowerWetRaw = 2600;
  uint16_t upperDryRaw = 100;
  uint16_t upperWetRaw = 2600;
  uint8_t lowerLowPct = 25;
  uint8_t lowerResumePct = 35;
  uint8_t upperHighPct = 80;
  uint8_t upperResumePct = 70;
  uint32_t lowerDebounceMs = 1500;
  uint32_t upperDebounceMs = 500;
  uint32_t minOffS = 12;
  uint32_t maxOnS = 25;
  uint32_t lockTimeoutS = 120;
};

struct WaterLevelDecision {
  WaterLevelState state = WaterLevelState::IDLE_WAIT;
  uint8_t lowerPct = 0;
  uint8_t upperPct = 0;
  bool wantPumpOn = false;
  bool stopNow = false;
  bool lockLowWater = false;
  bool lockOverflow = false;
};

class DualTankWaterLogic {
 public:
  void reset(const WaterLevelConfig& cfg = WaterLevelConfig{});
  void setAutoMode(bool autoMode) { autoMode_ = autoMode; }
  bool autoMode() const { return autoMode_; }
  void clearLocks(uint32_t nowMonoMs);

  WaterLevelDecision update(uint16_t lowerRaw, uint16_t upperRaw,
                            bool pumpCurrentlyOn, bool safetyLocked,
                            uint32_t nowMonoMs);

  WaterLevelState state() const { return state_; }
  static uint8_t rawToPct(uint16_t raw, uint16_t dryRaw, uint16_t wetRaw);

 private:
  WaterLevelConfig cfg_;
  WaterLevelState state_ = WaterLevelState::IDLE_WAIT;
  bool autoMode_ = false;  // Safe MANUAL default on boot
  bool lowCandidate_ = false;
  uint32_t lowSinceMs_ = 0;
  bool highCandidate_ = false;
  uint32_t highSinceMs_ = 0;
  uint32_t pumpStartMs_ = 0;
  uint32_t lastOffMs_ = 0;
  uint32_t waitStartMs_ = 0;
};

// ---- Cloud link policy helpers (pure, host unit-tested) ----
enum class HttpAuthErrorKind : uint8_t {
  NONE = 0,
  TOKEN_EXPIRED = 1,
  PERMISSION_DENIED = 2,
  UNKNOWN_401 = 3,
};

HttpAuthErrorKind classifyHttpAuthError(int httpCode, const char* respBody);
void extractUrlPathNoQuery(const char* url, char* out, size_t outSize);
bool shouldRetryDeadKeepAlive(const char* method, bool wasReused, int httpCode);
bool shouldWriteTelemetryHistory(uint32_t publishSeq, uint32_t everyN = 5);

struct CloudRetryPolicy {
  static constexpr uint8_t kBackoffThreshold = 3;
  static constexpr uint32_t kMaxBaseBackoffMs = 12000u;

  uint8_t consecutiveFailures = 0;

  void reset();
  // Records one network/transient failure. Returns true once state should show BACKOFF.
  bool recordFailure();
  bool shouldShowBackoff() const {
    return consecutiveFailures >= kBackoffThreshold;
  }
  // Computes jittered delay (base + 0..25% jitter). Capped at 15s (half of 30s failsafe).
  uint32_t nextRetryDelayMs(uint32_t randPermille) const;
};

}  // namespace w2w
