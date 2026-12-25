#include "config_manager.h"

#include <Arduino.h>
#include <Preferences.h>
#include <stdio.h>
#include <string.h>

#include "hmac_crypto.h"
#include "protocol_logic.h"
#include "version.h"

namespace w2w {

namespace {
constexpr const char* kNvsNs = "w2w4";
}

void ConfigManager::begin() {
  if (!mutex_) mutex_ = xSemaphoreCreateMutex();
  xSemaphoreTake(mutex_, portMAX_DELAY);
  loadLocked();
  ensureDefaultsLocked();
  xSemaphoreGive(mutex_);
}

void ConfigManager::loadLocked() {
  Preferences prefs;
  if (!prefs.begin(kNvsNs, true)) {
    return;
  }
  copyStr(wifi_.ssid, sizeof(wifi_.ssid),
          prefs.getString("wifi_ssid", DEFAULT_WIFI_SSID).c_str());
  copyStr(wifi_.password, sizeof(wifi_.password),
          prefs.getString("wifi_pass", DEFAULT_WIFI_PASS).c_str());

  copyStr(cloud_.apiKey, sizeof(cloud_.apiKey),
          prefs.getString("fb_key", DEFAULT_FB_API_KEY).c_str());
  copyStr(cloud_.databaseUrl, sizeof(cloud_.databaseUrl),
          prefs.getString("fb_url", DEFAULT_FB_DB_URL).c_str());
  size_t loadedUrlLen = strlen(cloud_.databaseUrl);
  while (loadedUrlLen > 0 && cloud_.databaseUrl[loadedUrlLen - 1] == '/') {
    cloud_.databaseUrl[--loadedUrlLen] = '\0';
  }
  copyStr(cloud_.email, sizeof(cloud_.email),
          prefs.getString("fb_email", DEFAULT_FB_EMAIL).c_str());
  copyStr(cloud_.password, sizeof(cloud_.password),
          prefs.getString("fb_pass", DEFAULT_FB_PASS).c_str());
  copyStr(cloud_.deviceId, sizeof(cloud_.deviceId),
          prefs.getString("dev_id", FW_DEFAULT_DEVICE_ID).c_str());

  copyStr(softApPass_, sizeof(softApPass_),
          prefs.getString("ap_pass", DEFAULT_SOFTAP_PASS).c_str());

  copyStr(pinSalt_, sizeof(pinSalt_), prefs.getString("pin_salt", "").c_str());
  copyStr(pinHash_, sizeof(pinHash_), prefs.getString("pin_hash", "").c_str());
  copyStr(pinHmac_, sizeof(pinHmac_), prefs.getString("pin_hmac", "").c_str());

  // Settings
  settings_.gasThresholdRaw = prefs.getInt("s_gthr", settings_.gasThresholdRaw);
  settings_.gasHysteresisRaw =
      prefs.getInt("s_ghys", settings_.gasHysteresisRaw);
  settings_.gasWarmupS = prefs.getInt("s_gwarm", settings_.gasWarmupS);
  settings_.tempThresholdC = prefs.getFloat("s_tthr", settings_.tempThresholdC);
  settings_.tempHysteresisC =
      prefs.getFloat("s_thys", settings_.tempHysteresisC);
  settings_.telemetryIntervalMs =
      prefs.getInt("s_tint", settings_.telemetryIntervalMs);
  settings_.commandPollMs = prefs.getInt("s_cpoll", settings_.commandPollMs);
  settings_.failsafeTimeoutS =
      prefs.getInt("s_fs_to", settings_.failsafeTimeoutS);
  settings_.failsafeAction = static_cast<FailsafeAction>(
      prefs.getUChar("s_fs_act", static_cast<uint8_t>(settings_.failsafeAction)));
  settings_.motorMaxRunS = prefs.getInt("s_mmax", settings_.motorMaxRunS);
  settings_.autoShutdownOnGas =
      prefs.getBool("s_as_gas", settings_.autoShutdownOnGas);
  settings_.autoShutdownOnTemp =
      prefs.getBool("s_as_tmp", settings_.autoShutdownOnTemp);
  settings_.connectionMode = static_cast<ConnectionMode>(
      prefs.getUChar("s_cmode", static_cast<uint8_t>(settings_.connectionMode)));
  settings_.controlLeaseS = prefs.getInt("s_lease", settings_.controlLeaseS);
  settings_.allowSimultaneousMotors =
      prefs.getBool("s_simul", settings_.allowSimultaneousMotors);
  clampAllSettings(settings_, HW_POWER_BUDGET_VERIFIED != 0);

  // Display config
  display_.mode = static_cast<DisplayMode>(
      prefs.getUChar("d_mode", static_cast<uint8_t>(DisplayMode::AUTO)));
  copyStr(display_.text, sizeof(display_.text),
          prefs.getString("d_text", "Welcome to LCIT").c_str());
  display_.durationS = prefs.getUInt("d_dur", 0);
  display_.driver = static_cast<OledDriver>(
      prefs.getUChar("d_drv", static_cast<uint8_t>(OledDriver::SH1106)));
  copyStr(oledImageHash_, sizeof(oledImageHash_),
          prefs.getString("d_imgh", "").c_str());
  hasOledImage_ = (prefs.getBytesLength("d_img") == kOledImageBytes) &&
                  isValidHexString(oledImageHash_, 64);
  display_.hasImage = hasOledImage_;
  if (hasOledImage_) {
    copyStr(display_.imageHash, sizeof(display_.imageHash), oledImageHash_);
  } else {
    oledImageHash_[0] = '\0';
    display_.imageHash[0] = '\0';
    if (display_.mode == DisplayMode::IMAGE) {
      display_.mode = DisplayMode::AUTO;
    }
  }

  // Pairings
  nextPairOrder_ = prefs.getUInt("p_next", 1);
  char k[16];
  for (uint8_t i = 0; i < MAX_PAIRINGS; ++i) {
    snprintf(k, sizeof(k), "p%u_u", i);
    pairings_[i].used = prefs.getBool(k, false);
    if (pairings_[i].used) {
      snprintf(k, sizeof(k), "p%u_id", i);
      copyStr(pairings_[i].pairId, sizeof(pairings_[i].pairId),
              prefs.getString(k, "").c_str());
      snprintf(k, sizeof(k), "p%u_k", i);
      copyStr(pairings_[i].sessionKey, sizeof(pairings_[i].sessionKey),
              prefs.getString(k, "").c_str());
      snprintf(k, sizeof(k), "p%u_n", i);
      copyStr(pairings_[i].clientName, sizeof(pairings_[i].clientName),
              prefs.getString(k, "").c_str());
      snprintf(k, sizeof(k), "p%u_c", i);
      pairings_[i].counter = prefs.getULong64(k, 0);
      snprintf(k, sizeof(k), "p%u_o", i);
      pairings_[i].createdOrder = prefs.getUInt(k, 0);
      if (pairings_[i].pairId[0] == '\0' ||
          strlen(pairings_[i].sessionKey) != 64) {
        pairings_[i] = PairingRecord{};
      }
    }
  }
  prefs.end();
}

void ConfigManager::ensureDefaultsLocked() {
  if (!isValidDeviceId(cloud_.deviceId)) {
    copyStr(cloud_.deviceId, sizeof(cloud_.deviceId), FW_DEFAULT_DEVICE_ID);
  }
  if (strlen(softApPass_) < 8) {
    if (strlen(DEFAULT_SOFTAP_PASS) >= 8) {
      copyStr(softApPass_, sizeof(softApPass_), DEFAULT_SOFTAP_PASS);
    } else {
      copyStr(softApPass_, sizeof(softApPass_), "W2W-Setup-2026");
      Serial.println(
          "[CFG] WARNING: DEFAULT_SOFTAP_PASS < 8 chars (WPA2 needs 8-63); "
          "using fallback 'W2W-Setup-2026'");
    }
  }
  if (!isValidPinDigits(pinHmac_) || strlen(pinHash_) != 64) {
    const char* defPin =
        isValidPinDigits(DEFAULT_DEVICE_PIN) ? DEFAULT_DEVICE_PIN : "246810";
    setPinLocked(defPin);
  }
}

void ConfigManager::setPinLocked(const char* newPin) {
  char salt[33] = "";
  randomHexLower(16, salt);
  char hash[65] = "";
  if (!sha256SaltedHex(salt, newPin, hash)) return;

  copyStr(pinSalt_, sizeof(pinSalt_), salt);
  copyStr(pinHash_, sizeof(pinHash_), hash);
  copyStr(pinHmac_, sizeof(pinHmac_), newPin);

  Preferences prefs;
  if (prefs.begin(kNvsNs, false)) {
    prefs.putString("pin_salt", pinSalt_);
    prefs.putString("pin_hash", pinHash_);
    prefs.putString("pin_hmac", pinHmac_);
    prefs.end();
  }
}

WifiCredentials ConfigManager::wifi() const {
  xSemaphoreTake(mutex_, portMAX_DELAY);
  WifiCredentials copy = wifi_;
  xSemaphoreGive(mutex_);
  return copy;
}

bool ConfigManager::setWifi(const char* ssid, const char* password) {
  if (!ssid || ssid[0] == '\0' || strlen(ssid) > 32) return false;
  if (password && strlen(password) > 64) return false;

  xSemaphoreTake(mutex_, portMAX_DELAY);
  copyStr(wifi_.ssid, sizeof(wifi_.ssid), ssid);
  copyStr(wifi_.password, sizeof(wifi_.password), password ? password : "");
  Preferences prefs;
  bool ok = prefs.begin(kNvsNs, false);
  if (ok) {
    prefs.putString("wifi_ssid", wifi_.ssid);
    prefs.putString("wifi_pass", wifi_.password);
    prefs.end();
  }
  xSemaphoreGive(mutex_);
  return ok;
}

CloudCredentials ConfigManager::cloud() const {
  xSemaphoreTake(mutex_, portMAX_DELAY);
  CloudCredentials copy = cloud_;
  xSemaphoreGive(mutex_);
  return copy;
}

bool ConfigManager::setCloud(const char* apiKey, const char* dbUrl,
                             const char* email, const char* password,
                             const char* deviceId) {
  if (!apiKey || !dbUrl || !email || !password || !deviceId) return false;
  if (!isValidDeviceId(deviceId)) return false;
  if (strncmp(dbUrl, "https://", 8) != 0) return false;

  xSemaphoreTake(mutex_, portMAX_DELAY);
  copyStr(cloud_.apiKey, sizeof(cloud_.apiKey), apiKey);
  copyStr(cloud_.databaseUrl, sizeof(cloud_.databaseUrl), dbUrl);
  // Strip trailing slash from databaseUrl for clean path joins
  size_t urlLen = strlen(cloud_.databaseUrl);
  while (urlLen > 0 && cloud_.databaseUrl[urlLen - 1] == '/') {
    cloud_.databaseUrl[--urlLen] = '\0';
  }
  copyStr(cloud_.email, sizeof(cloud_.email), email);
  copyStr(cloud_.password, sizeof(cloud_.password), password);
  copyStr(cloud_.deviceId, sizeof(cloud_.deviceId), deviceId);

  Preferences prefs;
  bool ok = prefs.begin(kNvsNs, false);
  if (ok) {
    prefs.putString("fb_key", cloud_.apiKey);
    prefs.putString("fb_url", cloud_.databaseUrl);
    prefs.putString("fb_email", cloud_.email);
    prefs.putString("fb_pass", cloud_.password);
    prefs.putString("dev_id", cloud_.deviceId);
    prefs.end();
  }
  xSemaphoreGive(mutex_);
  return ok;
}

bool ConfigManager::hasCloudConfig() const {
  xSemaphoreTake(mutex_, portMAX_DELAY);
  bool ok = cloud_.apiKey[0] && cloud_.databaseUrl[0] && cloud_.email[0] &&
            cloud_.password[0] && isValidDeviceId(cloud_.deviceId);
  xSemaphoreGive(mutex_);
  return ok;
}

void ConfigManager::deviceId(char* out, size_t outSize) const {
  xSemaphoreTake(mutex_, portMAX_DELAY);
  copyStr(out, outSize, cloud_.deviceId);
  xSemaphoreGive(mutex_);
}

void ConfigManager::softApPassword(char* out, size_t outSize) const {
  xSemaphoreTake(mutex_, portMAX_DELAY);
  copyStr(out, outSize, softApPass_);
  xSemaphoreGive(mutex_);
}

bool ConfigManager::setSoftApPassword(const char* pass) {
  if (!pass || strlen(pass) < 8 || strlen(pass) > 63) return false;
  xSemaphoreTake(mutex_, portMAX_DELAY);
  copyStr(softApPass_, sizeof(softApPass_), pass);
  Preferences prefs;
  bool ok = prefs.begin(kNvsNs, false);
  if (ok) {
    prefs.putString("ap_pass", softApPass_);
    prefs.end();
  }
  xSemaphoreGive(mutex_);
  return ok;
}

bool ConfigManager::getPinForHmac(char* out, size_t outSize) const {
  if (!out || outSize == 0) return false;
  xSemaphoreTake(mutex_, portMAX_DELAY);
  bool ok = isValidPinDigits(pinHmac_);
  if (ok) copyStr(out, outSize, pinHmac_);
  xSemaphoreGive(mutex_);
  return ok;
}

bool ConfigManager::verifyPin(const char* candidate) const {
  if (!candidate || !isValidPinDigits(candidate)) return false;
  xSemaphoreTake(mutex_, portMAX_DELAY);
  char computed[65] = "";
  bool ok = sha256SaltedHex(pinSalt_, candidate, computed) &&
            ctEqualHexLower(pinHash_, computed);
  xSemaphoreGive(mutex_);
  return ok;
}

bool ConfigManager::setPin(const char* newPin) {
  if (!isValidPinDigits(newPin)) return false;
  xSemaphoreTake(mutex_, portMAX_DELAY);
  setPinLocked(newPin);
  for (uint8_t i = 0; i < MAX_PAIRINGS; ++i) {
    pairings_[i] = PairingRecord{};
  }
  countersDirty_ = false;
  counterDirtyUpdates_ = 0;
  savePairingsLocked();
  xSemaphoreGive(mutex_);
  return true;
}

uint8_t ConfigManager::pairingCount() const {
  xSemaphoreTake(mutex_, portMAX_DELAY);
  uint8_t n = 0;
  for (uint8_t i = 0; i < MAX_PAIRINGS; ++i) {
    if (pairings_[i].used) ++n;
  }
  xSemaphoreGive(mutex_);
  return n;
}

bool ConfigManager::findPairing(const char* pairId, PairingRecord& out) const {
  if (!pairId || !pairId[0]) return false;
  xSemaphoreTake(mutex_, portMAX_DELAY);
  for (uint8_t i = 0; i < MAX_PAIRINGS; ++i) {
    if (pairings_[i].used && strEq(pairings_[i].pairId, pairId)) {
      out = pairings_[i];
      xSemaphoreGive(mutex_);
      return true;
    }
  }
  xSemaphoreGive(mutex_);
  return false;
}

bool ConfigManager::addPairing(const char* pairId, const char* sessionKeyHex,
                               const char* clientName) {
  if (!pairId || !sessionKeyHex || strlen(sessionKeyHex) != 64) return false;
  xSemaphoreTake(mutex_, portMAX_DELAY);
  int slot = -1;
  uint32_t oldestOrder = UINT32_MAX;
  int oldestSlot = 0;
  for (uint8_t i = 0; i < MAX_PAIRINGS; ++i) {
    if (!pairings_[i].used) {
      slot = i;
      break;
    }
    if (pairings_[i].createdOrder < oldestOrder) {
      oldestOrder = pairings_[i].createdOrder;
      oldestSlot = i;
    }
  }
  if (slot < 0) slot = oldestSlot;

  PairingRecord& rec = pairings_[slot];
  rec = PairingRecord{};
  rec.used = true;
  copyStr(rec.pairId, sizeof(rec.pairId), pairId);
  copyStr(rec.sessionKey, sizeof(rec.sessionKey), sessionKeyHex);
  sanitizePrintableAscii(clientName ? clientName : "client", rec.clientName,
                         sizeof(rec.clientName), 32);
  rec.counter = 0;
  rec.createdOrder = nextPairOrder_++;
  savePairingsLocked();
  xSemaphoreGive(mutex_);
  return true;
}

bool ConfigManager::updatePairingCounter(const char* pairId,
                                         uint64_t newCounter,
                                         uint32_t nowMonoMs) {
  xSemaphoreTake(mutex_, portMAX_DELAY);
  for (uint8_t i = 0; i < MAX_PAIRINGS; ++i) {
    if (pairings_[i].used && strEq(pairings_[i].pairId, pairId)) {
      pairings_[i].counter = newCounter;
      if (!countersDirty_) {
        countersDirty_ = true;
        counterFirstDirtyMs_ = nowMonoMs;
      }
      counterDirtyUpdates_++;
      if (counterDirtyUpdates_ >= COUNTER_PERSIST_EVERY) {
        saveCountersOnlyLocked();
        countersDirty_ = false;
        counterDirtyUpdates_ = 0;
      }
      xSemaphoreGive(mutex_);
      return true;
    }
  }
  xSemaphoreGive(mutex_);
  return false;
}

void ConfigManager::flushCountersIfDue(uint32_t nowMonoMs) {
  xSemaphoreTake(mutex_, portMAX_DELAY);
  if (countersDirty_ &&
      static_cast<uint32_t>(nowMonoMs - counterFirstDirtyMs_) >=
          COUNTER_PERSIST_MS) {
    saveCountersOnlyLocked();
    countersDirty_ = false;
    counterDirtyUpdates_ = 0;
  }
  xSemaphoreGive(mutex_);
}

void ConfigManager::flushCountersNow() {
  xSemaphoreTake(mutex_, portMAX_DELAY);
  if (countersDirty_) {
    saveCountersOnlyLocked();
    countersDirty_ = false;
    counterDirtyUpdates_ = 0;
  }
  xSemaphoreGive(mutex_);
}

void ConfigManager::revokeAllPairings() {
  xSemaphoreTake(mutex_, portMAX_DELAY);
  for (uint8_t i = 0; i < MAX_PAIRINGS; ++i) {
    pairings_[i] = PairingRecord{};
  }
  countersDirty_ = false;
  counterDirtyUpdates_ = 0;
  savePairingsLocked();
  xSemaphoreGive(mutex_);
}

void ConfigManager::savePairingsLocked() {
  Preferences prefs;
  if (!prefs.begin(kNvsNs, false)) return;
  prefs.putUInt("p_next", nextPairOrder_);
  char k[16];
  for (uint8_t i = 0; i < MAX_PAIRINGS; ++i) {
    snprintf(k, sizeof(k), "p%u_u", i);
    prefs.putBool(k, pairings_[i].used);
    snprintf(k, sizeof(k), "p%u_id", i);
    prefs.putString(k, pairings_[i].pairId);
    snprintf(k, sizeof(k), "p%u_k", i);
    prefs.putString(k, pairings_[i].sessionKey);
    snprintf(k, sizeof(k), "p%u_n", i);
    prefs.putString(k, pairings_[i].clientName);
    snprintf(k, sizeof(k), "p%u_c", i);
    prefs.putULong64(k, pairings_[i].counter);
    snprintf(k, sizeof(k), "p%u_o", i);
    prefs.putUInt(k, pairings_[i].createdOrder);
  }
  prefs.end();
}

void ConfigManager::saveCountersOnlyLocked() {
  Preferences prefs;
  if (!prefs.begin(kNvsNs, false)) return;
  char k[16];
  for (uint8_t i = 0; i < MAX_PAIRINGS; ++i) {
    if (pairings_[i].used) {
      snprintf(k, sizeof(k), "p%u_c", i);
      prefs.putULong64(k, pairings_[i].counter);
    }
  }
  prefs.end();
}

SystemSettings ConfigManager::settings() const {
  xSemaphoreTake(mutex_, portMAX_DELAY);
  SystemSettings copy = settings_;
  xSemaphoreGive(mutex_);
  return copy;
}

void ConfigManager::saveSettings(const SystemSettings& s) {
  xSemaphoreTake(mutex_, portMAX_DELAY);
  settings_ = s;
  clampAllSettings(settings_, HW_POWER_BUDGET_VERIFIED != 0);
  Preferences prefs;
  if (prefs.begin(kNvsNs, false)) {
    prefs.putInt("s_gthr", settings_.gasThresholdRaw);
    prefs.putInt("s_ghys", settings_.gasHysteresisRaw);
    prefs.putInt("s_gwarm", settings_.gasWarmupS);
    prefs.putFloat("s_tthr", settings_.tempThresholdC);
    prefs.putFloat("s_thys", settings_.tempHysteresisC);
    prefs.putInt("s_tint", settings_.telemetryIntervalMs);
    prefs.putInt("s_cpoll", settings_.commandPollMs);
    prefs.putInt("s_fs_to", settings_.failsafeTimeoutS);
    prefs.putUChar("s_fs_act", static_cast<uint8_t>(settings_.failsafeAction));
    prefs.putInt("s_mmax", settings_.motorMaxRunS);
    prefs.putBool("s_as_gas", settings_.autoShutdownOnGas);
    prefs.putBool("s_as_tmp", settings_.autoShutdownOnTemp);
    prefs.putUChar("s_cmode", static_cast<uint8_t>(settings_.connectionMode));
    prefs.putInt("s_lease", settings_.controlLeaseS);
    prefs.putBool("s_simul", settings_.allowSimultaneousMotors);
    prefs.end();
  }
  xSemaphoreGive(mutex_);
}

DisplayState ConfigManager::displayConfig() const {
  xSemaphoreTake(mutex_, portMAX_DELAY);
  DisplayState copy = display_;
  xSemaphoreGive(mutex_);
  return copy;
}

void ConfigManager::saveDisplayConfig(const DisplayState& d) {
  xSemaphoreTake(mutex_, portMAX_DELAY);
  display_.mode = d.mode;
  copyStr(display_.text, sizeof(display_.text), d.text);
  display_.durationS = d.durationS;
  display_.driver = d.driver;
  display_.hasImage = hasOledImage_;
  copyStr(display_.imageHash, sizeof(display_.imageHash), oledImageHash_);
  Preferences prefs;
  if (prefs.begin(kNvsNs, false)) {
    prefs.putUChar("d_mode", static_cast<uint8_t>(display_.mode));
    prefs.putString("d_text", display_.text);
    prefs.putUInt("d_dur", display_.durationS);
    prefs.putUChar("d_drv", static_cast<uint8_t>(display_.driver));
    prefs.end();
  }
  xSemaphoreGive(mutex_);
}

bool ConfigManager::loadOledImage(uint8_t outBits[kOledImageBytes],
                                  char outHash[65]) const {
  if (!outBits || !outHash) return false;
  xSemaphoreTake(mutex_, portMAX_DELAY);
  if (!hasOledImage_) {
    outHash[0] = '\0';
    xSemaphoreGive(mutex_);
    return false;
  }
  Preferences prefs;
  bool ok = false;
  if (prefs.begin(kNvsNs, true)) {
    if (prefs.getBytesLength("d_img") == kOledImageBytes &&
        prefs.getBytes("d_img", outBits, kOledImageBytes) == kOledImageBytes) {
      copyStr(outHash, 65, oledImageHash_);
      ok = true;
    }
    prefs.end();
  }
  xSemaphoreGive(mutex_);
  return ok;
}

bool ConfigManager::saveOledImage(const uint8_t bits[kOledImageBytes],
                                  const char sha256[65], bool& outWroteFlash) {
  outWroteFlash = false;
  if (!bits || !sha256 || !isValidHexString(sha256, 64)) return false;
  xSemaphoreTake(mutex_, portMAX_DELAY);
  if (hasOledImage_ && strEq(oledImageHash_, sha256)) {
    // Identical image already persisted: skip flash write to prevent wear.
    xSemaphoreGive(mutex_);
    return true;
  }
  Preferences prefs;
  bool ok = false;
  if (prefs.begin(kNvsNs, false)) {
    const size_t wrote = prefs.putBytes("d_img", bits, kOledImageBytes);
    const size_t hWrote = prefs.putString("d_imgh", sha256);
    prefs.end();
    if (wrote == kOledImageBytes && hWrote == 64) {
      hasOledImage_ = true;
      copyStr(oledImageHash_, sizeof(oledImageHash_), sha256);
      display_.hasImage = true;
      copyStr(display_.imageHash, sizeof(display_.imageHash), sha256);
      outWroteFlash = true;
      ok = true;
    }
  }
  xSemaphoreGive(mutex_);
  return ok;
}

bool ConfigManager::factoryReset() {
  xSemaphoreTake(mutex_, portMAX_DELAY);
  Preferences prefs;
  bool ok = prefs.begin(kNvsNs, false);
  if (ok) {
    prefs.clear();
    prefs.end();
  }
  wifi_ = WifiCredentials{};
  cloud_ = CloudCredentials{};
  softApPass_[0] = '\0';
  pinSalt_[0] = '\0';
  pinHash_[0] = '\0';
  pinHmac_[0] = '\0';
  settings_ = SystemSettings{};
  display_ = DisplayState{};
  hasOledImage_ = false;
  oledImageHash_[0] = '\0';
  for (uint8_t i = 0; i < MAX_PAIRINGS; ++i) pairings_[i] = PairingRecord{};
  countersDirty_ = false;
  counterDirtyUpdates_ = 0;
  ensureDefaultsLocked();
  xSemaphoreGive(mutex_);
  return ok;
}

}  // namespace w2w
