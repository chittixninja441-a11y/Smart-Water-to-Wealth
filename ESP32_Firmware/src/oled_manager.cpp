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

  const uint32_t refreshMs =
      (displayState.mode == DisplayMode::EYES) ? 120u : OLED_REFRESH_MS;
  if (static_cast<uint32_t>(nowMonoMs - lastDrawMs_) < refreshMs) {
    return expired;
  }
  lastDrawMs_ = nowMonoMs;

  if (!probeAddress(address_, clockHz_)) {
    if (++i2cFailCount_ >= 3) {
      detected_ = false;
      Serial.println("[OLED] Display disconnected (I2C NACK x3); pausing draws");
    }
    return expired;
  }
  i2cFailCount_ = 0;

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
  snprintf(buf, sizeof(buf), "NTU: %.1f [%s]", snap.turbidity.ntu,
           snap.turbidity.simulated ? "SIM" : "SNS");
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

void OledManager::drawEyesPage(uint32_t nowMonoMs) {
  // Lightweight procedural robot/emoji eyes (DEX-BUDDY style):
  // looks center -> left -> right -> up-left -> center with smooth blinks.
  const uint32_t cycleMs = nowMonoMs % 9600u;
  int8_t gazeX = 0;
  int8_t gazeY = 0;
  if (cycleMs < 1800u) {
    gazeX = 0; gazeY = 0;
  } else if (cycleMs < 3200u) {
    gazeX = -10; gazeY = 0;
  } else if (cycleMs < 4600u) {
    gazeX = 10; gazeY = 0;
  } else if (cycleMs < 5800u) {
    gazeX = -6; gazeY = -6;
  } else if (cycleMs < 7000u) {
    gazeX = 6; gazeY = -5;
  } else if (cycleMs < 8200u) {
    gazeX = 0; gazeY = 4;
  } else {
    gazeX = 0; gazeY = 0;
  }

  // Smooth periodic blink (twice per ~9.6s cycle, ~240ms each)
  const uint32_t b1 = nowMonoMs % 4200u;
  uint8_t eyeH = 30;
  if (b1 > 3960u) {
    const uint32_t phase = b1 - 3960u;
    eyeH = (phase < 80u || phase > 160u) ? 14 : 4;
  }
  const int eyeW = 30;
  const int radius = (eyeH >= 12) ? 8 : 2;
  const int leftX = 24 + gazeX;
  const int rightX = 74 + gazeX;
  const int topY = 17 + gazeY + (30 - static_cast<int>(eyeH)) / 2;

  u8_->setDrawColor(1);
  u8_->drawRBox(leftX, topY, eyeW, eyeH, radius);
  u8_->drawRBox(rightX, topY, eyeW, eyeH, radius);

  // Subtle cute specular highlight when eyes are open
  if (eyeH >= 18) {
    u8_->setDrawColor(0);
    u8_->drawDisc(leftX + 9, topY + 9, 3);
    u8_->drawDisc(rightX + 9, topY + 9, 3);
    u8_->setDrawColor(1);
  }
}

void OledManager::drawMoodEyes(uint8_t mood) {
  // Compact expressive eyes placed cleanly in upper area (y=17..37).
  // mood 1 = sad / upset (software crash / SAFE_MODE)
  // mood 2 = angry (gas / temp / emergency alert)
  const int lx = 30;
  const int rx = 74;
  const int ey = 17;
  const int ew = 24;
  const int eh = 18;

  u8_->setDrawColor(1);
  u8_->drawRBox(lx, ey, ew, eh, 5);
  u8_->drawRBox(rx, ey, ew, eh, 5);

  u8_->setDrawColor(0);
  if (mood == 2) {
    // Angry inward-slanting eyebrow cutouts
    u8_->drawTriangle(lx - 1, ey - 1, lx + ew + 1, ey - 1, lx + ew + 1, ey + 9);
    u8_->drawTriangle(rx - 1, ey - 1, rx + ew + 1, ey - 1, rx - 1, ey + 9);
  } else {
    // Sad / upset outward-drooping eyebrow cutouts
    u8_->drawTriangle(lx - 1, ey - 1, lx + ew + 1, ey - 1, lx - 1, ey + 9);
    u8_->drawTriangle(rx - 1, ey - 1, rx + ew + 1, ey - 1, rx + ew + 1, ey + 9);
  }
  u8_->setDrawColor(1);
}

void OledManager::drawAlertOverride(const TelemetrySnapshot& snap) {
  u8_->drawBox(0, 0, 128, 13);
  u8_->setDrawColor(0);
  u8_->setFont(u8g2_font_6x10_tf);
  const char* hdr = snap.safeMode ? "!! SAFE MODE !!" : "!! ALERT ACTIVE !!";
  const int w = u8_->getStrWidth(hdr);
  u8_->drawStr((128 - w) / 2, 10, hdr);
  u8_->setDrawColor(1);

  // Expressive mood eyes: sad/upset on SAFE_MODE crash, angry on real alert.
  drawMoodEyes(snap.safeMode ? 1 : 2);

  u8_->setFont(u8g2_font_5x8_tf);
  char buf[36];
  if (snap.emergency.latched) {
    snprintf(buf, sizeof(buf), "LOCK:%s %.14s",
             toString(snap.reported.safetyLock), snap.emergency.reason);
    u8_->drawStr(0, 48, buf);
  } else if (snap.safeMode) {
    u8_->drawStr(16, 48, "Crash loop - check ESP");
  }
  snprintf(buf, sizeof(buf), "MQ2:%u(%s) T:%.1fC", snap.gas.raw,
           toString(snap.gas.state), snap.dht.tempC);
  u8_->drawStr(0, 60, buf);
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
    drawAlertOverride(snap);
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
