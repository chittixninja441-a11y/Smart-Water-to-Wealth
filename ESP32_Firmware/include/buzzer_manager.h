#pragma once
#include <stdint.h>

namespace w2w {

enum class BuzzerPattern : uint8_t {
  NONE = 0,
  FAULT = 1,
  TEMP = 2,
  EMERGENCY = 3,
  GAS = 4,
};

class BuzzerManager {
 public:
  void begin();
  void playStartup(uint32_t nowMonoMs);
  void setPattern(BuzzerPattern pattern, uint32_t nowMonoMs);
  void silence(uint32_t durationS, uint32_t nowMonoMs);
  void clearSilence();
  void update(uint32_t nowMonoMs);

  bool isSilenced(uint32_t nowMonoMs) const;
  uint32_t silenceLeftS(uint32_t nowMonoMs) const;
  BuzzerPattern pattern() const { return pattern_; }

 private:
  void writePin(bool on);

  BuzzerPattern pattern_ = BuzzerPattern::NONE;
  uint32_t patternStartMs_ = 0;
  uint8_t stepIndex_ = 0;
  bool outputOn_ = false;
  bool startupActive_ = false;
  uint32_t startupStartMs_ = 0;
  bool silenced_ = false;
  uint32_t silenceUntilMs_ = 0;
};

}  // namespace w2w
