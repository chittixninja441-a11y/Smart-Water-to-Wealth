#include "wifi_manager.h"

#include <Arduino.h>
#include <WiFi.h>
#include <stdio.h>
#include <string.h>
#include <time.h>

#include "config.h"
#include "protocol_logic.h"

namespace w2w {

void WifiManager::begin(const ConfigManager& cfg, ConnectionMode mode) {
  WiFi.persistent(false);
  WiFi.setAutoReconnect(false);
  WiFi.setSleep(false);  // Avoid modem-sleep TLS/select timeouts in AP+STA mode.

  WifiCredentials creds = cfg.wifi();
  const bool hasCreds = creds.ssid[0] != '\0';
  const bool wantAp =
      (mode != ConnectionMode::CLOUD) || !hasCreds;

  WiFi.mode(wantAp ? WIFI_AP_STA : WIFI_STA);

  uint8_t mac[6]{};
  WiFi.macAddress(mac);
  snprintf(apSsid_, sizeof(apSsid_), "W2W-Setup-%02X%02X", mac[4], mac[5]);
  cfg.softApPassword(apPass_, sizeof(apPass_));

  if (wantAp) {
    startAp(apPass_);
  }
  if (hasCreds) {
    startStaAttempt(creds, millis());
  } else {
    Serial.printf("[WIFI] No STA creds; SoftAP %s ready at 192.168.4.1\n",
                  apSsid_);
  }
}

void WifiManager::startAp(const char* password) {
  if (apActive_) return;
  const uint32_t nowMs = millis();
  if (apTriedOnce_ && static_cast<uint32_t>(nowMs - lastApAttemptMs_) < 10000u) {
    return;
  }
  apTriedOnce_ = true;
  lastApAttemptMs_ = nowMs;
  if (!password || strlen(password) < 8) {
    Serial.println("[WIFI] SoftAP passphrase must be 8-63 chars; AP disabled");
    return;
  }
  WiFi.mode(WIFI_AP_STA);
  bool ok = WiFi.softAP(apSsid_, password);
  apActive_ = ok;
  if (ok) {
    Serial.printf("[WIFI] SoftAP active: SSID=%s IP=%s\n", apSsid_,
                  WiFi.softAPIP().toString().c_str());
  } else {
    Serial.println("[WIFI] SoftAP failed to start; retrying in 10s");
  }
}

void WifiManager::stopAp() {
  if (!apActive_) return;
  WiFi.softAPdisconnect(true);
  apActive_ = false;
  Serial.println("[WIFI] SoftAP stopped");
}

void WifiManager::startStaAttempt(const WifiCredentials& creds,
                                  uint32_t nowMonoMs) {
  lastAttemptMs_ = nowMonoMs;
  staConnecting_ = true;
  Serial.printf("[WIFI] Connecting to STA '%s'...\n", creds.ssid);
  WiFi.begin(creds.ssid, creds.password);
}

void WifiManager::checkNtp() {
  if (!staConnected_) return;
  if (!ntpStarted_) {
    configTime(0, 0, NTP_SERVER_1, NTP_SERVER_2);
    ntpStarted_ = true;
  }
  if (!ntpSynced_) {
    time_t now = time(nullptr);
    if (static_cast<int64_t>(now) >= NTP_VALID_EPOCH_S) {
      ntpSynced_ = true;
      const uint64_t nowMs = static_cast<uint64_t>(now) * 1000ULL;
      const uint64_t upMs = static_cast<uint64_t>(millis());
      bootEpochMs_ = nowMs > upMs ? (nowMs - upMs) : 1ULL;
      Serial.printf("[NTP] Synced epoch=%llu bootAt=%llu\n",
                    static_cast<unsigned long long>(nowMs),
                    static_cast<unsigned long long>(bootEpochMs_));
    }
  }
}

void WifiManager::update(uint32_t nowMonoMs, ConnectionMode mode,
                         const WifiCredentials& creds) {
  const bool hasCreds = creds.ssid[0] != '\0';
  const wl_status_t st = WiFi.status();

  if (st == WL_CONNECTED) {
    if (!staConnected_) {
      staConnected_ = true;
      staConnecting_ = false;
      staFailedOnce_ = false;
      backoffMs_ = 12000u;
      Serial.printf("[WIFI] STA connected IP=%s RSSI=%d\n",
                    WiFi.localIP().toString().c_str(), WiFi.RSSI());
    }
    checkNtp();
  } else {
    if (staConnected_) {
      staConnected_ = false;
      staConnecting_ = false;
      staFailedOnce_ = true;
      lastAttemptMs_ = nowMonoMs;
      Serial.println("[WIFI] STA disconnected; scheduling reconnect");
    }
    if (hasCreds &&
        static_cast<uint32_t>(nowMonoMs - lastAttemptMs_) >= backoffMs_) {
      if (staConnecting_) {
        staFailedOnce_ = true;
        backoffMs_ = backoffMs_ < 30000u ? backoffMs_ * 2u : 30000u;
        if (backoffMs_ > 30000u) backoffMs_ = 30000u;
      }
      startStaAttempt(creds, nowMonoMs);
    }
  }

  const bool needAp =
      (mode != ConnectionMode::CLOUD) || !hasCreds || (!staConnected_ && staFailedOnce_);
  if (needAp && !apActive_) {
    startAp(apPass_);
  } else if (!needAp && apActive_ && staConnected_) {
    stopAp();
  }
}

int32_t WifiManager::rssi() const {
  return staConnected_ ? WiFi.RSSI() : 0;
}

void WifiManager::ipString(char* out, size_t outSize) const {
  if (staConnected_) {
    copyStr(out, outSize, WiFi.localIP().toString().c_str());
  } else if (apActive_) {
    copyStr(out, outSize, WiFi.softAPIP().toString().c_str());
  } else {
    copyStr(out, outSize, "0.0.0.0");
  }
}

uint64_t WifiManager::nowEpochMs() const {
  if (!ntpSynced_) return 0;
  time_t now = time(nullptr);
  if (static_cast<int64_t>(now) < NTP_VALID_EPOCH_S) return 0;
  return static_cast<uint64_t>(now) * 1000ULL;
}

}  // namespace w2w
