#include "motor_manager.h"

#include <Arduino.h>

#include "config.h"
#include "pins.h"

namespace w2w {

MotorChannel::MotorChannel(const char* name, uint8_t enPin, uint8_t in1Pin,
                           uint8_t in2Pin, uint8_t pwmChannel)
    : name_(name),
      enPin_(enPin),
      in1Pin_(in1Pin),
      in2Pin_(in2Pin),
      pwmCh_(pwmChannel) {}

void MotorChannel::begin() {
  digitalWrite(in1Pin_, LOW);
  digitalWrite(in2Pin_, LOW);
  pinMode(in1Pin_, OUTPUT);
  pinMode(in2Pin_, OUTPUT);
  digitalWrite(in1Pin_, LOW);
  digitalWrite(in2Pin_, LOW);

#if ESP_ARDUINO_VERSION_MAJOR >= 3
  ledcAttach(enPin_, MOTOR_PWM_FREQ_HZ, MOTOR_PWM_BITS);
  ledcWrite(enPin_, 0);
#else
  ledcSetup(pwmCh_, MOTOR_PWM_FREQ_HZ, MOTOR_PWM_BITS);
  ledcAttachPin(enPin_, pwmCh_);
  ledcWrite(pwmCh_, 0);
#endif
  on_ = false;
  rampPct_ = 0;
  timedOut_ = false;
}

void MotorChannel::applyPwm(uint8_t pct) {
  uint32_t capped = pct > MOTOR_MAX_DUTY_PCT ? MOTOR_MAX_DUTY_PCT : pct;
  rampPct_ = static_cast<uint8_t>(capped);
  const uint32_t maxDuty = (1u << MOTOR_PWM_BITS) - 1u;
  const uint32_t duty = (capped * maxDuty) / 100u;
#if ESP_ARDUINO_VERSION_MAJOR >= 3
  ledcWrite(enPin_, duty);
#else
  ledcWrite(pwmCh_, duty);
#endif
}

void MotorChannel::start(uint8_t targetSpeedPct, uint32_t nowMonoMs) {
  uint8_t clamped = targetSpeedPct;
  if (clamped < MOTOR_MIN_DUTY_PCT) clamped = MOTOR_MIN_DUTY_PCT;
  if (clamped > 100) clamped = 100;
  targetSpeed_ = clamped;

  if (!on_) {
    on_ = true;
    timedOut_ = false;
    startMonoMs_ = nowMonoMs;
    rampStartMs_ = nowMonoMs;
    rampFromPct_ = 0;
    applyPwm(0);
    // Fixed forward direction only (reverse not wired/supported).
    digitalWrite(in1Pin_, HIGH);
    digitalWrite(in2Pin_, LOW);
    Serial.printf("[MOTOR] %s ON target=%u%% ramp=%lums\n", name_, clamped,
                  static_cast<unsigned long>(MOTOR_RAMP_MS));
  } else {
    rampStartMs_ = nowMonoMs;
    rampFromPct_ = rampPct_;
    Serial.printf("[MOTOR] %s target updated -> %u%%\n", name_, clamped);
  }
}

void MotorChannel::setSpeed(uint8_t speedPct, uint32_t nowMonoMs) {
  if (speedPct == 0) {
    stop(nowMonoMs);
    targetSpeed_ = 0;
    return;
  }
  uint8_t clamped = speedPct;
  if (clamped < MOTOR_MIN_DUTY_PCT) clamped = MOTOR_MIN_DUTY_PCT;
  if (clamped > 100) clamped = 100;
  targetSpeed_ = clamped;
  if (on_) {
    rampStartMs_ = nowMonoMs;
    rampFromPct_ = rampPct_;
  }
}

void MotorChannel::stop(uint32_t nowMonoMs) {
  (void)nowMonoMs;
  const bool wasOn = on_;
  // Safe stop: EN = 0 and both IN pins LOW.
  applyPwm(0);
  digitalWrite(in1Pin_, LOW);
  digitalWrite(in2Pin_, LOW);
  on_ = false;
  rampPct_ = 0;
  rampFromPct_ = 0;
  if (wasOn) {
    Serial.printf("[MOTOR] %s OFF\n", name_);
  }
}

void MotorChannel::update(uint32_t nowMonoMs, uint32_t maxRunS) {
  if (!on_) return;
  const int32_t runSigned = static_cast<int32_t>(nowMonoMs - startMonoMs_);
  if (runSigned < 0) return;
  const uint32_t runMs = static_cast<uint32_t>(runSigned);
  if (maxRunS > 0 && runMs >= maxRunS * 1000u) {
    Serial.printf("[MOTOR] %s TIMEOUT after %lus -> STOP\n", name_,
                  static_cast<unsigned long>(runMs / 1000u));
    stop(nowMonoMs);
    timedOut_ = true;
    return;
  }

  if (MOTOR_RAMP_MS == 0) {
    applyPwm(targetSpeed_);
    return;
  }

  const int32_t rampSigned = static_cast<int32_t>(nowMonoMs - rampStartMs_);
  const uint32_t rampElapsed = rampSigned < 0 ? 0u : static_cast<uint32_t>(rampSigned);
  if (rampElapsed >= MOTOR_RAMP_MS) {
    applyPwm(targetSpeed_);
    return;
  }
  const int32_t diff =
      static_cast<int32_t>(targetSpeed_) - static_cast<int32_t>(rampFromPct_);
  int32_t pct = static_cast<int32_t>(rampFromPct_) +
                (diff * static_cast<int32_t>(rampElapsed)) /
                    static_cast<int32_t>(MOTOR_RAMP_MS);
  if (pct < 0) pct = 0;
  if (pct > 100) pct = 100;
  applyPwm(static_cast<uint8_t>(pct));
}

bool MotorChannel::consumeTimedOut() {
  bool v = timedOut_;
  timedOut_ = false;
  return v;
}

MotorManager::MotorManager()
    : motorA_("Stage1_MotorA", Pins::L298N_ENA, Pins::L298N_IN1,
              Pins::L298N_IN2, 0),
      motorB_("Stage4_MotorB", Pins::L298N_ENB, Pins::L298N_IN3,
              Pins::L298N_IN4, 1) {}

void MotorManager::begin() {
  motorA_.begin();
  motorB_.begin();
}

void MotorManager::update(uint32_t nowMonoMs, uint32_t maxRunS) {
  motorA_.update(nowMonoMs, maxRunS);
  motorB_.update(nowMonoMs, maxRunS);
}

void MotorManager::stopAll(uint32_t nowMonoMs) {
  motorA_.stop(nowMonoMs);
  motorB_.stop(nowMonoMs);
}

}  // namespace w2w
