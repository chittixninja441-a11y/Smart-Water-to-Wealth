#pragma once
#include <freertos/FreeRTOS.h>
#include <freertos/semphr.h>
#include <stdint.h>

#include "config.h"
#include "protocol_logic.h"
#include "types.h"

namespace w2w {

struct WifiCredentials {
  char ssid[33] = "";
  char password[65] = "";
};

struct CloudCredentials {
  char apiKey[64] = "";
  char databaseUrl[128] = "";
  char email[96] = "";
  char password[96] = "";
  char deviceId[40] = "w2w-esp32-01";
};

class ConfigManager {
 public:
  void begin();

  WifiCredentials wifi() const;
  bool setWifi(const char* ssid, const char* password);

  CloudCredentials cloud() const;
  bool setCloud(const char* apiKey, const char* dbUrl, const char* email,
                const char* password, const char* deviceId);
  bool hasCloudConfig() const;

  void deviceId(char* out, size_t outSize) const;
  void softApPassword(char* out, size_t outSize) const;
  bool setSoftApPassword(const char* pass);

  // PIN management:
  // Stores salted SHA-256 hash (pin_salt + pin_hash) for local verification,
  // AND retains the raw PIN in NVS (pin_hmac, never logged or returned) solely
  // because DATABASE_SCHEMA.md §4.1 uses HMAC_SHA256(key = PIN, ...) during
  // pairing challenge-response. Enable ESP32 Flash/NVS Encryption in production.
  bool getPinForHmac(char* out, size_t outSize) const;
  bool verifyPin(const char* candidate) const;
  bool setPin(const char* newPin);  // also revokes all pairings

  // Pairings (max MAX_PAIRINGS = 4; oldest evicted)
  uint8_t pairingCount() const;
  bool findPairing(const char* pairId, PairingRecord& out) const;
  bool addPairing(const char* pairId, const char* sessionKeyHex,
                  const char* clientName);
  bool updatePairingCounter(const char* pairId, uint64_t newCounter,
                            uint32_t nowMonoMs);
  void flushCountersIfDue(uint32_t nowMonoMs);
  void flushCountersNow();
  void revokeAllPairings();

  SystemSettings settings() const;
  void saveSettings(const SystemSettings& s);

  DisplayState displayConfig() const;
  void saveDisplayConfig(const DisplayState& d);

  bool loadOledImage(uint8_t outBits[kOledImageBytes], char outHash[65]) const;
  // Writes NVS flash ONLY when sha256 differs from the currently stored image.
  bool saveOledImage(const uint8_t bits[kOledImageBytes], const char sha256[65],
                     bool& outWroteFlash);

  bool factoryReset();

 private:
  void loadLocked();
  void savePairingsLocked();
  void saveCountersOnlyLocked();
  void ensureDefaultsLocked();
  void setPinLocked(const char* newPin);

  mutable SemaphoreHandle_t mutex_ = nullptr;
  WifiCredentials wifi_;
  CloudCredentials cloud_;
  char softApPass_[65] = "";
  char pinSalt_[33] = "";
  char pinHash_[65] = "";
  char pinHmac_[12] = "";
  SystemSettings settings_;
  DisplayState display_;
  bool hasOledImage_ = false;
  char oledImageHash_[65] = "";
  PairingRecord pairings_[MAX_PAIRINGS]{};
  uint32_t nextPairOrder_ = 1;
  bool countersDirty_ = false;
  uint32_t counterDirtyUpdates_ = 0;
  uint32_t counterFirstDirtyMs_ = 0;
};

}  // namespace w2w
