#pragma once
#include <stdint.h>

#include "protocol_logic.h"

namespace w2w {

class Mq2Manager {
 public:
  void begin(uint32_t nowMonoMs);
  void update(uint32_t nowMonoMs, const SystemSettings& settings);

  const GasReading& reading() const { return logic_.reading(); }
  bool isAlarm() const { return logic_.isAlarm(); }
  bool isFault() const { return logic_.isFault(); }
  bool isWarmup() const { return logic_.isWarmup(); }

 private:
  GasLogic logic_;
  uint32_t lastSampleMs_ = 0;
};

}  // namespace w2w
