#pragma once
#include <stdint.h>

#include "protocol_logic.h"

namespace w2w {

class TurbiditySimulator {
 public:
  void begin(uint32_t nowMonoMs);
  void update(bool pumpOn, uint32_t nowMonoMs);
  const TurbidityReading& reading() const { return reading_; }

 private:
  TurbidityCore core_;
  TurbidityReading reading_;
};

}  // namespace w2w
