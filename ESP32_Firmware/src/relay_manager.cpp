#include "relay_manager.h"

#include <Arduino.h>

#include "config.h"
#include "pins.h"

namespace w2w {

RelayChannel::RelayChannel(const char* name, uint8_t pin)
    : name_(name), pin_(pin) {}

void RelayChannel::writePin(bool on) {
  digitalWrite(pin_, on ? kRelayOnLevel : kRelayOffLevel);
}

void RelayChannel::begin() {
  writePin(false);
  pinMode(pin_, OUTPUT);
  writePin(false);
  on_ = false;
  lastSwitchMs_ = millis();
}

bool RelayChannel::set(bool on, uint32_t nowMonoMs) {
  if (on == on_) return true;
  if (on && static_cast<uint32_t>(nowMonoMs - lastSwitchMs_) <
                RELAY_MIN_SWITCH_INTERVAL_MS) {
    // Allow brief anti-chatter delay skip only for rapid re-ON.
    Serial.printf("[RELAY] %s anti-chatter hold skipped ON\n", name_);
    return false;
  }
  writePin(on);
  on_ = on;
  lastSwitchMs_ = nowMonoMs;
  Serial.printf("[RELAY] %s %s (GPIO%u=%u)\n", name_, on ? "ON" : "OFF", pin_,
                on ? kRelayOnLevel : kRelayOffLevel);
  return true;
}

void RelayChannel::forceOff(uint32_t nowMonoMs) {
  writePin(false);
  if (on_) lastSwitchMs_ = nowMonoMs;
  on_ = false;
}

RelayManager::RelayManager()
    : pump_("Stage3_Pump", Pins::RELAY_IN1),
      heatLed_("Stage5_HeatSimLED", Pins::RELAY_IN2) {}

void RelayManager::begin() {
  pump_.begin();
  heatLed_.begin();
}

void RelayManager::allOff(uint32_t nowMonoMs) {
  pump_.forceOff(nowMonoMs);
  heatLed_.forceOff(nowMonoMs);
}

}  // namespace w2w
