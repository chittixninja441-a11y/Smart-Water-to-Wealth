#pragma once
// Hardware-independent shared types for ESP32 firmware and host unit tests.
// Includes only standard C/C++ headers (no Arduino.h).

#include <stddef.h>
#include <stdint.h>

namespace w2w {

enum class ConnectionMode : uint8_t {
  CLOUD = 0,
  LOCAL = 1,
  HYBRID = 2,
};

enum class FailsafeAction : uint8_t {
  ALL_OFF = 0,
  MOTORS_OFF = 1,
};

enum class GasState : uint8_t {
  WARMUP = 0,
  NORMAL = 1,
  ALARM = 2,
  FAULT = 3,
};

enum class DhtState : uint8_t {
  NORMAL = 0,
  ALARM = 1,
  FAULT = 2,
};

enum class WaterLevelState : uint8_t {
  IDLE_WAIT = 0,
  PUMPING = 1,
  DRAIN_WAIT = 2,
  LOCK_LOW_WATER = 3,
  LOCK_OVERFLOW = 4,
};

enum class CloudState : uint8_t {
  DISCONNECTED = 0,
  CONNECTING = 1,
  AUTHENTICATING = 2,
  ONLINE = 3,
  AUTH_FAILED = 4,
  BACKOFF = 5,
};

enum class SafetyLock : uint8_t {
  NONE = 0,
  EMERGENCY = 1,
  GAS = 2,
  TEMP = 3,
  SAFE_MODE = 4,
};

enum class EmergencyCause : uint8_t {
  NONE = 0,
  REMOTE = 1,
  LOCAL = 2,
  GAS = 3,
  TEMP = 4,
  FAILSAFE = 5,
  BOOT_SAFE_MODE = 6,
};

enum class LeaseSource : uint8_t {
  NONE = 0,
  CLOUD = 1,
  LOCAL = 2,
};

enum class DisplayMode : uint8_t {
  AUTO = 0,
  LOGO = 1,
  DEVELOPER = 2,
  TELEMETRY = 3,
  CUSTOM = 4,
  ALERTS = 5,
  TEAM = 6,
  EYES = 7,
};

enum class OledDriver : uint8_t {
  SH1106 = 0,
  SSD1306 = 1,
};

enum class AlertType : uint8_t {
  GAS_HIGH = 0,
  TEMP_HIGH = 1,
  GAS_SENSOR_FAULT = 2,
  DHT_FAULT = 3,
  EMERGENCY_STOP = 4,
  FAILSAFE = 5,
  MOTOR_TIMEOUT = 6,
  SAFE_MODE = 7,
  COUNT = 8,
};

enum class AlertLevel : uint8_t {
  INFO = 0,
  WARNING = 1,
  CRITICAL = 2,
};

enum class CommandAction : uint8_t {
  INVALID = 0,
  STAGE_SET = 1,
  SET_SPEED = 2,
  ALL_ON = 3,
  ALL_OFF = 4,
  EMERGENCY_STOP = 5,
  EMERGENCY_RESET = 6,
  SET_SETTINGS = 7,
  SET_DISPLAY = 8,
  SILENCE_BUZZER = 9,
  PING = 10,
  TEST_BUZZER = 11,
  RUN_DIAG = 12,
};

enum class DiagStatus : uint8_t {
  PASS = 0,
  WARN = 1,
  FAIL = 2,
};

enum class DiagSource : uint8_t {
  BOOT = 0,
  COMMAND = 1,
  SERIAL_CLI = 2,
};

struct DiagCheckItem {
  DiagStatus status = DiagStatus::WARN;
  char detail[48] = "Not run yet";
};

struct DiagReport {
  uint32_t seq = 0;
  uint64_t ts = 0;
  uint32_t uptimeMs = 0;
  DiagStatus overall = DiagStatus::WARN;
  DiagSource source = DiagSource::BOOT;
  uint32_t freeHeap = 0;
  char resetReason[16] = "UNKNOWN";
  uint32_t abnormalResets = 0;
  bool buzzerChirped = false;
  DiagCheckItem oled;
  DiagCheckItem dht11;
  DiagCheckItem mq2;
  DiagCheckItem nvs;
  DiagCheckItem network;
  DiagCheckItem memory;
  DiagCheckItem buzzer;
  DiagCheckItem waterLower;
  DiagCheckItem waterUpper;
  DiagCheckItem l298n;
  DiagCheckItem relays;
};

enum class BuzzerTestPattern : uint8_t {
  NONE = 0,
  GAS = 1,
  TEMP = 2,
  EMERGENCY = 3,
};

enum class CommandStatus : uint8_t {
  EXECUTED = 0,
  REJECTED = 1,
  EXPIRED = 2,
  DUPLICATE = 3,
  PARTIAL = 4,
};

enum class CommandError : uint8_t {
  NONE = 0,
  EMERGENCY_LOCKED = 1,
  SAFETY_LOCK_GAS = 2,
  SAFETY_LOCK_TEMP = 3,
  POWER_BUDGET_UNVERIFIED = 4,
  STAGE_NOT_ENABLED = 5,
  INVALID_COMMAND = 6,
  INVALID_PARAMS = 7,
  EXPIRED = 8,
  DUPLICATE = 9,
  CONFLICT_CONTROL_LEASE = 10,
  SENSOR_FAULT = 11,
  BAD_CONFIRMATION = 12,
  UNAUTHORIZED = 13,
  SAFE_MODE = 14,
  BUSY = 15,
};

// Settings from DATABASE_SCHEMA.md §2.8
struct SystemSettings {
  int32_t gasThresholdRaw = 1800;         // 200..4000
  int32_t gasHysteresisRaw = 150;         // 20..800
  int32_t gasWarmupS = 60;                // 0..600
  float tempThresholdC = 45.0f;           // 20..80
  float tempHysteresisC = 2.0f;           // 0.5..10
  int32_t telemetryIntervalMs = 3000;     // 2000..30000
  int32_t commandPollMs = 1500;           // 1000..10000
  int32_t failsafeTimeoutS = 30;          // 0 (admin only) or 10..600
  FailsafeAction failsafeAction = FailsafeAction::ALL_OFF;
  int32_t motorMaxRunS = 600;             // 10..3600
  bool autoShutdownOnGas = true;
  bool autoShutdownOnTemp = true;
  ConnectionMode connectionMode = ConnectionMode::HYBRID;
  int32_t controlLeaseS = 10;             // 0..60
  bool allowSimultaneousMotors = false;   // effective only if HW_POWER_BUDGET_VERIFIED==1
};

// Optional patch for SET_SETTINGS (hasX flags avoid ArduinoJson dependency in core logic)
struct SettingsPatch {
  bool hasGasThresholdRaw = false;
  int32_t gasThresholdRaw = 1800;
  bool hasGasHysteresisRaw = false;
  int32_t gasHysteresisRaw = 150;
  bool hasGasWarmupS = false;
  int32_t gasWarmupS = 60;
  bool hasTempThresholdC = false;
  float tempThresholdC = 45.0f;
  bool hasTempHysteresisC = false;
  float tempHysteresisC = 2.0f;
  bool hasTelemetryIntervalMs = false;
  int32_t telemetryIntervalMs = 3000;
  bool hasCommandPollMs = false;
  int32_t commandPollMs = 1500;
  bool hasFailsafeTimeoutS = false;
  int32_t failsafeTimeoutS = 30;
  bool hasFailsafeAction = false;
  FailsafeAction failsafeAction = FailsafeAction::ALL_OFF;
  bool hasMotorMaxRunS = false;
  int32_t motorMaxRunS = 600;
  bool hasAutoShutdownOnGas = false;
  bool autoShutdownOnGas = true;
  bool hasAutoShutdownOnTemp = false;
  bool autoShutdownOnTemp = true;
  bool hasConnectionMode = false;
  ConnectionMode connectionMode = ConnectionMode::HYBRID;
  bool hasControlLeaseS = false;
  int32_t controlLeaseS = 10;
  bool hasAllowSimultaneousMotors = false;
  bool allowSimultaneousMotors = false;
};

struct DisplayState {
  DisplayMode mode = DisplayMode::AUTO;
  char text[64] = "Welcome to LCIT";
  uint32_t durationS = 0;         // 0 = permanent, else 1..3600
  OledDriver driver = OledDriver::SH1106;
  uint8_t i2cAddress = 0;         // 0x3C or 0x3D; 0 if undetected
  bool detected = false;
  uint64_t appliedAt = 0;
  uint32_t appliedMonoMs = 0;     // internal expiry tracking
  uint32_t revision = 0;
};

struct GasReading {
  uint16_t raw = 0;
  float voltage = 0.0f;           // pin voltage (V)
  float sensorVoltage = 0.0f;     // divider-scaled sensor voltage (V)
  float pct = 0.0f;               // raw / 4095 * 100 (NOT ppm!)
  GasState state = GasState::WARMUP;
  int32_t threshold = 1800;
  uint32_t warmupLeftS = 0;
};

struct DhtReading {
  float tempC = 0.0f;
  float humidity = 0.0f;
  bool ok = false;
  DhtState state = DhtState::NORMAL;
  float tempThresholdC = 45.0f;
  uint32_t ageMs = 0;
};

struct TurbidityReading {
  float ntu = 80.0f;
  bool simulated = true;
  char source[16] = "SIMULATION";
};

struct WaterLevelReading {
  bool enabled = false;
  uint16_t lowerRaw = 0;
  uint16_t upperRaw = 0;
  uint16_t lowerOffRaw = 0;
  uint16_t upperOffRaw = 0;
  uint8_t lowerPct = 0;
  uint8_t upperPct = 0;
  WaterLevelState state = WaterLevelState::IDLE_WAIT;
  bool lockLow = false;
  bool lockOverflow = false;
  bool lowerFault = false;
  bool upperFault = false;
};

struct NetworkInfo {
  int32_t rssi = 0;
  ConnectionMode mode = ConnectionMode::HYBRID;
  char ip[20] = "0.0.0.0";
  bool cloud = false;
  bool wifi = false;
  bool apActive = false;
  CloudState cloudState = CloudState::DISCONNECTED;
};

struct ControlLeaseState {
  LeaseSource source = LeaseSource::NONE;
  char holder[40] = "";
  uint64_t untilMs = 0;           // UTC epoch ms (0 if none / unsynced)
  uint32_t expiresMonoMs = 0;     // internal monotonic deadline
  bool active = false;
};

struct ReportedState {
  uint32_t revision = 0;
  uint64_t ts = 0;
  bool stage1On = false;
  uint8_t stage1Speed = 70;
  uint8_t stage1RampPct = 0;
  bool stage3On = false;
  bool stage4On = false;
  uint8_t stage4Speed = 60;
  uint8_t stage4RampPct = 0;
  bool stage5On = false;
  bool emergency = false;
  SafetyLock safetyLock = SafetyLock::NONE;
  bool powerBudgetVerified = false;
  bool buzzerSilenced = false;
  uint32_t buzzerSilenceLeftS = 0;
  BuzzerTestPattern buzzerTestPattern = BuzzerTestPattern::NONE;
  ControlLeaseState controlLease;
};

struct EmergencyState {
  bool latched = false;
  EmergencyCause cause = EmergencyCause::NONE;
  char reason[84] = "";
  char by[40] = "";
  uint64_t since = 0;
  char resetBy[40] = "";
  uint64_t resetAt = 0;
};

struct AlertRecord {
  AlertType type = AlertType::GAS_HIGH;
  bool active = false;
  AlertLevel level = AlertLevel::INFO;
  char message[96] = "";
  float value = 0.0f;
  uint64_t since = 0;
  uint64_t clearedAt = 0;
};

struct HeartbeatData {
  uint32_t seq = 0;
  uint32_t uptimeMs = 0;
  uint64_t ts = 0;
  bool online = false;
  ConnectionMode mode = ConnectionMode::HYBRID;
  int32_t rssi = 0;
};

struct CommandInput {
  char commandId[32] = "";
  char deviceId[40] = "";
  char sender[40] = "";
  char senderRole[16] = "operator";
  char source[12] = "";           // "cloud" or "local"
  CommandAction action = CommandAction::INVALID;
  char rawAction[28] = "";
  uint64_t createdAt = 0;         // epoch ms
  uint32_t ttlMs = 0;             // 3000..60000
  uint64_t firstSeenMonoMs = 0;   // monotonic ms when received by device
  uint32_t receivedMonoMs = 0;
  uint64_t receivedEpochMs = 0;
  int32_t priority = 0;           // 0 normal, 10 EMERGENCY_STOP
  bool schemaValid = true;
  bool fromLocal = false;

