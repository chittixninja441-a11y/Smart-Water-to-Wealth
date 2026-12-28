#include "oled_manager.h"

#include <Arduino.h>
#include <U8g2lib.h>
#include <Wire.h>
#include <stdio.h>
#include <string.h>

#include "config.h"
#include "oled_logo_xbm.h"
#include "pins.h"
#include "version.h"

namespace w2w {

OledManager::OledManager() = default;

OledManager::~OledManager() {
  delete u8_;
  u8_ = nullptr;
}

void OledManager::recoverBus() {
  pinMode(Pins::OLED_SDA, INPUT_PULLUP);
  pinMode(Pins::OLED_SCL, OUTPUT);
  digitalWrite(Pins::OLED_SCL, HIGH);
  delayMicroseconds(5);
  for (int i = 0; i < 9 && digitalRead(Pins::OLED_SDA) == LOW; ++i) {
    digitalWrite(Pins::OLED_SCL, LOW);
    delayMicroseconds(5);
    digitalWrite(Pins::OLED_SCL, HIGH);
    delayMicroseconds(5);
  }
  pinMode(Pins::OLED_SDA, OUTPUT);
  digitalWrite(Pins::OLED_SDA, LOW);
  delayMicroseconds(5);
  digitalWrite(Pins::OLED_SCL, HIGH);
  delayMicroseconds(5);
  pinMode(Pins::OLED_SDA, INPUT_PULLUP);
  pinMode(Pins::OLED_SCL, INPUT_PULLUP);
}

bool OledManager::probeAddress(uint8_t addr7, uint32_t clockHz) {
  Wire.setClock(clockHz);
  Wire.beginTransmission(addr7);
  return Wire.endTransmission(true) == 0;
}

bool OledManager::initController(OledDriver driver) {
  delete u8_;
  u8_ = nullptr;
  driver_ = driver;
  if (driver == OledDriver::SSD1306) {
    u8_ = new U8G2_SSD1306_128X64_NONAME_F_HW_I2C(U8G2_R0, U8X8_PIN_NONE);
  } else {
    u8_ = new U8G2_SH1106_128X64_NONAME_F_HW_I2C(U8G2_R0, U8X8_PIN_NONE);
  }
  if (!u8_) return false;
  u8_->setI2CAddress(static_cast<uint8_t>(address_ << 1));
  u8_->setBusClock(clockHz_);
  u8_->begin();
  u8_->setBusClock(clockHz_);
  u8_->setFontMode(1);
  u8_->setDrawColor(1);
  return true;
}

bool OledManager::begin(OledDriver initialDriver) {
  driver_ = initialDriver;
  detected_ = false;
  address_ = 0;

  pinMode(Pins::OLED_SDA, INPUT_PULLUP);
  pinMode(Pins::OLED_SCL, INPUT_PULLUP);
  delayMicroseconds(20);
  if (digitalRead(Pins::OLED_SDA) == LOW) {
    recoverBus();
  }
  if (!Wire.begin(Pins::OLED_SDA, Pins::OLED_SCL)) {
    Serial.println("[OLED] Wire.begin failed; continuing without OLED");
    return false;
  }
  Wire.setTimeOut(30);

  constexpr uint8_t kAddrs[] = {0x3C, 0x3D};
  constexpr uint32_t kClocks[] = {400000u, 100000u};
  for (uint8_t a : kAddrs) {
    for (uint32_t clk : kClocks) {
      if (probeAddress(a, clk)) {
        address_ = a;
        clockHz_ = clk;
        detected_ = true;
        break;
      }
    }
    if (detected_) break;
  }

  if (!detected_) {
    Serial.println("[OLED] No display found at 0x3C/0x3D; running headless");
    return false;
  }

  if (!initController(initialDriver)) {
    detected_ = false;
    return false;
  }
  Serial.printf("[OLED] Ready %s at 0x%02X (%lu Hz)\n", toString(driver_),
                address_, static_cast<unsigned long>(clockHz_));
  return true;
}

bool OledManager::applyDriver(OledDriver driver) {
  if (!detected_) {
    driver_ = driver;
    return false;
  }
  if (driver == driver_ && u8_ != nullptr) return true;
  return initController(driver);
}

bool OledManager::probeNow() {
  if (address_ != 0) {
    if (probeAddress(address_, clockHz_)) {
      i2cFailCount_ = 0;
      return true;
    }
    return false;
  }
  if (probeAddress(0x3C, 100000u)) {
    address_ = 0x3C;
    clockHz_ = 100000u;
    return true;
  }
  if (probeAddress(0x3D, 100000u)) {
    address_ = 0x3D;
    clockHz_ = 100000u;
    return true;
  }
  return false;
}

bool OledManager::update(uint32_t nowMonoMs, const TelemetrySnapshot& snap,
                         DisplayState& displayState) {
  bool expired = false;
  if (displayState.mode != DisplayMode::AUTO && displayState.durationS > 0) {
    const int32_t elapsed =
        static_cast<int32_t>(nowMonoMs - displayState.appliedMonoMs);
    if (elapsed >= static_cast<int32_t>(displayState.durationS * 1000u)) {
      displayState.mode = DisplayMode::AUTO;
      displayState.durationS = 0;
      displayState.revision++;
      expired = true;
    }
  }

  if (!detected_ || !u8_) return expired;

  if (displayState.driver != driver_) {
    initController(displayState.driver);
  }

  if (static_cast<uint32_t>(nowMonoMs - lastPageSwitchMs_) >=
      OLED_PAGE_ROTATE_MS) {
    lastPageSwitchMs_ = nowMonoMs;
    autoPage_ = static_cast<uint8_t>((autoPage_ + 1) % 60);
  }

  const bool criticalOverride =
      snap.safeMode || snap.emergency.latched ||
      snap.alerts[static_cast<size_t>(AlertType::GAS_HIGH)].active ||
      snap.alerts[static_cast<size_t>(AlertType::TEMP_HIGH)].active;

  const bool fastAnim =
      (displayState.mode == DisplayMode::EYES) || criticalOverride;
  const uint32_t refreshMs =
      fastAnim ? (clockHz_ >= 400000u ? 55u : 110u) : OLED_REFRESH_MS;
  if (static_cast<uint32_t>(nowMonoMs - lastDrawMs_) < refreshMs) {
    return expired;
  }
  lastDrawMs_ = nowMonoMs;

  // Keep I2C probe fast during eye animations by probing once per second
  // (still catches unplug/fault quickly without wasting frame bandwidth).
  if (!fastAnim || static_cast<uint32_t>(nowMonoMs - lastProbeMs_) >= 1000u) {
    lastProbeMs_ = nowMonoMs;
    if (!probeAddress(address_, clockHz_)) {
      if (++i2cFailCount_ >= 3) {
        detected_ = false;
        Serial.println("[OLED] Display disconnected (I2C NACK x3); pausing draws");
      }
      return expired;
    }
    i2cFailCount_ = 0;
  }

  drawFrame(snap, displayState, autoPage_, nowMonoMs);
  return expired;
}

void OledManager::drawHeader(const char* title, const TelemetrySnapshot& snap) {
  u8_->setFont(u8g2_font_5x8_tf);
  u8_->drawStr(0, 8, title);
  const char* netBadge = snap.net.cloud ? "CLD" : (snap.net.wifi ? "LAN" : "AP");
  u8_->drawStr(108, 8, netBadge);
  u8_->drawHLine(0, 10, 128);
}

void OledManager::drawStagesPage(const TelemetrySnapshot& snap) {
  drawHeader("STAGES (OUTPUTS)", snap);
  u8_->setFont(u8g2_font_6x10_tf);
  char buf[32];
  snprintf(buf, sizeof(buf), "S1 MotA: %s %u%%",
           snap.reported.stage1On ? "ON " : "OFF",
           snap.reported.stage1On ? snap.reported.stage1RampPct : 0);
  u8_->drawStr(0, 22, buf);
  snprintf(buf, sizeof(buf), "S2 Gas : %s", toString(snap.gas.state));
  u8_->drawStr(0, 33, buf);
  snprintf(buf, sizeof(buf), "S3 Pump: %s",
           snap.reported.stage3On ? "ON" : "OFF");
  u8_->drawStr(0, 44, buf);
  snprintf(buf, sizeof(buf), "S4 MotB: %s %u%%",
           snap.reported.stage4On ? "ON " : "OFF",
           snap.reported.stage4On ? snap.reported.stage4RampPct : 0);
  u8_->drawStr(0, 55, buf);
  u8_->setFont(u8g2_font_5x8_tf);
  snprintf(buf, sizeof(buf), "S5 LED:%s  REV:%lu",
           snap.reported.stage5On ? "ON" : "OFF",
           static_cast<unsigned long>(snap.reported.revision));
  u8_->drawStr(0, 64, buf);
}

void OledManager::drawSensorsPage(const TelemetrySnapshot& snap) {
  drawHeader("SENSORS", snap);
  u8_->setFont(u8g2_font_6x10_tf);
  char buf[32];
  snprintf(buf, sizeof(buf), "MQ2: %u (%.1f%%)", snap.gas.raw, snap.gas.pct);
  u8_->drawStr(0, 23, buf);
  snprintf(buf, sizeof(buf), "Gas: %s", toString(snap.gas.state));
  u8_->drawStr(0, 34, buf);
  if (snap.dht.ok) {
    snprintf(buf, sizeof(buf), "T:%.1fC  H:%.0f%%", snap.dht.tempC,
             snap.dht.humidity);
  } else {
    snprintf(buf, sizeof(buf), "DHT: %s", toString(snap.dht.state));
  }
  u8_->drawStr(0, 46, buf);
  float simPh = 7.2f - ((snap.turbidity.ntu - 5.0f) / 75.0f) * 1.4f;
  if (simPh < 5.5f) simPh = 5.5f;
  if (simPh > 7.6f) simPh = 7.6f;
  snprintf(buf, sizeof(buf), "NTU:%.0f pH:%.1f [%s]", snap.turbidity.ntu,
           simPh, snap.turbidity.simulated ? "SIM" : "SNS");
  u8_->drawStr(0, 59, buf);
}

void OledManager::drawNetworkPage(const TelemetrySnapshot& snap) {
  drawHeader("NETWORK / CLOUD", snap);
  u8_->setFont(u8g2_font_5x8_tf);
  char buf[36];
  snprintf(buf, sizeof(buf), "Mode: %s", toString(snap.net.mode));
  u8_->drawStr(0, 21, buf);
  snprintf(buf, sizeof(buf), "IP: %s", snap.net.ip);
  u8_->drawStr(0, 31, buf);
  snprintf(buf, sizeof(buf), "WiFi: %s  RSSI:%ld",
           snap.net.wifi ? "UP" : "DOWN", static_cast<long>(snap.net.rssi));
  u8_->drawStr(0, 41, buf);
  snprintf(buf, sizeof(buf), "Cloud: %s", toString(snap.net.cloudState));
  u8_->drawStr(0, 51, buf);
  snprintf(buf, sizeof(buf), "Heap:%luB  FW:%s",
           static_cast<unsigned long>(snap.heap), FW_VERSION);
  u8_->drawStr(0, 62, buf);
}

void OledManager::drawAlertsPage(const TelemetrySnapshot& snap) {
  drawHeader("ALERTS", snap);
  u8_->setFont(u8g2_font_5x8_tf);
  int y = 21;
  uint8_t shown = 0;
  for (size_t i = 0; i < static_cast<size_t>(AlertType::COUNT) && shown < 5;
       ++i) {
    if (snap.alerts[i].active) {
      char buf[32];
      snprintf(buf, sizeof(buf), "! %s", toString(snap.alerts[i].type));
      u8_->drawStr(0, y, buf);
      y += 9;
      ++shown;
    }
  }
  if (shown == 0) {
    u8_->setFont(u8g2_font_6x10_tf);
    u8_->drawStr(14, 38, "No Active Alerts");
  }
}

void OledManager::drawLogoPage() {
  const int logoX = (128 - kLcitLogoWidth) / 2;
  u8_->drawXBMP(logoX, 2, kLcitLogoWidth, kLcitLogoHeight, kLcitLogoXbm);
  u8_->setFont(u8g2_font_6x10_tf);
  const int tw = u8_->getStrWidth(FW_ORG_BRAND);
  u8_->drawStr((128 - tw) / 2, 60, FW_ORG_BRAND);
}

void OledManager::drawDeveloperPage() {
  u8_->drawFrame(0, 0, 128, 64);
  u8_->setFont(u8g2_font_6x10_tf);
  int w = u8_->getStrWidth(FW_DEVELOPER_NAME);
  u8_->drawStr((128 - w) / 2, 22, FW_DEVELOPER_NAME);
  u8_->setFont(u8g2_font_5x8_tf);
  w = u8_->getStrWidth(FW_DEVELOPER_COURSE);
  u8_->drawStr((128 - w) / 2, 38, FW_DEVELOPER_COURSE);
  w = u8_->getStrWidth(FW_DEVELOPER_DEPT);
  u8_->drawStr((128 - w) / 2, 51, FW_DEVELOPER_DEPT);
}

void OledManager::drawTeamPage(const DisplayState& d, uint8_t pageIdx) {
  static constexpr const char* kDefaultTeam[] = {
      "Ankit Patel",
      "Sagar Lahre",
      "Ebenezer Kshitij Lakra",
      "Harsh Jaiswal",
      "MD. Kaif",
  };
  constexpr size_t kMaxTeamNames = 8;
  char customBuf[64] = "";
  const char* names[kMaxTeamNames]{};
  size_t nameCount = 0;

  if (d.text[0] != '\0') {
    snprintf(customBuf, sizeof(customBuf), "%s", d.text);
    char* p = customBuf;
    while (*p && nameCount < kMaxTeamNames) {
      while (*p == ' ' || *p == ';' || *p == ',') ++p;
      if (!*p) break;
      char* start = p;
      while (*p && *p != ';' && *p != ',') ++p;
      char* end = p;
      while (end > start && end[-1] == ' ') --end;
      const bool hasMore = (*p != '\0');
      *end = '\0';
      if (start[0] != '\0') names[nameCount++] = start;
      if (hasMore) ++p;
    }
  }
  if (nameCount == 0) {
    for (size_t i = 0; i < sizeof(kDefaultTeam) / sizeof(kDefaultTeam[0]); ++i) {
      names[nameCount++] = kDefaultTeam[i];
    }
  }

  // 2 members per page so long names fit cleanly with generous spacing.
  const size_t totalPages = (nameCount + 1u) / 2u;
  const size_t curPage = pageIdx % totalPages;
  const size_t startIdx = curPage * 2u;

  u8_->setFont(u8g2_font_5x8_tf);
  u8_->drawStr(0, 8, "PROJECT TEAM");
  char pg[24];
  snprintf(pg, sizeof(pg), "%u/%u", static_cast<unsigned>(curPage + 1u),
           static_cast<unsigned>(totalPages));
  u8_->drawStr(128 - u8_->getStrWidth(pg), 8, pg);
  u8_->drawHLine(0, 10, 128);

  auto drawFittedName = [&](const char* name, int baseY) {
    u8_->setFont(u8g2_font_6x10_tf);
    if (u8_->getStrWidth(name) <= 126) {
      u8_->drawStr(1, baseY, name);
      return;
    }
    u8_->setFont(u8g2_font_5x8_tf);
    if (u8_->getStrWidth(name) <= 126) {
      u8_->drawStr(1, baseY, name);
      return;
    }
    // Wrap onto 2 compact lines at a space boundary (max 24 chars/line).
    const size_t len = strlen(name);
    size_t split = len < 24 ? len : 24;
    for (size_t s = split; s > 0; --s) {
      if (name[s] == ' ') {
        split = s;
        break;
      }
    }
    char line1[28];
    const size_t n1 = split < sizeof(line1) - 1 ? split : sizeof(line1) - 1;
    memcpy(line1, name, n1);
    line1[n1] = '\0';
    u8_->drawStr(1, baseY - 5, line1);
    const char* rest = name + split;
    while (*rest == ' ') ++rest;
    char line2[28];
    snprintf(line2, sizeof(line2), "%s", rest);
    u8_->drawStr(1, baseY + 4, line2);
  };

  if (startIdx < nameCount) {
    drawFittedName(names[startIdx], 29);
  }
  if (startIdx + 1u < nameCount) {
    drawFittedName(names[startIdx + 1u], 52);
  }
  u8_->setFont(u8g2_font_5x8_tf);
  u8_->drawStr(0, 64, "LCIT - Dept Chemistry");
}

void OledManager::drawCustomPage(const DisplayState& d) {
  u8_->setFont(u8g2_font_6x10_tf);
  u8_->drawStr(0, 10, "MESSAGE");
  u8_->drawHLine(0, 12, 128);

  const char* text = d.text;
  const int maxChars = 20;
  int y = 26;
  char line[24];
  size_t pos = 0;
  const size_t total = strlen(text);
  for (int row = 0; row < 4 && pos < total; ++row) {
    size_t take = total - pos;
    if (take > static_cast<size_t>(maxChars)) {
      take = static_cast<size_t>(maxChars);
      size_t lastSpace = take;
      while (lastSpace > 0 && text[pos + lastSpace] != ' ') --lastSpace;
      if (lastSpace > 0) take = lastSpace;
    }
    memcpy(line, text + pos, take);
    line[take] = '\0';
    u8_->drawStr(0, y, line);
    y += 12;
    pos += take;
    while (pos < total && text[pos] == ' ') ++pos;
  }
}

uint32_t OledManager::nextEyeRand() {
  uint32_t x = eyes_.rng;
  x ^= x << 13;
  x ^= x >> 17;
  x ^= x << 5;
  eyes_.rng = x ? x : 0x5A3C91E7u;
  return eyes_.rng;
}

void OledManager::drawRoundedEye(int cx, int cy, int w, int h, int r) {
  if (w < 4) w = 4;
  if (h < 2) h = 2;
  int maxR = (w < h ? w : h) / 2;
  if (r > maxR) r = maxR;
  if (r < 0) r = 0;
  const int x = cx - w / 2;
  const int y = cy - h / 2;
  if (h <= 4) {
    // Crisp closed blink bar (pure glowing horizontal eyelid)
    u8_->drawRBox(x, cy - 1, w, 3, 1);
  } else {
    u8_->drawRBox(x, y, w, h, r);
  }
}

void OledManager::drawEyesPage(uint32_t nowMonoMs) {
  // Smooth Cozmo/RoboEyes-style procedural eyes:
  // - Exponentially eased gaze saccades + perspective near-eye scaling
  // - Explicit blink state machine (never drops a blink, supports double-blink)
  // - Natural expression rotation: normal, happy ^ ^, curious, wink, surprised, sleepy
  if (!eyes_.initialized) {
    eyes_.initialized = true;
    eyes_.rng = (nowMonoMs ^ 0xA5A55A5Au) | 1u;
    eyes_.lastStepMs = nowMonoMs;
    eyes_.nextLookMs = nowMonoMs + 1000u;
    eyes_.nextBlinkMs = nowMonoMs + 1400u;
    eyes_.nextMoodMs = nowMonoMs + 5000u;
    eyes_.blinkState = 0;
    eyes_.expr = 0;
    eyes_.curX = eyes_.tgtX = 0.0f;
    eyes_.curY = eyes_.tgtY = 0.0f;
    eyes_.curW = eyes_.tgtW = 34.0f;
    eyes_.curH = eyes_.tgtH = 36.0f;
  }

  uint32_t dtMs = static_cast<uint32_t>(nowMonoMs - eyes_.lastStepMs);
  if (dtMs > 200u) dtMs = 200u;
  eyes_.lastStepMs = nowMonoMs;

  // Choose new gaze target periodically (idle saccades)
  if (static_cast<int32_t>(nowMonoMs - eyes_.nextLookMs) >= 0) {
    const uint32_t r = nextEyeRand();
    const uint8_t slot = static_cast<uint8_t>(r % 7u);
    switch (slot) {
      case 0: eyes_.tgtX = 0.0f;   eyes_.tgtY = 0.0f;  break;  // center
      case 1: eyes_.tgtX = -13.0f; eyes_.tgtY = -1.0f; break;  // left
      case 2: eyes_.tgtX = 13.0f;  eyes_.tgtY = -1.0f; break;  // right
      case 3: eyes_.tgtX = -9.0f;  eyes_.tgtY = -7.0f; break;  // up-left
      case 4: eyes_.tgtX = 9.0f;   eyes_.tgtY = -7.0f; break;  // up-right
      case 5: eyes_.tgtX = 0.0f;   eyes_.tgtY = 6.0f;  break;  // down
      default: eyes_.tgtX = -6.0f; eyes_.tgtY = 4.0f;  break;  // shy down-left
    }
    eyes_.nextLookMs = nowMonoMs + 950u + (r % 1300u);
  }

  // Rotate cute moods smoothly every 4.5-7s
  if (static_cast<int32_t>(nowMonoMs - eyes_.nextMoodMs) >= 0) {
    const uint32_t r = nextEyeRand();
    const uint8_t pick = static_cast<uint8_t>(r % 10u);
    if (pick < 4u) {
      eyes_.expr = 0;  // normal
    } else if (pick < 6u) {
      eyes_.expr = 1;  // happy ^ ^
      eyes_.tgtX = 0.0f;
      eyes_.tgtY = -1.0f;
    } else if (pick == 6u) {
      eyes_.expr = 2;  // curious (one eye bigger)
      eyes_.tgtX = (r & 0x100u) ? -12.0f : 12.0f;
      eyes_.tgtY = -2.0f;
    } else if (pick == 7u) {
      eyes_.expr = 3;  // playful wink
      eyes_.tgtX = 4.0f;
      eyes_.tgtY = 0.0f;
    } else if (pick == 8u) {
      eyes_.expr = 4;  // surprised wide eyes
      eyes_.tgtX = 0.0f;
      eyes_.tgtY = -3.0f;
    } else {
      eyes_.expr = 5;  // sleepy relaxed eyes
      eyes_.tgtX = 0.0f;
      eyes_.tgtY = 3.0f;
    }
    const uint32_t holdMs = (eyes_.expr == 3u) ? 1100u
                          : (eyes_.expr == 4u) ? 1500u
                          : (eyes_.expr == 1u) ? 2600u
                          : (3200u + (r % 2200u));
    eyes_.nextMoodMs = nowMonoMs + holdMs;
  }

  // Target base eye size per expression
  if (eyes_.expr == 4u) {
    eyes_.tgtW = 36.0f;
    eyes_.tgtH = 42.0f;
  } else if (eyes_.expr == 1u) {
    eyes_.tgtW = 36.0f;
    eyes_.tgtH = 34.0f;
  } else if (eyes_.expr == 5u) {
    eyes_.tgtW = 34.0f;
    eyes_.tgtH = 26.0f;
  } else {
    eyes_.tgtW = 34.0f;
    eyes_.tgtH = 36.0f;
  }

  // Smooth exponential easing
  const float gazeAlpha = (dtMs >= 90u) ? 0.55f : (static_cast<float>(dtMs) / 140.0f);
  const float sizeAlpha = (dtMs >= 80u) ? 0.65f : (static_cast<float>(dtMs) / 110.0f);
  eyes_.curX += (eyes_.tgtX - eyes_.curX) * gazeAlpha;
  eyes_.curY += (eyes_.tgtY - eyes_.curY) * gazeAlpha;
  eyes_.curW += (eyes_.tgtW - eyes_.curW) * sizeAlpha;
  eyes_.curH += (eyes_.tgtH - eyes_.curH) * sizeAlpha;

  const float tgtHappy = (eyes_.expr == 1u) ? 1.0f : 0.0f;
  const float tgtSleep = (eyes_.expr == 5u) ? 1.0f : 0.0f;
  eyes_.curHappy += (tgtHappy - eyes_.curHappy) * sizeAlpha;
  eyes_.curSleep += (tgtSleep - eyes_.curSleep) * sizeAlpha;

  // Guaranteed state-machine blink (closing -> closed -> opening, never skipped!)
  float blinkScale = 1.0f;
  if (eyes_.blinkState == 0u) {
    if (static_cast<int32_t>(nowMonoMs - eyes_.nextBlinkMs) >= 0) {
      eyes_.blinkState = 1u;
      eyes_.blinkStartMs = nowMonoMs;
      eyes_.doubleBlinkPending = ((nextEyeRand() % 3u) == 0u);
    }
  } else if (eyes_.blinkState == 1u) {
    const uint32_t el = static_cast<uint32_t>(nowMonoMs - eyes_.blinkStartMs);
    if (el >= 110u) {
      blinkScale = 0.0f;
      eyes_.blinkState = 2u;
      eyes_.blinkStartMs = nowMonoMs;
    } else {
      blinkScale = 1.0f - (static_cast<float>(el) / 110.0f);
    }
  } else if (eyes_.blinkState == 2u) {
    blinkScale = 0.0f;
    if (static_cast<uint32_t>(nowMonoMs - eyes_.blinkStartMs) >= 110u) {
      eyes_.blinkState = 3u;
      eyes_.blinkStartMs = nowMonoMs;
    }
  } else {
    const uint32_t el = static_cast<uint32_t>(nowMonoMs - eyes_.blinkStartMs);
    if (el >= 130u) {
      blinkScale = 1.0f;
      eyes_.blinkState = 0u;
      if (eyes_.doubleBlinkPending) {
        eyes_.doubleBlinkPending = false;
        eyes_.nextBlinkMs = nowMonoMs + 220u;
      } else {
        eyes_.nextBlinkMs = nowMonoMs + 2000u + (nextEyeRand() % 1800u);
      }
    } else {
      blinkScale = static_cast<float>(el) / 130.0f;
    }
  }

  // Gentle idle breathing (+/- 1px vertical sway)
  const uint32_t breathPhase = nowMonoMs % 2800u;
  const int breathY = (breathPhase < 1400u)
                          ? static_cast<int>((breathPhase * 2u) / 1400u)
                          : static_cast<int>(((2800u - breathPhase) * 2u) / 1400u);

  // Perspective size shift when looking left/right (RoboEyes signature look)
  const float gazeShift = eyes_.curX / 13.0f;  // -1 .. +1
  int lw = static_cast<int>(eyes_.curW - gazeShift * 3.0f);
  int rw = static_cast<int>(eyes_.curW + gazeShift * 3.0f);
  float lhBase = eyes_.curH - gazeShift * 4.0f;
  float rhBase = eyes_.curH + gazeShift * 4.0f;

  // Curious expression exaggerates near eye
  if (eyes_.expr == 2u) {
    if (eyes_.curX < 0.0f) {
      lhBase += 7.0f;
      rhBase -= 4.0f;
    } else {
      rhBase += 7.0f;
      lhBase -= 4.0f;
    }
  }

  int lh = static_cast<int>(lhBase * blinkScale);
  int rh = static_cast<int>(rhBase * blinkScale);
  // Subtle squash-stretch widen during mid-blink
  if (blinkScale < 0.85f && blinkScale > 0.05f) {
    lw += 3;
    rw += 3;
  }

  // Playful wink keeps left eye closed cleanly
  if (eyes_.expr == 3u) {
    lh = 3;
    lw = 36;
  }

  const int lcx = 39 + static_cast<int>(eyes_.curX);
  const int rcx = 89 + static_cast<int>(eyes_.curX);
  const int cy = 32 + static_cast<int>(eyes_.curY) + (breathY - 1);

  u8_->setDrawColor(1);
  drawRoundedEye(lcx, cy, lw, lh, 10);
  drawRoundedEye(rcx, cy, rw, rh, 10);

  // Moving dark pupils + bright white sparkle dot (catchlight) so eyes look
  // genuinely alive and expressive while looking around.
  if (eyes_.curHappy < 0.35f && blinkScale > 0.45f) {
    auto drawPupil = [&](int ecx, int ew, int eh, bool isWinked) {
      if (isWinked || eh < 14) return;
      const int maxPx = (ew / 2) - 8;
      const int maxPy = (eh / 2) - 8;
      int pDx = static_cast<int>(eyes_.curX * 0.45f);
      int pDy = static_cast<int>(eyes_.curY * 0.45f);
      if (pDx > maxPx) pDx = maxPx > 0 ? maxPx : 0;
      if (pDx < -maxPx) pDx = maxPx > 0 ? -maxPx : 0;
      if (pDy > maxPy) pDy = maxPy > 0 ? maxPy : 0;
      if (pDy < -maxPy) pDy = maxPy > 0 ? -maxPy : 0;
      const int pr = (eyes_.expr == 4u) ? 6 : 7;
      const int pcx = ecx + pDx;
      const int pcy = cy + pDy + (eyes_.expr == 5u ? 2 : 0);
      u8_->setDrawColor(0);
      u8_->drawDisc(pcx, pcy, pr);
      u8_->setDrawColor(1);
      // Crisp specular catchlight dot inside the pupil
      u8_->drawDisc(pcx - 2, pcy - 2, 2);
      u8_->drawPixel(pcx + 3, pcy + 3);
    };
    drawPupil(lcx, lw, lh, eyes_.expr == 3u);
    drawPupil(rcx, rw, rh, false);
  }

  // Happy ^ ^ smiling lower-lid cutouts
  if (eyes_.curHappy > 0.15f && blinkScale > 0.45f) {
    u8_->setDrawColor(0);
    const int push = static_cast<int>(eyes_.curHappy * 18.0f);
    const int lTop = cy + lh / 2 - push;
    const int rTop = cy + rh / 2 - push;
    u8_->drawDisc(lcx, lTop + 18, 21);
    u8_->drawDisc(rcx, rTop + 18, 21);
    u8_->setDrawColor(1);
  }

  // Sleepy relaxed heavy upper eyelids
  if (eyes_.curSleep > 0.15f && blinkScale > 0.35f) {
    u8_->setDrawColor(0);
    const int drop = static_cast<int>(eyes_.curSleep * 9.0f);
    u8_->drawBox(lcx - lw / 2 - 2, cy - lh / 2 - 2, lw + 4, drop + 2);
    u8_->drawBox(rcx - rw / 2 - 2, cy - rh / 2 - 2, rw + 4, drop + 2);
    u8_->setDrawColor(1);
  }
}

void OledManager::drawMoodEyes(uint8_t mood, uint32_t nowMonoMs) {
  // Animated expressive mood eyes placed in upper alert area (y=15..39).
  // mood 1 = sad / upset (software crash / SAFE_MODE)
  // mood 2 = angry (gas / temp / emergency alert)
  if (eyes_.moodNextBlinkMs == 0u) {
    eyes_.moodNextBlinkMs = nowMonoMs + 2200u;
  }
  bool closed = false;
  if (!eyes_.moodBlinking &&
      static_cast<int32_t>(nowMonoMs - eyes_.moodNextBlinkMs) >= 0) {
    eyes_.moodBlinking = true;
    eyes_.moodBlinkStartMs = nowMonoMs;
  }
  int eh = 20;
  if (eyes_.moodBlinking) {
    const uint32_t el = static_cast<uint32_t>(nowMonoMs - eyes_.moodBlinkStartMs);
    if (el < 85u) {
      eh = 10;
    } else if (el < 185u) {
      eh = 3;
      closed = true;
    } else if (el < 270u) {
      eh = 10;
    } else {
      eyes_.moodBlinking = false;
      eyes_.moodNextBlinkMs =
          nowMonoMs + (mood == 2u ? 1900u : 2900u) + (nextEyeRand() % 900u);
    }
  }

  int dx = 0;
  int dy = 0;
  if (mood == 2u) {
    // Angry glaring tremor + left-right sweep
    const uint32_t p = nowMonoMs % 1600u;
    if (p < 400u) dx = -5;
    else if (p < 800u) dx = 5;
    else dx = 0;
    if ((nowMonoMs / 90u) & 1u) dx += 1;
    else dx -= 1;
    dy = ((nowMonoMs / 180u) & 1u) ? 0 : 1;
  } else {
    // Sad heavy downward drift + slow shake
    const uint32_t p = nowMonoMs % 3200u;
    dx = (p < 1600u) ? -2 : 2;
    dy = (p < 1600u) ? 1 : 2;
  }

  const int lcx = 40 + dx;
  const int rcx = 88 + dx;
  const int cy = 27 + dy;
  const int ew = 28;

  u8_->setDrawColor(1);
  drawRoundedEye(lcx, cy, ew, eh, 6);
  drawRoundedEye(rcx, cy, ew, eh, 6);

  if (!closed) {
    const int lx = lcx - ew / 2;
    const int rx = rcx - ew / 2;
    const int ey = cy - eh / 2;
    // Glaring / sad pupils + tiny sparkle dot
    if (eh >= 14) {
      const int pr = (mood == 2u) ? 4 : 5;
      const int pDx = (dx > 2) ? 3 : ((dx < -2) ? -3 : 0);
      const int pDy = (mood == 2u) ? 2 : 3;
      u8_->setDrawColor(0);
      u8_->drawDisc(lcx + pDx, cy + pDy, pr);
      u8_->drawDisc(rcx + pDx, cy + pDy, pr);
      u8_->setDrawColor(1);
      u8_->drawPixel(lcx + pDx - 1, cy + pDy - 1);
      u8_->drawPixel(lcx + pDx, cy + pDy - 1);
      u8_->drawPixel(rcx + pDx - 1, cy + pDy - 1);
      u8_->drawPixel(rcx + pDx, cy + pDy - 1);
    }
    u8_->setDrawColor(0);
    if (mood == 2u) {
      // Fierce angry inward-slanting eyebrow cutouts
      u8_->drawTriangle(lx - 2, ey - 2, lx + ew + 2, ey - 2, lx + ew + 2, ey + 11);
      u8_->drawTriangle(rx - 2, ey - 2, rx + ew + 2, ey - 2, rx - 2, ey + 11);
    } else {
      // Sad / upset outward-drooping eyebrow cutouts
      u8_->drawTriangle(lx - 2, ey - 2, lx + ew + 2, ey - 2, lx - 2, ey + 10);
      u8_->drawTriangle(rx - 2, ey - 2, rx + ew + 2, ey - 2, rx + ew + 2, ey + 10);
      // Cute animated falling tear droplet under left eye
      u8_->setDrawColor(1);
      const int tearY = cy + eh / 2 + 1 + static_cast<int>((nowMonoMs / 140u) % 7u);
      if (tearY <= 40) {
        u8_->drawDisc(lx + 7, tearY, 1);
      }
    }
    u8_->setDrawColor(1);
  }
}

void OledManager::drawAlertOverride(const TelemetrySnapshot& snap,
                                    uint32_t nowMonoMs) {
  u8_->drawBox(0, 0, 128, 13);
  u8_->setDrawColor(0);
  u8_->setFont(u8g2_font_6x10_tf);
  const char* hdr = snap.safeMode ? "!! SAFE MODE !!" : "!! ALERT ACTIVE !!";
  const int w = u8_->getStrWidth(hdr);
  u8_->drawStr((128 - w) / 2, 10, hdr);
  u8_->setDrawColor(1);

  // Expressive animated mood eyes: sad/upset on SAFE_MODE crash, angry on real alert.
  drawMoodEyes(snap.safeMode ? 1 : 2, nowMonoMs);

  u8_->setFont(u8g2_font_5x8_tf);
  char buf[36];
  if (snap.emergency.latched) {
    snprintf(buf, sizeof(buf), "LOCK:%s %.14s",
             toString(snap.reported.safetyLock), snap.emergency.reason);
    u8_->drawStr(0, 49, buf);
  } else if (snap.safeMode) {
    u8_->drawStr(16, 49, "Crash loop - check ESP");
  }
  snprintf(buf, sizeof(buf), "MQ2:%u(%s) T:%.1fC", snap.gas.raw,
           toString(snap.gas.state), snap.dht.tempC);
  u8_->drawStr(0, 61, buf);
}

void OledManager::drawFrame(const TelemetrySnapshot& snap,
                            const DisplayState& d, uint8_t autoPage,
                            uint32_t nowMonoMs) {
  u8_->clearBuffer();

  const bool criticalOverride =
      snap.safeMode || snap.emergency.latched ||
      snap.alerts[static_cast<size_t>(AlertType::GAS_HIGH)].active ||
      snap.alerts[static_cast<size_t>(AlertType::TEMP_HIGH)].active;

  if (criticalOverride) {
    drawAlertOverride(snap, nowMonoMs);
  } else {
    switch (d.mode) {
      case DisplayMode::LOGO:
        drawLogoPage();
        break;
      case DisplayMode::DEVELOPER:
        drawDeveloperPage();
        break;
      case DisplayMode::TELEMETRY:
        drawSensorsPage(snap);
        break;
      case DisplayMode::CUSTOM:
        drawCustomPage(d);
        break;
      case DisplayMode::ALERTS:
        drawAlertsPage(snap);
        break;
      case DisplayMode::TEAM:
        drawTeamPage(d, autoPage);
        break;
      case DisplayMode::EYES:
        drawEyesPage(nowMonoMs);
        break;
      case DisplayMode::AUTO: {
        const uint8_t p = static_cast<uint8_t>(autoPage % 4u);
        if (p == 0) drawStagesPage(snap);
        else if (p == 1) drawSensorsPage(snap);
        else if (p == 2) drawNetworkPage(snap);
        else drawAlertsPage(snap);
        break;
      }
    }
  }
  u8_->sendBuffer();
}

}  // namespace w2w
