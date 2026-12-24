#pragma once
#include <stdint.h>

namespace w2w {

class MotorChannel {
 public:
  MotorChannel(const char* name, uint8_t enPin, uint8_t in1Pin, uint8_t in2Pin,
               uint8_t pwmChannel);

  void begin();
  void start(uint8_t targetSpeedPct, uint32_t nowMonoMs);
  void setSpeed(uint8_t speedPct, uint32_t nowMonoMs);
  void stop(uint32_t nowMonoMs);
  void update(uint32_t nowMonoMs, uint32_t maxRunS);

  bool isOn() const { return on_; }
  uint8_t targetSpeed() const { return targetSpeed_; }
  uint8_t rampPct() const { return rampPct_; }
  bool consumeTimedOut();
  const char* name() const { return name_; }

 private:
  void applyPwm(uint8_t pct);

  const char* name_;
  uint8_t enPin_;
  uint8_t in1Pin_;
  uint8_t in2Pin_;
  uint8_t pwmCh_;
  bool on_ = false;
  uint8_t targetSpeed_ = 70;
  uint8_t rampPct_ = 0;
  uint32_t startMonoMs_ = 0;
  uint32_t rampStartMs_ = 0;
  uint8_t rampFromPct_ = 0;
  bool timedOut_ = false;
};

class MotorManager {
 public:
  MotorManager();

  void begin();
  void update(uint32_t nowMonoMs, uint32_t maxRunS);
  void stopAll(uint32_t nowMonoMs);

  MotorChannel& stage1() { return motorA_; }
  MotorChannel& stage4() { return motorB_; }
  const MotorChannel& stage1() const { return motorA_; }
  const MotorChannel& stage4() const { return motorB_; }

 private:
  MotorChannel motorA_;
  MotorChannel motorB_;
};

}  // namespace w2w
