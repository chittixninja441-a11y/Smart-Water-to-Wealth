#pragma once
#include <stdint.h>

#include "types.h"

class U8G2;

namespace w2w {

class OledManager {
 public:
  OledManager();
  ~OledManager();

  bool begin(OledDriver initialDriver);
  bool applyDriver(OledDriver driver);
  // Updates display (<= 4 Hz) and reverts expired timed modes back to AUTO.
  // Returns true if DisplayState expired back to AUTO so caller persists/syncs.
  bool update(uint32_t nowMonoMs, const TelemetrySnapshot& snap,
              DisplayState& displayState);

  bool detected() const { return detected_; }
  uint8_t address() const { return address_; }
  OledDriver driver() const { return driver_; }
  // Single non-intrusive I2C ACK probe for Self-Run Diagnostics.
  bool probeNow();
  // Triggers a minimal birthday-style pop-up "THANK YOU!" OLED card
  // showing only "THANK YOU!" + visitor name (no eyes, no stars, no clutter).
  void showFeedbackReaction(const char* name, uint8_t rating,
                            uint32_t nowMonoMs, uint32_t durationMs = 8000u);
  // Shows a brief non-blocking Welcome splash on power-on (USB/battery).
  void showWelcomeScreen(uint32_t nowMonoMs, uint32_t durationMs = 3500u);

 private:
  void recoverBus();
  bool probeAddress(uint8_t addr7, uint32_t clockHz);
  bool initController(OledDriver driver);
  void drawFrame(const TelemetrySnapshot& snap, const DisplayState& d,
                 uint8_t autoPage, uint32_t nowMonoMs);
  void drawHeader(const char* title, const TelemetrySnapshot& snap);
  void drawStagesPage(const TelemetrySnapshot& snap);
  void drawSensorsPage(const TelemetrySnapshot& snap);
  void drawNetworkPage(const TelemetrySnapshot& snap);
  void drawAlertsPage(const TelemetrySnapshot& snap);
  void drawLogoPage();
  void drawDeveloperPage();
  void drawTeamPage(const DisplayState& d, uint8_t pageIdx);
  void drawCustomPage(const DisplayState& d);
  void drawEyesPage(uint32_t nowMonoMs, const char* moodOverride);
  void drawLaserAngryEyes(uint32_t nowMonoMs, int cy, int ew, int eh,
                          bool shootBeams);
  void drawMoodEyes(uint8_t mood, uint32_t nowMonoMs);  // 1 = sad/crash, 2 = angry/alert
  void drawFeedbackPage(uint32_t nowMonoMs);
  void drawWelcomePage(uint32_t nowMonoMs);
  void drawAlertOverride(const TelemetrySnapshot& snap, uint32_t nowMonoMs);
  void drawRoundedEye(int cx, int cy, int w, int h, int r);
  uint32_t nextEyeRand();

  struct EyesAnim {
    bool initialized = false;
    uint32_t rng = 0x5A3C91E7u;
    uint32_t lastStepMs = 0;
    uint32_t nextLookMs = 0;
    uint32_t nextBlinkMs = 0;
    uint32_t nextMoodMs = 0;
    uint32_t blinkStartMs = 0;
    uint8_t blinkState = 0;  // 0=open, 1=closing, 2=closed, 3=opening
    bool doubleBlinkPending = false;
    uint8_t expr = 0;  // 0=normal, 1=happy, 2=curious, 3=winkL, 4=surprised, 5=sleepy
    float curX = 0.0f;
    float curY = 0.0f;
    float tgtX = 0.0f;
    float tgtY = 0.0f;
    float curW = 34.0f;
    float curH = 36.0f;
    float tgtW = 34.0f;
    float tgtH = 36.0f;
    float curHappy = 0.0f;
    float curSleep = 0.0f;
    // Alert/crash mood eye blink timer
    uint32_t moodBlinkStartMs = 0;
    uint32_t moodNextBlinkMs = 0;
    bool moodBlinking = false;
  };

  U8G2* u8_ = nullptr;
  OledDriver driver_ = OledDriver::SH1106;
  bool detected_ = false;
  uint8_t address_ = 0;
  uint32_t clockHz_ = 100000u;
  uint32_t lastDrawMs_ = 0;
  uint32_t lastProbeMs_ = 0;
  uint32_t lastPageSwitchMs_ = 0;
  uint8_t autoPage_ = 0;
  uint8_t i2cFailCount_ = 0;
  EyesAnim eyes_{};
  // Live exhibition feedback pop-up (minimal "THANK YOU!" + name) & boot welcome
  uint32_t welcomeStartMs_ = 0;
  uint32_t welcomeUntilMs_ = 0;
  uint32_t fbStartMs_ = 0;
  uint32_t fbUntilMs_ = 0;
  char fbName_[28] = "";
  uint8_t fbRating_ = 5;
};

}  // namespace w2w
