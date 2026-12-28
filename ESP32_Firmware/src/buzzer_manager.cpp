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
constexpr uint32_t kThankYouSteps[] = {55u, 65u, 55u, 65u, 85u};  // tin-tin-tin
constexpr uint32_t kMaxTestDurationMs = 5000u;
}  // namespace

bool BuzzerManager::isRealAlarmPattern(BuzzerPattern p) {
  return p == BuzzerPattern::GAS || p == BuzzerPattern::TEMP ||
         p == BuzzerPattern::EMERGENCY;
}

void BuzzerManager::writePin(bool on) {
  outputOn_ = on;
  digitalWrite(Pins::BUZZER, on ? kBuzzerOnLevel : kBuzzerOffLevel);
}

void BuzzerManager::begin() {
  writePin(false);
  pinMode(Pins::BUZZER, OUTPUT);
  writePin(false);
  pattern_ = BuzzerPattern::NONE;
  testPattern_ = BuzzerPattern::NONE;
  testActive_ = false;
  testUntilMs_ = 0;
  startupActive_ = false;
  thankYouActive_ = false;
  silenced_ = false;
  stepIndex_ = 0;
}

void BuzzerManager::playStartup(uint32_t nowMonoMs) {
  startupActive_ = true;
  startupStartMs_ = nowMonoMs;
  startupDurMs_ = kStartupMs;
  writePin(true);
}

bool BuzzerManager::chirpOnce(uint32_t durationMs, uint32_t nowMonoMs) {
  if (isRealAlarmPattern(pattern_) || testActive_) return false;
  if (durationMs == 0 || durationMs > 100u) durationMs = 50u;
  thankYouActive_ = false;
  startupActive_ = true;
  startupStartMs_ = nowMonoMs;
  startupDurMs_ = durationMs;
  writePin(true);
  return true;
}

bool BuzzerManager::playThankYou(uint32_t nowMonoMs) {
  if (isRealAlarmPattern(pattern_) || testActive_ || startupActive_ ||
      isSilenced(nowMonoMs)) {
    return false;
  }
  thankYouActive_ = true;
  thankYouStepStartMs_ = nowMonoMs;
  thankYouStepIdx_ = 0;
  writePin(true);
  return true;
}

void BuzzerManager::setPattern(BuzzerPattern p, uint32_t nowMonoMs) {
  // Real alarms always preempt an active buzzer test or thank-you chime immediately.
  if (isRealAlarmPattern(p) && thankYouActive_) {
    thankYouActive_ = false;
  }
  if (isRealAlarmPattern(p) && testActive_) {
    testActive_ = false;
    testPattern_ = BuzzerPattern::NONE;
    pattern_ = p;
    stepIndex_ = 0;
    patternStartMs_ = nowMonoMs;
    if (!startupActive_) {
      writePin(!isSilenced(nowMonoMs));
    }
    return;
  }

  if (p == pattern_) return;
  pattern_ = p;
  if (testActive_) return;  // Keep active test running uninterrupted.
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
  if (!startupActive_ && !testActive_) {
    writePin(false);
  }
}

void BuzzerManager::clearSilence() {
  silenced_ = false;
  silenceUntilMs_ = 0;
}

void BuzzerManager::startTest(BuzzerPattern pattern, uint32_t durationMs,
                              uint32_t nowMonoMs) {
  if (!isRealAlarmPattern(pattern)) {
    stopTest(nowMonoMs);
    return;
  }
  if (isRealAlarmPattern(pattern_)) {
    return;  // Refuse preview while real alarm is active.
  }
  thankYouActive_ = false;
  if (durationMs == 0 || durationMs > kMaxTestDurationMs) {
    durationMs = kMaxTestDurationMs;
  }
  testActive_ = true;
  testPattern_ = pattern;
  testUntilMs_ = nowMonoMs + durationMs;
  stepIndex_ = 0;
  patternStartMs_ = nowMonoMs;
  // Sounds even while muted; silenced_ and silenceUntilMs_ remain unchanged.
  if (!startupActive_) {
    writePin(true);
  }
}

void BuzzerManager::stopTest(uint32_t nowMonoMs) {
  if (!testActive_) return;
  testActive_ = false;
  testPattern_ = BuzzerPattern::NONE;
  stepIndex_ = 0;
  patternStartMs_ = nowMonoMs;
  if (!startupActive_) {
    writePin(pattern_ != BuzzerPattern::NONE && !isSilenced(nowMonoMs));
  }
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

bool BuzzerManager::isTestActive(uint32_t nowMonoMs) const {
  if (!testActive_) return false;
  return static_cast<int32_t>(nowMonoMs - testUntilMs_) < 0;
}

BuzzerPattern BuzzerManager::testPattern(uint32_t nowMonoMs) const {
  return isTestActive(nowMonoMs) ? testPattern_ : BuzzerPattern::NONE;
}

void BuzzerManager::update(uint32_t nowMonoMs) {
  if (silenced_ && static_cast<int32_t>(nowMonoMs - silenceUntilMs_) >= 0) {
    silenced_ = false;
  }
  if (testActive_ && static_cast<int32_t>(nowMonoMs - testUntilMs_) >= 0) {
    testActive_ = false;
    testPattern_ = BuzzerPattern::NONE;
    stepIndex_ = 0;
    patternStartMs_ = nowMonoMs;
    if (!startupActive_) {
      writePin(pattern_ != BuzzerPattern::NONE && !silenced_);
    }
  }

  if (startupActive_) {
    const int32_t el = static_cast<int32_t>(nowMonoMs - startupStartMs_);
    if (el >= static_cast<int32_t>(startupDurMs_)) {
      startupActive_ = false;
      patternStartMs_ = nowMonoMs;
      stepIndex_ = 0;
      const bool shouldSound =
          testActive_ || (pattern_ != BuzzerPattern::NONE && !silenced_);
      writePin(shouldSound);
    }
    return;
  }

  if (thankYouActive_) {
    if (isRealAlarmPattern(pattern_) || testActive_ || silenced_) {
      thankYouActive_ = false;
      writePin(testActive_ || (pattern_ != BuzzerPattern::NONE && !silenced_));
    } else {
      constexpr uint8_t kCount =
          sizeof(kThankYouSteps) / sizeof(kThankYouSteps[0]);
      const int32_t el = static_cast<int32_t>(nowMonoMs - thankYouStepStartMs_);
      if (el >= static_cast<int32_t>(kThankYouSteps[thankYouStepIdx_])) {
        thankYouStepIdx_++;
        if (thankYouStepIdx_ >= kCount) {
          thankYouActive_ = false;
          patternStartMs_ = nowMonoMs;
          stepIndex_ = 0;
          writePin(pattern_ != BuzzerPattern::NONE && !silenced_);
        } else {
          thankYouStepStartMs_ = nowMonoMs;
          writePin((thankYouStepIdx_ % 2) == 0);
        }
      }
      return;
    }
  }

  const BuzzerPattern activePattern = testActive_ ? testPattern_ : pattern_;
  if (activePattern == BuzzerPattern::NONE || (!testActive_ && silenced_)) {
    if (outputOn_) writePin(false);
    return;
  }

  const uint32_t* steps = nullptr;
  uint8_t stepCount = 0;
  switch (activePattern) {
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
