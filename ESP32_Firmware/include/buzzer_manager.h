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
  // Safe single non-blocking chirp (clamped to <= 100ms); ignored if a real alarm is active.
  bool chirpOnce(uint32_t durationMs, uint32_t nowMonoMs);
  // Short joyful "tin-tin-tin" triple-chirp for exhibition feedback; respects
  // mute and is immediately preempted by any real GAS/TEMP/EMERGENCY alarm.
  bool playThankYou(uint32_t nowMonoMs);
  void setPattern(BuzzerPattern pattern, uint32_t nowMonoMs);
  void silence(uint32_t durationS, uint32_t nowMonoMs);
  void clearSilence();
  // Starts a non-blocking bounded test preview (ignores mute without altering
  // mute duration; real GAS/TEMP/EMERGENCY alarms immediately preempt it).
  void startTest(BuzzerPattern pattern, uint32_t durationMs, uint32_t nowMonoMs);
  void stopTest(uint32_t nowMonoMs);
  void update(uint32_t nowMonoMs);

  bool isSilenced(uint32_t nowMonoMs) const;
  uint32_t silenceLeftS(uint32_t nowMonoMs) const;
  bool isTestActive(uint32_t nowMonoMs) const;
  BuzzerPattern testPattern(uint32_t nowMonoMs) const;
  BuzzerPattern pattern() const { return pattern_; }

 private:
  void writePin(bool on);
  static bool isRealAlarmPattern(BuzzerPattern p);

  BuzzerPattern pattern_ = BuzzerPattern::NONE;
  BuzzerPattern testPattern_ = BuzzerPattern::NONE;
  bool testActive_ = false;
  uint32_t testUntilMs_ = 0;
  uint32_t patternStartMs_ = 0;
  uint8_t stepIndex_ = 0;
  bool outputOn_ = false;
  bool startupActive_ = false;
  uint32_t startupStartMs_ = 0;
  uint32_t startupDurMs_ = 60u;
  bool thankYouActive_ = false;
  uint32_t thankYouStepStartMs_ = 0;
  uint8_t thankYouStepIdx_ = 0;
  bool silenced_ = false;
  uint32_t silenceUntilMs_ = 0;
};

}  // namespace w2w
