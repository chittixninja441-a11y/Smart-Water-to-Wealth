#pragma once
#include <DHT.h>
#include <stdint.h>

#include "protocol_logic.h"

namespace w2w {

class DhtManager {
 public:
  DhtManager();

  void begin(uint32_t nowMonoMs);
  void update(uint32_t nowMonoMs, const SystemSettings& settings);

  const DhtReading& reading() const { return logic_.reading(); }
  bool isAlarm() const { return logic_.isAlarm(); }
  bool isFault() const { return logic_.isFault(); }

 private:
  DHT dht_;
  DhtLogic logic_;
  uint32_t lastReadMs_ = 0;
};

}  // namespace w2w
