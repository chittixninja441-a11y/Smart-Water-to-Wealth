#pragma once
#include <stdint.h>

#include "config_manager.h"
#include "types.h"

namespace w2w {

class WifiManager {
 public:
  void begin(const ConfigManager& cfg, ConnectionMode mode);
  void update(uint32_t nowMonoMs, ConnectionMode mode,
              const WifiCredentials& creds);

  bool staConnected() const { return staConnected_; }
  bool apActive() const { return apActive_; }
  int32_t rssi() const;
  void ipString(char* out, size_t outSize) const;
  const char* apSsid() const { return apSsid_; }

  bool ntpSynced() const { return ntpSynced_; }
  uint64_t nowEpochMs() const;
  uint64_t bootEpochMs() const { return bootEpochMs_; }

 private:
  void startAp(const char* password);
  void stopAp();
  void startStaAttempt(const WifiCredentials& creds, uint32_t nowMonoMs);
  void checkNtp();

  char apSsid_[24] = "W2W-Setup-0000";
  char apPass_[65] = "";
  bool apActive_ = false;
  bool staConnected_ = false;
  bool staConnecting_ = false;
  bool staFailedOnce_ = false;
  uint32_t lastAttemptMs_ = 0;
  uint32_t lastApAttemptMs_ = 0;
  bool apTriedOnce_ = false;
  uint32_t backoffMs_ = 12000u;
  bool ntpStarted_ = false;
  bool ntpSynced_ = false;
  uint64_t bootEpochMs_ = 0;
};

}  // namespace w2w
