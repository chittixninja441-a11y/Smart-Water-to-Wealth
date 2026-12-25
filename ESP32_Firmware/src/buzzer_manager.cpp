#include "buzzer_manager.h"

#include <Arduino.h>

#include "config.h"
#include "pins.h"

namespace w2w {

namespace {
// Alternating ON/OFF durations in milliseconds.
constexpr uint32_t kStartupMs = 60u;
constexpr uint32_t kGasSteps[] = {100u, 100u};
constexpr uint32_t kTempSteps[] = {600u, 400u, 600u, 400u};  // double pulse / 2 s
constexpr uint32_t kEmergencySteps[] = {120u, 120u, 120u, 120u, 120u, 2400u};  // triple / 3 s
constexpr uint32_t kFaultSteps[] = {80u, 7920u};  // single 80 ms chirp / 8 s
}  // namespace

void BuzzerManager::writePin(bool on) {
  outputOn_ = on;
  digitalWrite(Pins::BUZZER, on ? kBuzzerOnLevel : kBuzzerOffLevel);
}

void BuzzerManager::begin() {
  writePin(false);
  pinMode(Pins::BUZZER, OUTPUT);
  writePin(false);
  pattern_ = BuzzerPattern::NONE;
  startupActive_ = false;
  silenced_ = false;
  stepIndex_ = 0;
}

void BuzzerManager::playStartup(uint32_t nowMonoMs) {
  startupActive_ = true;
  startupStartMs_ = nowMonoMs;
  writePin(true);
}

void BuzzerManager::setPattern(BuzzerPattern p, uint32_t nowMonoMs) {
  if (p == pattern_) return;
  pattern_ = p;
  stepIndex_ = 0;
  patternStartMs_ = nowMonoMs;
  if (!startupActive_) {
    if (p == BuzzerPattern::NONE || isSilenced(nowMonoMs)) {
      writePin(false);
    } else {
      writePin(true);
    }
  }
}

void BuzzerManager::silence(uint32_t durationS, uint32_t nowMonoMs) {
  if (durationS < 10u) durationS = 10u;
  if (durationS > 300u) durationS = 300u;
  silenced_ = true;
  silenceUntilMs_ = nowMonoMs + durationS * 1000u;
  if (!startupActive_) {
    writePin(false);
  }
}

void BuzzerManager::clearSilence() {
  silenced_ = false;
  silenceUntilMs_ = 0;
}

bool BuzzerManager::isSilenced(uint32_t nowMonoMs) const {
  if (!silenced_) return false;
  return static_cast<int32_t>(nowMonoMs - silenceUntilMs_) < 0;
}

uint32_t BuzzerManager::silenceLeftS(uint32_t nowMonoMs) const {
  if (!isSilenced(nowMonoMs)) return 0;
  const uint32_t remMs = static_cast<uint32_t>(silenceUntilMs_ - nowMonoMs);
  return (remMs + 999u) / 1000u;
}

void BuzzerManager::update(uint32_t nowMonoMs) {
  if (silenced_ && static_cast<int32_t>(nowMonoMs - silenceUntilMs_) >= 0) {
    silenced_ = false;
  }

  if (startupActive_) {
    const int32_t el = static_cast<int32_t>(nowMonoMs - startupStartMs_);
    if (el >= static_cast<int32_t>(kStartupMs)) {
      startupActive_ = false;
      patternStartMs_ = nowMonoMs;
      stepIndex_ = 0;
      writePin(pattern_ != BuzzerPattern::NONE && !silenced_);
    }
    return;
  }

  if (pattern_ == BuzzerPattern::NONE || silenced_) {
    if (outputOn_) writePin(false);
    return;
  }

  const uint32_t* steps = nullptr;
  uint8_t stepCount = 0;
  switch (pattern_) {
    case BuzzerPattern::GAS:
      steps = kGasSteps;
      stepCount = sizeof(kGasSteps) / sizeof(kGasSteps[0]);
      break;
    case BuzzerPattern::TEMP:
      steps = kTempSteps;
      stepCount = sizeof(kTempSteps) / sizeof(kTempSteps[0]);
      break;
    case BuzzerPattern::EMERGENCY:
      steps = kEmergencySteps;
      stepCount = sizeof(kEmergencySteps) / sizeof(kEmergencySteps[0]);
      break;
    case BuzzerPattern::FAULT:
      steps = kFaultSteps;
      stepCount = sizeof(kFaultSteps) / sizeof(kFaultSteps[0]);
      break;
    case BuzzerPattern::NONE:
      return;
  }

  const uint32_t dur = steps[stepIndex_];
  const int32_t el = static_cast<int32_t>(nowMonoMs - patternStartMs_);
  if (el >= static_cast<int32_t>(dur)) {
    patternStartMs_ = nowMonoMs;
    stepIndex_ = static_cast<uint8_t>((stepIndex_ + 1) % stepCount);
    writePin((stepIndex_ % 2) == 0);
  }
}

}  // namespace w2w
