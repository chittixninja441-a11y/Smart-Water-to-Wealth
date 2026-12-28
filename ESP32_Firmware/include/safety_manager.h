#pragma once
#include <stdint.h>

#include "protocol_logic.h"
#include "telemetry_snapshot.h"

namespace w2w {

class SafetyManager {
 public:
  // Checks RTC_NOINIT_ATTR crash-loop counter; returns true if SAFE_MODE entered.
  bool beginBootCheck(uint64_t nowEpochMs, SharedState& shared);
  void tickBootStability(uint32_t uptimeS);

  void raiseOrUpdateAlert(AlertType type, AlertLevel level, const char* msg,
                          float value, uint64_t nowEpochMs, SharedState& shared);
  void clearAlert(AlertType type, uint64_t nowEpochMs, SharedState& shared);

  SafetyEvents evaluate(bool gasAlarm, bool tempAlarm, bool gasFault,
                        bool dhtFault, uint16_t gasRaw, float tempC,
                        uint32_t nowMonoMs, uint64_t nowEpochMs,
                        const SystemSettings& settings, SharedState& shared);

  SafetyLogic& logic() { return logic_; }
  const SafetyLogic& logic() const { return logic_; }
  const AlertRecord& alert(AlertType type) const {
    return alerts_[static_cast<size_t>(type)];
  }
  void copyAlertsTo(AlertRecord dst[static_cast<size_t>(AlertType::COUNT)]) const;
  // Copies recent alert transitions (newest first) for Local LAN /api/status.
  size_t copyAlertHistoryTo(AlertRecord* dst, size_t maxCount) const;

  const char* resetReasonStr() const { return resetReasonStr_; }
  uint32_t abnormalResetCount() const;

 private:
  static constexpr size_t kLocalAlertHistoryCap = 20;
  void recordHistory(const AlertRecord& rec);

  SafetyLogic logic_;
  AlertRecord alerts_[static_cast<size_t>(AlertType::COUNT)]{};
  AlertRecord history_[kLocalAlertHistoryCap]{};
  size_t historyHead_ = 0;
  size_t historyCount_ = 0;
  const char* resetReasonStr_ = "UNKNOWN";
  bool stabilityCleared_ = false;
  uint32_t lastRecordedUptimeS_ = 0;
};

}  // namespace w2w
