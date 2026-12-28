#include "safety_manager.h"

#include <Arduino.h>
#include <esp_system.h>
#include <stdio.h>

#include "config.h"

namespace w2w {

RTC_NOINIT_ATTR static BootCrashState gBootCrashState;

namespace {
const char* mapResetReason(esp_reset_reason_t r, bool& abnormal) {
  abnormal = false;
  switch (r) {
    case ESP_RST_POWERON: return "POWERON";
    case ESP_RST_EXT: return "EXT";
    case ESP_RST_SW: return "SW";
    case ESP_RST_PANIC: abnormal = true; return "PANIC";
    case ESP_RST_INT_WDT: abnormal = true; return "INT_WDT";
    case ESP_RST_TASK_WDT: abnormal = true; return "TASK_WDT";
    case ESP_RST_WDT: abnormal = true; return "WDT";
    case ESP_RST_DEEPSLEEP: return "DEEPSLEEP";
    case ESP_RST_BROWNOUT: abnormal = true; return "BROWNOUT";
    case ESP_RST_SDIO: return "SDIO";
    default: return "UNKNOWN";
  }
}
}  // namespace

bool SafetyManager::beginBootCheck(uint64_t nowEpochMs, SharedState& shared) {
  logic_.reset();
  for (size_t i = 0; i < static_cast<size_t>(AlertType::COUNT); ++i) {
    alerts_[i] = AlertRecord{};
    alerts_[i].type = static_cast<AlertType>(i);
  }
  historyHead_ = 0;
  historyCount_ = 0;

  bool abnormal = false;
  esp_reset_reason_t r = esp_reset_reason();
  resetReasonStr_ = mapResetReason(r, abnormal);

  const bool enterSafe = evaluateBootCrashLoop(
      gBootCrashState, abnormal, static_cast<uint32_t>(r),
      SAFE_MODE_RESET_THRESHOLD, SAFE_MODE_WINDOW_S);

  Serial.printf("[BOOT] Reset reason=%s abnormalCount=%lu safeMode=%s\n",
                resetReasonStr_,
                static_cast<unsigned long>(gBootCrashState.abnormalCount),
                enterSafe ? "YES" : "NO");

  if (enterSafe) {
    logic_.enterBootSafeMode(nowEpochMs);
    raiseOrUpdateAlert(AlertType::SAFE_MODE, AlertLevel::CRITICAL,
                       "Crash-loop detected (>=3 resets in 60s); actuators locked",
                       static_cast<float>(gBootCrashState.abnormalCount),
                       nowEpochMs, shared);
    shared.markEmergencyDirty();
  }
  return enterSafe;
}

void SafetyManager::tickBootStability(uint32_t uptimeS) {
  if (stabilityCleared_) return;
  if (uptimeS != lastRecordedUptimeS_) {
    lastRecordedUptimeS_ = uptimeS;
    if (!logic_.isSafeMode() && uptimeS >= SAFE_MODE_WINDOW_S) {
      clearBootCrashState(gBootCrashState);
      stabilityCleared_ = true;
    } else {
      recordBootUptime(gBootCrashState, uptimeS);
    }
  }
}

void SafetyManager::raiseOrUpdateAlert(AlertType type, AlertLevel level,
                                       const char* msg, float value,
                                       uint64_t nowEpochMs,
                                       SharedState& shared) {
  AlertRecord& a = alerts_[static_cast<size_t>(type)];
  const bool wasActive = a.active;
  a.type = type;
  a.active = true;
  a.level = level;
  copyStr(a.message, sizeof(a.message), msg);
  a.value = value;
  if (!wasActive) {
    a.since = nowEpochMs;
    a.clearedAt = 0;
    shared.markAlertDirty(type);
    shared.pushAlertLogEvent(a);
    recordHistory(a);
  }
}

void SafetyManager::clearAlert(AlertType type, uint64_t nowEpochMs,
                               SharedState& shared) {
  AlertRecord& a = alerts_[static_cast<size_t>(type)];
  if (!a.active) return;
  a.active = false;
  a.clearedAt = nowEpochMs;
  shared.markAlertDirty(type);
  shared.pushAlertLogEvent(a);
  recordHistory(a);
}

void SafetyManager::recordHistory(const AlertRecord& rec) {
  history_[historyHead_] = rec;
  historyHead_ = (historyHead_ + 1) % kLocalAlertHistoryCap;
  if (historyCount_ < kLocalAlertHistoryCap) {
    ++historyCount_;
  }
}

SafetyEvents SafetyManager::evaluate(bool gasAlarm, bool tempAlarm,
                                     bool gasFault, bool dhtFault,
                                     uint16_t gasRaw, float tempC,
                                     uint32_t nowMonoMs, uint64_t nowEpochMs,
                                     const SystemSettings& settings,
                                     SharedState& shared) {
  SafetyEvents ev = logic_.evaluate(gasAlarm, tempAlarm, gasFault, dhtFault,
                                    nowMonoMs, nowEpochMs, settings);

  char msg[96];
  if (gasAlarm) {
    snprintf(msg, sizeof(msg), "MQ-2 raw %u >= %ld", gasRaw,
             static_cast<long>(settings.gasThresholdRaw));
    raiseOrUpdateAlert(AlertType::GAS_HIGH, AlertLevel::CRITICAL, msg,
                       static_cast<float>(gasRaw), nowEpochMs, shared);
  } else {
    clearAlert(AlertType::GAS_HIGH, nowEpochMs, shared);
  }

  if (tempAlarm) {
    snprintf(msg, sizeof(msg), "Temp %.1fC >= %.1fC", tempC,
             settings.tempThresholdC);
    raiseOrUpdateAlert(AlertType::TEMP_HIGH, AlertLevel::CRITICAL, msg, tempC,
                       nowEpochMs, shared);
  } else {
    clearAlert(AlertType::TEMP_HIGH, nowEpochMs, shared);
  }

  if (gasFault) {
    snprintf(msg, sizeof(msg), "MQ-2 sensor stuck/disconnected (raw %u)", gasRaw);
    raiseOrUpdateAlert(AlertType::GAS_SENSOR_FAULT, AlertLevel::WARNING, msg,
                       static_cast<float>(gasRaw), nowEpochMs, shared);
  } else {
    clearAlert(AlertType::GAS_SENSOR_FAULT, nowEpochMs, shared);
  }

  if (dhtFault) {
    raiseOrUpdateAlert(AlertType::DHT_FAULT, AlertLevel::WARNING,
                       "DHT11 read fault (3+ consecutive NaN)", 0.0f,
                       nowEpochMs, shared);
  } else {
    clearAlert(AlertType::DHT_FAULT, nowEpochMs, shared);
  }

  if (ev.newlyLatchedEmergency) {
    raiseOrUpdateAlert(AlertType::EMERGENCY_STOP, AlertLevel::CRITICAL,
                       ev.reason, 1.0f, nowEpochMs, shared);
    shared.markEmergencyDirty();
    shared.markReportedDirty();
  }

  if (ev.failsafeTriggered) {
    snprintf(msg, sizeof(msg), "Comm lost >%lds -> %s",
             static_cast<long>(settings.failsafeTimeoutS),
             toString(settings.failsafeAction));
    raiseOrUpdateAlert(AlertType::FAILSAFE, AlertLevel::WARNING, msg,
                       static_cast<float>(settings.failsafeTimeoutS),
                       nowEpochMs, shared);
    shared.markReportedDirty();
  } else if (!logic_.isFailsafeActive() &&
             alerts_[static_cast<size_t>(AlertType::FAILSAFE)].active) {
    // Clear active alert on communication recovery; record remains in history
    // and outputs are NEVER restarted automatically.
    clearAlert(AlertType::FAILSAFE, nowEpochMs, shared);
  }

  return ev;
}

void SafetyManager::copyAlertsTo(
    AlertRecord dst[static_cast<size_t>(AlertType::COUNT)]) const {
  for (size_t i = 0; i < static_cast<size_t>(AlertType::COUNT); ++i) {
    dst[i] = alerts_[i];
  }
}

size_t SafetyManager::copyAlertHistoryTo(AlertRecord* dst,
                                         size_t maxCount) const {
  if (!dst || maxCount == 0) return 0;
  const size_t n = historyCount_ < maxCount ? historyCount_ : maxCount;
  for (size_t i = 0; i < n; ++i) {
    const size_t idx =
        (historyHead_ + kLocalAlertHistoryCap - 1 - i) % kLocalAlertHistoryCap;
    dst[i] = history_[idx];
  }
  return n;
}

uint32_t SafetyManager::abnormalResetCount() const {
  return gBootCrashState.abnormalCount;
}

}  // namespace w2w
