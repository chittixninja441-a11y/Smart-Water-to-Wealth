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
  void drawEyesPage(uint32_t nowMonoMs);
  void drawMoodEyes(uint8_t mood);  // 1 = sad/crash, 2 = angry/alert
  void drawAlertOverride(const TelemetrySnapshot& snap);

  U8G2* u8_ = nullptr;
  OledDriver driver_ = OledDriver::SH1106;
  bool detected_ = false;
  uint8_t address_ = 0;
  uint32_t clockHz_ = 100000u;
  uint32_t lastDrawMs_ = 0;
  uint32_t lastPageSwitchMs_ = 0;
  uint8_t autoPage_ = 0;
  uint8_t i2cFailCount_ = 0;
};

}  // namespace w2w