  // Typed parameters per action
  bool hasStage = false;
  int32_t stage = 0;
  bool hasOn = false;
  bool on = false;
  bool hasSpeed = false;
  int32_t speed = 0;
  char reason[84] = "";
  char confirm[32] = "";
  SettingsPatch settingsPatch;
  bool hasSettingsError = false;
  bool hasDisplayMode = false;
  DisplayMode displayMode = DisplayMode::AUTO;
  bool hasDisplayText = false;
  char displayText[64] = "";
  bool hasDisplayDuration = false;
  int32_t displayDurationS = 0;
  bool hasDisplayDriver = false;
  OledDriver displayDriver = OledDriver::SH1106;
  bool hasDurationS = false;
  int32_t durationS = 0;
  bool hasBuzzerTestPattern = false;
  bool buzzerTestStop = false;
  BuzzerTestPattern buzzerTestPattern = BuzzerTestPattern::NONE;
  bool hasChirpBuzzer = false;
  bool chirpBuzzer = false;
};

struct CommandAck {
  char commandId[32] = "";
  char action[28] = "";
  char source[12] = "";
  char sender[40] = "";
  CommandStatus status = CommandStatus::REJECTED;
  char result[96] = "";
  CommandError error = CommandError::NONE;
  uint32_t revision = 0;
  uint64_t receivedAt = 0;
  uint64_t executedAt = 0;
  bool mirrorToCloud = false;
};

struct TelemetrySnapshot {
  uint32_t seq = 0;
  uint64_t ts = 0;
  uint32_t uptimeMs = 0;
  GasReading gas;
  DhtReading dht;
  TurbidityReading turbidity;
  WaterLevelReading waterLevel;
  NetworkInfo net;
  uint32_t heap = 0;
  ReportedState reported;
  SystemSettings settings;
  DisplayState display;
  EmergencyState emergency;
  AlertRecord alerts[static_cast<size_t>(AlertType::COUNT)];
  HeartbeatData heartbeat;
  DiagReport diag;
  bool safeMode = false;
  bool ntpSynced = false;
  bool buzzerSilenced = false;
  uint32_t buzzerSilenceLeftS = 0;
};

struct PairingRecord {
  bool used = false;
  char pairId[12] = "";
  char sessionKey[65] = "";       // 64 lowercase hex chars + NUL
  char clientName[36] = "";
  uint64_t counter = 0;
  uint32_t createdOrder = 0;
};

// Enum string conversions (matching DATABASE_SCHEMA.md exactly)
inline const char* toString(ConnectionMode m) {
  switch (m) {
    case ConnectionMode::CLOUD: return "CLOUD";
    case ConnectionMode::LOCAL: return "LOCAL";
    case ConnectionMode::HYBRID: return "HYBRID";
  }
  return "HYBRID";
}

inline const char* toString(FailsafeAction a) {
  return a == FailsafeAction::MOTORS_OFF ? "MOTORS_OFF" : "ALL_OFF";
}

inline const char* toString(GasState s) {
  switch (s) {
    case GasState::WARMUP: return "WARMUP";
    case GasState::NORMAL: return "NORMAL";
    case GasState::ALARM: return "ALARM";
    case GasState::FAULT: return "FAULT";
  }
  return "WARMUP";
}

inline const char* toString(DhtState s) {
  switch (s) {
    case DhtState::NORMAL: return "NORMAL";
    case DhtState::ALARM: return "ALARM";
    case DhtState::FAULT: return "FAULT";
  }
  return "NORMAL";
}

inline const char* toString(WaterLevelState s) {
  switch (s) {
    case WaterLevelState::IDLE_WAIT: return "IDLE_WAIT";
    case WaterLevelState::PUMPING: return "PUMPING";
    case WaterLevelState::DRAIN_WAIT: return "DRAIN_WAIT";
    case WaterLevelState::LOCK_LOW_WATER: return "LOCK_LOW_WATER";
    case WaterLevelState::LOCK_OVERFLOW: return "LOCK_OVERFLOW";
  }
  return "IDLE_WAIT";
}

inline const char* toString(CloudState s) {
  switch (s) {
    case CloudState::DISCONNECTED: return "DISCONNECTED";
    case CloudState::CONNECTING: return "CONNECTING";
    case CloudState::AUTHENTICATING: return "AUTHENTICATING";
    case CloudState::ONLINE: return "ONLINE";
    case CloudState::AUTH_FAILED: return "AUTH_FAILED";
    case CloudState::BACKOFF: return "BACKOFF";
  }
  return "DISCONNECTED";
}

inline const char* toString(SafetyLock s) {
  switch (s) {
    case SafetyLock::NONE: return "NONE";
    case SafetyLock::EMERGENCY: return "EMERGENCY";
    case SafetyLock::GAS: return "GAS";
    case SafetyLock::TEMP: return "TEMP";
    case SafetyLock::SAFE_MODE: return "SAFE_MODE";
  }
  return "NONE";
}

inline const char* toString(EmergencyCause c) {
  switch (c) {
    case EmergencyCause::NONE: return "";
    case EmergencyCause::REMOTE: return "REMOTE";
    case EmergencyCause::LOCAL: return "LOCAL";
    case EmergencyCause::GAS: return "GAS";
    case EmergencyCause::TEMP: return "TEMP";
    case EmergencyCause::FAILSAFE: return "FAILSAFE";
    case EmergencyCause::BOOT_SAFE_MODE: return "BOOT_SAFE_MODE";
  }
  return "";
}

inline const char* toString(LeaseSource s) {
  switch (s) {
    case LeaseSource::CLOUD: return "cloud";
    case LeaseSource::LOCAL: return "local";
    case LeaseSource::NONE: return "none";
  }
  return "none";
}

inline const char* toString(DisplayMode m) {
  switch (m) {
    case DisplayMode::AUTO: return "AUTO";
    case DisplayMode::LOGO: return "LOGO";
    case DisplayMode::DEVELOPER: return "DEVELOPER";
    case DisplayMode::TELEMETRY: return "TELEMETRY";
    case DisplayMode::CUSTOM: return "CUSTOM";
    case DisplayMode::ALERTS: return "ALERTS";
    case DisplayMode::TEAM: return "TEAM";
    case DisplayMode::EYES: return "EYES";
  }
  return "AUTO";
}

inline const char* toString(OledDriver d) {
  return d == OledDriver::SSD1306 ? "SSD1306" : "SH1106";
}

inline const char* toString(AlertType t) {
  switch (t) {
    case AlertType::GAS_HIGH: return "GAS_HIGH";
    case AlertType::TEMP_HIGH: return "TEMP_HIGH";
    case AlertType::GAS_SENSOR_FAULT: return "GAS_SENSOR_FAULT";
    case AlertType::DHT_FAULT: return "DHT_FAULT";
    case AlertType::EMERGENCY_STOP: return "EMERGENCY_STOP";
    case AlertType::FAILSAFE: return "FAILSAFE";
    case AlertType::MOTOR_TIMEOUT: return "MOTOR_TIMEOUT";
    case AlertType::SAFE_MODE: return "SAFE_MODE";
    case AlertType::COUNT: return "UNKNOWN";
  }
  return "UNKNOWN";
}

inline const char* toString(AlertLevel l) {
  switch (l) {
    case AlertLevel::INFO: return "INFO";
    case AlertLevel::WARNING: return "WARNING";
    case AlertLevel::CRITICAL: return "CRITICAL";
  }
  return "INFO";
}

inline const char* toString(CommandAction a) {
  switch (a) {
    case CommandAction::STAGE_SET: return "STAGE_SET";
    case CommandAction::SET_SPEED: return "SET_SPEED";
    case CommandAction::ALL_ON: return "ALL_ON";
    case CommandAction::ALL_OFF: return "ALL_OFF";
    case CommandAction::EMERGENCY_STOP: return "EMERGENCY_STOP";
    case CommandAction::EMERGENCY_RESET: return "EMERGENCY_RESET";
    case CommandAction::SET_SETTINGS: return "SET_SETTINGS";
    case CommandAction::SET_DISPLAY: return "SET_DISPLAY";
    case CommandAction::SILENCE_BUZZER: return "SILENCE_BUZZER";
    case CommandAction::PING: return "PING";
    case CommandAction::TEST_BUZZER: return "TEST_BUZZER";
    case CommandAction::RUN_DIAG: return "RUN_DIAG";
    case CommandAction::INVALID: return "INVALID";
  }
  return "INVALID";
}

inline const char* toString(DiagStatus s) {
  switch (s) {
    case DiagStatus::PASS: return "PASS";
    case DiagStatus::WARN: return "WARN";
    case DiagStatus::FAIL: return "FAIL";
  }
  return "WARN";
}

inline const char* toString(DiagSource s) {
  switch (s) {
    case DiagSource::BOOT: return "BOOT";
    case DiagSource::COMMAND: return "COMMAND";
    case DiagSource::SERIAL_CLI: return "SERIAL";
  }
  return "BOOT";
}

inline const char* toString(BuzzerTestPattern p) {
  switch (p) {
    case BuzzerTestPattern::GAS: return "GAS";
    case BuzzerTestPattern::TEMP: return "TEMP";
    case BuzzerTestPattern::EMERGENCY: return "EMERGENCY";
    case BuzzerTestPattern::NONE: return "NONE";
  }
  return "NONE";
}

inline const char* toString(CommandStatus s) {
  switch (s) {
    case CommandStatus::EXECUTED: return "EXECUTED";
    case CommandStatus::REJECTED: return "REJECTED";
    case CommandStatus::EXPIRED: return "EXPIRED";
    case CommandStatus::DUPLICATE: return "DUPLICATE";
    case CommandStatus::PARTIAL: return "PARTIAL";
  }
  return "REJECTED";
}

inline const char* toString(CommandError e) {
  switch (e) {
    case CommandError::NONE: return "NONE";
    case CommandError::EMERGENCY_LOCKED: return "EMERGENCY_LOCKED";
    case CommandError::SAFETY_LOCK_GAS: return "SAFETY_LOCK_GAS";
    case CommandError::SAFETY_LOCK_TEMP: return "SAFETY_LOCK_TEMP";
    case CommandError::POWER_BUDGET_UNVERIFIED: return "POWER_BUDGET_UNVERIFIED";
    case CommandError::STAGE_NOT_ENABLED: return "STAGE_NOT_ENABLED";
    case CommandError::INVALID_COMMAND: return "INVALID_COMMAND";
    case CommandError::INVALID_PARAMS: return "INVALID_PARAMS";
    case CommandError::EXPIRED: return "EXPIRED";
    case CommandError::DUPLICATE: return "DUPLICATE";
    case CommandError::CONFLICT_CONTROL_LEASE: return "CONFLICT_CONTROL_LEASE";
    case CommandError::SENSOR_FAULT: return "SENSOR_FAULT";
    case CommandError::BAD_CONFIRMATION: return "BAD_CONFIRMATION";
    case CommandError::UNAUTHORIZED: return "UNAUTHORIZED";
    case CommandError::SAFE_MODE: return "SAFE_MODE";
    case CommandError::BUSY: return "BUSY";
  }
  return "INVALID_COMMAND";
}

inline CommandAction parseCommandAction(const char* s) {
  if (!s) return CommandAction::INVALID;
  auto eq = [](const char* a, const char* b) {
    while (*a && *b) {
      if (*a++ != *b++) return false;
    }
    return *a == *b;
  };
  if (eq(s, "STAGE_SET")) return CommandAction::STAGE_SET;
  if (eq(s, "SET_SPEED")) return CommandAction::SET_SPEED;
  if (eq(s, "ALL_ON")) return CommandAction::ALL_ON;
  if (eq(s, "ALL_OFF")) return CommandAction::ALL_OFF;
  if (eq(s, "EMERGENCY_STOP")) return CommandAction::EMERGENCY_STOP;
  if (eq(s, "EMERGENCY_RESET")) return CommandAction::EMERGENCY_RESET;
  if (eq(s, "SET_SETTINGS")) return CommandAction::SET_SETTINGS;
  if (eq(s, "SET_DISPLAY")) return CommandAction::SET_DISPLAY;
  if (eq(s, "SILENCE_BUZZER")) return CommandAction::SILENCE_BUZZER;
  if (eq(s, "PING")) return CommandAction::PING;
  if (eq(s, "TEST_BUZZER")) return CommandAction::TEST_BUZZER;
  if (eq(s, "RUN_DIAG")) return CommandAction::RUN_DIAG;
  return CommandAction::INVALID;
}

inline bool parseBuzzerTestPattern(const char* s, BuzzerTestPattern& out,
                                   bool& outIsStop) {
  outIsStop = false;
  if (!s) return false;
  auto eq = [](const char* a, const char* b) {
    while (*a && *b) {
      if (*a++ != *b++) return false;
    }
    return *a == *b;
  };
  if (eq(s, "GAS")) { out = BuzzerTestPattern::GAS; return true; }
  if (eq(s, "TEMP")) { out = BuzzerTestPattern::TEMP; return true; }
  if (eq(s, "EMERGENCY")) { out = BuzzerTestPattern::EMERGENCY; return true; }
  if (eq(s, "STOP")) { out = BuzzerTestPattern::NONE; outIsStop = true; return true; }
  return false;
}

inline bool parseConnectionMode(const char* s, ConnectionMode& out) {
  if (!s) return false;
  auto eq = [](const char* a, const char* b) {
    while (*a && *b) {
      if (*a++ != *b++) return false;
    }
    return *a == *b;
  };
  if (eq(s, "CLOUD")) { out = ConnectionMode::CLOUD; return true; }
  if (eq(s, "LOCAL")) { out = ConnectionMode::LOCAL; return true; }
  if (eq(s, "HYBRID")) { out = ConnectionMode::HYBRID; return true; }
  return false;
}

inline bool parseFailsafeAction(const char* s, FailsafeAction& out) {
  if (!s) return false;
  auto eq = [](const char* a, const char* b) {
    while (*a && *b) {
      if (*a++ != *b++) return false;
    }
    return *a == *b;
  };
  if (eq(s, "ALL_OFF")) { out = FailsafeAction::ALL_OFF; return true; }
  if (eq(s, "MOTORS_OFF")) { out = FailsafeAction::MOTORS_OFF; return true; }
  return false;
}

inline bool parseDisplayMode(const char* s, DisplayMode& out) {
  if (!s) return false;
  auto eq = [](const char* a, const char* b) {
    while (*a && *b) {
      if (*a++ != *b++) return false;
    }
    return *a == *b;
  };
  if (eq(s, "AUTO")) { out = DisplayMode::AUTO; return true; }
  if (eq(s, "LOGO")) { out = DisplayMode::LOGO; return true; }
  if (eq(s, "DEVELOPER")) { out = DisplayMode::DEVELOPER; return true; }
  if (eq(s, "TELEMETRY")) { out = DisplayMode::TELEMETRY; return true; }
  if (eq(s, "CUSTOM")) { out = DisplayMode::CUSTOM; return true; }
  if (eq(s, "ALERTS")) { out = DisplayMode::ALERTS; return true; }
  if (eq(s, "TEAM")) { out = DisplayMode::TEAM; return true; }
  if (eq(s, "EYES")) { out = DisplayMode::EYES; return true; }
  return false;
}

inline bool parseOledDriver(const char* s, OledDriver& out) {
  if (!s) return false;
  auto eq = [](const char* a, const char* b) {
    while (*a && *b) {
      if (*a++ != *b++) return false;
    }
    return *a == *b;
  };
  if (eq(s, "SH1106")) { out = OledDriver::SH1106; return true; }
  if (eq(s, "SSD1306")) { out = OledDriver::SSD1306; return true; }
  return false;
}

}  // namespace w2w
