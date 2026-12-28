#pragma once
#include <stdint.h>

namespace w2w {

class RelayChannel {
 public:
  RelayChannel(const char* name, uint8_t pin);

  void begin();
  // Returns true if state applied/already matched; false if skipped by anti-chatter hold.
  bool set(bool on, uint32_t nowMonoMs);
  void forceOff(uint32_t nowMonoMs);
  bool isOn() const { return on_; }

 private:
  void writePin(bool on);

  const char* name_;
  uint8_t pin_;
  bool on_ = false;
  uint32_t lastSwitchMs_ = 0;
};

class RelayManager {
 public:
  RelayManager();

  void begin();
  void allOff(uint32_t nowMonoMs);

  RelayChannel& pump() { return pump_; }       // Stage 3
  RelayChannel& heatLed() { return heatLed_; } // Stage 5 (simulation LED only)
  const RelayChannel& pump() const { return pump_; }
  const RelayChannel& heatLed() const { return heatLed_; }

 private:
  RelayChannel pump_;
  RelayChannel heatLed_;
};

}  // namespace w2w
