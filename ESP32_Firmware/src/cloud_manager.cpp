#include "cloud_manager.h"

#include <Arduino.h>
#include <ArduinoJson.h>
#include <WiFi.h>
#include <esp_system.h>
#include <esp_task_wdt.h>
#include <stdio.h>
#include <string.h>

#include "config.h"
#include "pins.h"
#include "protocol_logic.h"
#include "root_ca.h"
#include "version.h"

namespace w2w {

namespace {
constexpr uint32_t kMinHeapForNewTls = 36000u;
constexpr uint32_t kMinHeapForReusedTls = 24000u;
constexpr uint32_t kMaxKeepAliveIdleMs = 45000u;
constexpr uint32_t kTokenRefreshMarginMs = 300000u;  // 5 minutes before expiry
constexpr uint32_t kAuthRefreshCooldownMs = 30000u;
constexpr uint32_t kPermDeniedPollCooldownMs = 5000u;
constexpr uint32_t kPermDeniedDirtyCooldownMs = 15000u;
constexpr uint32_t kHeapDeferDelayMs = 1000u;
constexpr uint32_t kTelemetryHistoryEveryN = 5u;  // 5 * 3s = 15s (120 slots = 30 min)

void extractHost(const char* url, char* out, size_t outSize) {
  out[0] = '\0';
  if (!url) return;
  const char* p = strstr(url, "://");
  p = p ? p + 3 : url;
  size_t i = 0;
  while (p[i] && p[i] != '/' && p[i] != ':' && i + 1 < outSize) {
    out[i] = p[i];
    ++i;
  }
  out[i] = '\0';
}

// Helper to format floats into stack char buffers (avoids String heap churn).
void setFixedFloat(JsonObject obj, const char* key, float val, int decimals) {
  char buf[20];
  snprintf(buf, sizeof(buf), "%.*f", decimals, static_cast<double>(val));
  obj[key] = serialized(buf);
}

void writeTelemetryJson(const TelemetrySnapshot& s, uint32_t publishSeq,
                        JsonObject obj) {
  obj["seq"] = publishSeq;
  obj["ts"] = s.ts;
  obj["uptimeMs"] = s.uptimeMs;

  JsonObject gas = obj["gas"].to<JsonObject>();
  gas["raw"] = s.gas.raw;
  setFixedFloat(gas, "voltage", s.gas.voltage, 2);
  setFixedFloat(gas, "sensorVoltage", s.gas.sensorVoltage, 2);
  setFixedFloat(gas, "pct", s.gas.pct, 1);
  gas["state"] = toString(s.gas.state);
  gas["threshold"] = s.gas.threshold;
  gas["warmupLeftS"] = s.gas.warmupLeftS;

  JsonObject dht = obj["dht"].to<JsonObject>();
  setFixedFloat(dht, "tempC", s.dht.tempC, 1);
  setFixedFloat(dht, "humidity", s.dht.humidity, 1);
  dht["ok"] = s.dht.ok;
  dht["state"] = toString(s.dht.state);
  setFixedFloat(dht, "tempThresholdC", s.dht.tempThresholdC, 1);
  dht["ageMs"] = s.dht.ageMs;

  JsonObject turb = obj["turbidity"].to<JsonObject>();
  setFixedFloat(turb, "ntu", s.turbidity.ntu, 1);
  turb["simulated"] = s.turbidity.simulated;
  turb["source"] = s.turbidity.source;

  JsonObject wl = obj["waterLevel"].to<JsonObject>();
  wl["enabled"] = s.waterLevel.enabled;
  wl["lowerPct"] = s.waterLevel.lowerPct;
  wl["upperPct"] = s.waterLevel.upperPct;
  wl["lowerRaw"] = s.waterLevel.lowerRaw;
  wl["upperRaw"] = s.waterLevel.upperRaw;
  wl["lowerOffRaw"] = s.waterLevel.lowerOffRaw;
  wl["upperOffRaw"] = s.waterLevel.upperOffRaw;
  wl["state"] = toString(s.waterLevel.state);
  wl["lockLow"] = s.waterLevel.lockLow;
  wl["lockOverflow"] = s.waterLevel.lockOverflow;
  wl["lowerFault"] = s.waterLevel.lowerFault;
  wl["upperFault"] = s.waterLevel.upperFault;

  JsonObject net = obj["net"].to<JsonObject>();
  net["rssi"] = s.net.rssi;
  net["mode"] = toString(s.net.mode);
  net["ip"] = s.net.ip;
  net["cloud"] = s.net.cloud;
  net["wifi"] = s.net.wifi;

  obj["heap"] = s.heap;
}

void writeReportedJson(const ReportedState& r, JsonObject obj) {
  obj["revision"] = r.revision;
  obj["ts"] = r.ts;
  JsonObject s1 = obj["stage1"].to<JsonObject>();
  s1["on"] = r.stage1On;
  s1["speed"] = r.stage1Speed;
  s1["rampPct"] = r.stage1RampPct;
  s1["outputVerified"] = false;
  JsonObject s2 = obj["stage2"].to<JsonObject>();
  s2["monitoring"] = true;
  JsonObject s3 = obj["stage3"].to<JsonObject>();
  s3["on"] = r.stage3On;
  JsonObject s4 = obj["stage4"].to<JsonObject>();
  s4["on"] = r.stage4On;
  s4["speed"] = r.stage4Speed;
  s4["rampPct"] = r.stage4RampPct;
  s4["outputVerified"] = false;
  JsonObject s5 = obj["stage5"].to<JsonObject>();
  s5["on"] = r.stage5On;
  obj["emergency"] = r.emergency;
  obj["safetyLock"] = toString(r.safetyLock);
  obj["powerBudgetVerified"] = r.powerBudgetVerified;
  JsonObject bz = obj["buzzer"].to<JsonObject>();
  bz["silenced"] = r.buzzerSilenced;
  bz["silenceLeftS"] = r.buzzerSilenceLeftS;
  bz["testPattern"] = toString(r.buzzerTestPattern);
  JsonObject lease = obj["controlLease"].to<JsonObject>();
  lease["source"] = toString(r.controlLease.source);
  lease["holder"] = r.controlLease.holder;
  lease["untilMs"] = r.controlLease.untilMs;
}

void writeSettingsJson(const SystemSettings& s, JsonObject obj) {
  obj["gasThresholdRaw"] = s.gasThresholdRaw;
  obj["gasHysteresisRaw"] = s.gasHysteresisRaw;
  obj["gasWarmupS"] = s.gasWarmupS;
  setFixedFloat(obj, "tempThresholdC", s.tempThresholdC, 1);
  setFixedFloat(obj, "tempHysteresisC", s.tempHysteresisC, 1);
  obj["telemetryIntervalMs"] = s.telemetryIntervalMs;
  obj["commandPollMs"] = s.commandPollMs;
  obj["failsafeTimeoutS"] = s.failsafeTimeoutS;
  obj["failsafeAction"] = toString(s.failsafeAction);
  obj["motorMaxRunS"] = s.motorMaxRunS;
  obj["autoShutdownOnGas"] = s.autoShutdownOnGas;
  obj["autoShutdownOnTemp"] = s.autoShutdownOnTemp;
  obj["connectionMode"] = toString(s.connectionMode);
  obj["controlLeaseS"] = s.controlLeaseS;
  obj["allowSimultaneousMotors"] = s.allowSimultaneousMotors;
}

void writeDisplayJson(const DisplayState& d, JsonObject obj) {
  obj["mode"] = toString(d.mode);
  obj["text"] = d.text;
  obj["durationS"] = d.durationS;
  obj["driver"] = toString(d.driver);
  if (d.i2cAddress > 0) {
    char addrBuf[8];
    snprintf(addrBuf, sizeof(addrBuf), "0x%02X", d.i2cAddress);
    obj["i2cAddress"] = addrBuf;
  } else {
    obj["i2cAddress"] = "";
  }
  obj["detected"] = d.detected;
  obj["appliedAt"] = d.appliedAt;
  obj["revision"] = d.revision;
}

void writeDiagJson(const DiagReport& d, JsonObject obj) {
  obj["seq"] = d.seq;
  obj["ts"] = d.ts;
  obj["uptimeMs"] = d.uptimeMs;
  obj["overall"] = toString(d.overall);
  obj["source"] = toString(d.source);
  obj["freeHeap"] = d.freeHeap;
  obj["resetReason"] = d.resetReason;
  obj["abnormalResets"] = d.abnormalResets;
  obj["buzzerChirped"] = d.buzzerChirped;
  JsonObject chk = obj["checks"].to<JsonObject>();
  auto putCheck = [&](const char* key, const DiagCheckItem& item) {
    JsonObject c = chk[key].to<JsonObject>();
    c["status"] = toString(item.status);
    c["detail"] = item.detail;
  };
  putCheck("oled", d.oled);
  putCheck("dht11", d.dht11);
  putCheck("mq2", d.mq2);
  putCheck("nvs", d.nvs);
  putCheck("network", d.network);
  putCheck("memory", d.memory);
  putCheck("buzzer", d.buzzer);
  putCheck("waterLower", d.waterLower);
  putCheck("waterUpper", d.waterUpper);
  putCheck("l298n", d.l298n);
  putCheck("relays", d.relays);
}

void writeEmergencyJson(const EmergencyState& e, JsonObject obj) {
  obj["latched"] = e.latched;
  obj["cause"] = toString(e.cause);
  obj["reason"] = e.reason;
  obj["by"] = e.by;
  obj["since"] = e.since;
  obj["resetBy"] = e.resetBy;
  obj["resetAt"] = e.resetAt;
}

void writeAlertJson(const AlertRecord& a, JsonObject obj) {
  obj["type"] = toString(a.type);
  obj["active"] = a.active;
  obj["level"] = toString(a.level);
  obj["message"] = a.message;
  setFixedFloat(obj, "value", a.value, 1);
  obj["since"] = a.since;
  obj["clearedAt"] = a.clearedAt;
}

String urlEncodeForm(const String& in) {
  String out;
  out.reserve(in.length() + 16);
  const char* hex = "0123456789ABCDEF";
  for (size_t i = 0; i < in.length(); ++i) {
    char c = in[i];
    if ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
        (c >= '0' && c <= '9') || c == '-' || c == '_' || c == '.' ||
        c == '~') {
      out += c;
    } else {
      out += '%';
      out += hex[(static_cast<uint8_t>(c) >> 4) & 0x0F];
      out += hex[static_cast<uint8_t>(c) & 0x0F];
    }
  }
  return out;
}

uint32_t randomPermille() { return esp_random() % 1001u; }
}  // namespace

void CloudManager::begin(ConfigManager& cfg, SharedState& shared,
                         CommandProcessor& cmdProc, WifiManager& wifi,
                         const char* resetReason, bool safeMode) {
  cfg_ = &cfg;
  shared_ = &shared;
  cmdProc_ = &cmdProc;
  wifi_ = &wifi;
  resetReason_ = resetReason ? resetReason : "UNKNOWN";
  safeMode_ = safeMode;

  if (safeMode_) {
    Serial.println("[CLOUD] Disabled in SAFE_MODE");
    setState(CloudState::DISCONNECTED);
    return;
  }

  // Strictly verify TLS against Google Trust Services root CAs (NO setInsecure).
  tls_.setCACert(kGoogleRootCAs);
  tls_.setHandshakeTimeout(10);
  tlsInitialized_ = true;

  // Enable HTTP/1.1 keep-alive to reuse the RTDB TLS session across requests.
  // Dead sockets (e.g. closed by Firebase/hotspot, start_ssl_client: -1) are
  // detected, torn down, and retried once cleanly on a fresh TLS connection.
  http_.setReuse(true);
  http_.setConnectTimeout(8000);
  http_.setTimeout(10000);

  xTaskCreatePinnedToCore(taskTrampoline, "w2w_cloud", CLOUD_TASK_STACK_BYTES,
                          this, 1, &task_, CLOUD_TASK_CORE);
}

void CloudManager::taskTrampoline(void* arg) {
  static_cast<CloudManager*>(arg)->taskLoop();
}

void CloudManager::setState(CloudState st) {
  state_ = st;
  if (shared_) {
    shared_->setCloudState(st, st == CloudState::ONLINE);
  }
}

void CloudManager::resetSession() {
  sessionResetRequested_.store(true, std::memory_order_release);
}

void CloudManager::applyPendingSessionReset() {
  if (!sessionResetRequested_.exchange(false, std::memory_order_acq_rel)) {
    return;
  }
  resetTlsSocket();
  idToken_ = "";
  refreshToken_ = "";
  tokenObtainedMs_ = 0;
  tokenExpiresMs_ = 0;
  lastAuthRefreshMs_ = 0;
  tokenRefreshNeeded_ = false;
  bootstrapped_ = false;
  staleCommandsCleared_ = false;
  metaBootAtSynced_ = false;
  lastPollMs_ = 0;
  lastWifiSecretPollMs_ = 0;
  lastFeedbackPollMs_ = 0;
  netRetry_.reset();
  nextNetAttemptMs_ = 0;
  nextHeapAttemptMs_ = 0;
  authBackoffMs_ = 5000u;
  nextAuthAttemptMs_ = 0;
  permDeniedPollUntilMs_ = 0;
  permDeniedDirtyUntilMs_ = 0;
  ntpWaitStartMs_ = 0;
  lastTransportFail_ = false;
  lastHeapDeferred_ = false;
  lastPermDenied_ = false;
  lastServerTransientFail_ = false;
  lastAuthError_ = HttpAuthErrorKind::NONE;
  inFlightCount_ = 0;
  ackRingHead_ = 0;
  ackRingCount_ = 0;
  historyPending_ = false;
  pendingHistoryPublishSeq_ = 0;
  for (size_t i = 0; i < 6; ++i) {
    retryAcks_[i] = PendingAckRetry{};
  }
  hasPendingAlertLog_ = false;
  pendingAlertLogAttempts_ = 0;
  pendingAlertLog_ = AlertLogEvent{};
  setState(cfg_ && cfg_->hasCloudConfig() ? CloudState::CONNECTING
                                          : CloudState::DISCONNECTED);
  Serial.println("[CLOUD] Credentials updated; session reset");
}

void CloudManager::resetTlsSocket() {
  http_.end();
  tls_.stop();
  currentHost_[0] = '\0';
  lastTlsOkMs_ = 0;
}

void CloudManager::recordNetSuccess() {
  netRetry_.reset();
  nextNetAttemptMs_ = 0;
  if (shared_) {
    shared_->setLastCloudOkMonoMs(millis());
  }
  if (bootstrapped_ && state_ != CloudState::ONLINE) {
    setState(CloudState::ONLINE);
  }
}

void CloudManager::recordNetFailure(const char* context) {
  const bool showBackoff = netRetry_.recordFailure();
  const uint32_t delayMs = netRetry_.nextRetryDelayMs(randomPermille());
  nextNetAttemptMs_ = millis() + delayMs;
  if (showBackoff) {
    setState(CloudState::BACKOFF);
  }
  Serial.printf("[CLOUD] %s failure %u/%u -> retry in %lums (state=%s)\n",
                context, netRetry_.consecutiveFailures,
                CloudRetryPolicy::kBackoffThreshold,
                static_cast<unsigned long>(delayMs), toString(state_));
}

void CloudManager::handleHttpError(const char* method, const char* url, int code,
                                   const String& resp, bool countAsNetFailure) {
  char safePath[128];
  extractUrlPathNoQuery(url, safePath, sizeof(safePath));
  lastAuthError_ = classifyHttpAuthError(code, resp.c_str());

  if (lastAuthError_ == HttpAuthErrorKind::PERMISSION_DENIED) {
    lastPermDenied_ = true;
    Serial.printf(
        "[CLOUD] Permission denied (HTTP %d) on %s %s — check RTDB rules (token kept)\n",
        code, method, safePath);
    return;
  }

  if (lastAuthError_ == HttpAuthErrorKind::TOKEN_EXPIRED) {
    Serial.printf(
        "[CLOUD] Auth token expired/invalid (HTTP %d) on %s %s — refreshing token\n",
        code, method, safePath);
    tokenRefreshNeeded_ = true;
    return;
  }

  if (lastAuthError_ == HttpAuthErrorKind::UNKNOWN_401) {
    const uint32_t nowMs = millis();
    if (static_cast<uint32_t>(nowMs - lastAuthRefreshMs_) >=
        kAuthRefreshCooldownMs) {
      Serial.printf(
          "[CLOUD] HTTP 401 on %s %s (reason unclear) — trying token refresh\n",
          method, safePath);
      tokenRefreshNeeded_ = true;
    } else {
      lastPermDenied_ = true;
      Serial.printf(
          "[CLOUD] HTTP 401 on %s %s right after refresh — likely rules denial (token kept)\n",
          method, safePath);
    }
    return;
  }

  if (code == 408 || code == 429 || code >= 500) {
    lastServerTransientFail_ = true;
    Serial.printf("[CLOUD] Transient HTTP %d on %s %s (%lums)\n", code, method,
                  safePath, static_cast<unsigned long>(lastReqMs_));
    if (countAsNetFailure) {
      recordNetFailure("Server HTTP");
    }
    return;
  }

  Serial.printf("[CLOUD] HTTP %d on %s %s (%lums)\n", code, method, safePath,
                static_cast<unsigned long>(lastReqMs_));
}

bool CloudManager::ensureHttpsHost(const char* url) {
  char host[96];
  extractHost(url, host, sizeof(host));
  if (!host[0]) return false;
  if (!strEq(host, currentHost_)) {
    resetTlsSocket();
    copyStr(currentHost_, sizeof(currentHost_), host);
  }
  return true;
}

bool CloudManager::httpRequest(const char* method, const char* url,
                               const char* contentType, const char* body,
                               int& outCode, String& outResp,
                               bool countAsNetFailure) {
  outCode = -1;
  outResp = "";
  lastTransportFail_ = false;
  lastHeapDeferred_ = false;
  lastPermDenied_ = false;
  lastServerTransientFail_ = false;
  lastAuthError_ = HttpAuthErrorKind::NONE;

  esp_task_wdt_reset();
  if (!tlsInitialized_ || !url || strncmp(url, "https://", 8) != 0) {
    lastTransportFail_ = true;
    return false;
  }

  char host[96];
  extractHost(url, host, sizeof(host));
  if (!host[0]) {
    lastTransportFail_ = true;
    return false;
  }

  char safePath[128];
  extractUrlPathNoQuery(url, safePath, sizeof(safePath));

  // Proactively recycle idle keep-alive socket before Firebase/NAT drops it.
  if (strEq(host, currentHost_) && lastTlsOkMs_ != 0 &&
      static_cast<uint32_t>(millis() - lastTlsOkMs_) >= kMaxKeepAliveIdleMs) {
    resetTlsSocket();
  }

  for (uint8_t attempt = 0; attempt < 2; ++attempt) {
    const bool sameHost = strEq(host, currentHost_);
    bool wasReused = sameHost && tls_.connected();

    // Discard socket if unexpected unread bytes sit in buffer before sending.
    if (wasReused && tls_.available() > 0) {
      resetTlsSocket();
      wasReused = false;
    }

    // Check heap separately from network failures.
    const uint32_t minHeap =
        wasReused ? kMinHeapForReusedTls : kMinHeapForNewTls;
    const uint32_t freeHeap = ESP.getFreeHeap();
    if (freeHeap < minHeap) {
      lowHeapDeferrals_++;
      lastHeapDeferred_ = true;
      nextHeapAttemptMs_ = millis() + kHeapDeferDelayMs;
      const uint32_t nowLog = millis();
      if (lastLowHeapLogMs_ == 0 ||
          static_cast<uint32_t>(nowLog - lastLowHeapLogMs_) >= 5000u) {
        lastLowHeapLogMs_ = nowLog;
        Serial.printf(
            "[CLOUD] Low heap (%luB < %luB, min=%luB, maxAlloc=%luB), deferring TLS (#%lu; not a network failure)\n",
            static_cast<unsigned long>(freeHeap),
            static_cast<unsigned long>(minHeap),
            static_cast<unsigned long>(ESP.getMinFreeHeap()),
            static_cast<unsigned long>(ESP.getMaxAllocHeap()),
            static_cast<unsigned long>(lowHeapDeferrals_));
      }
      return false;
    }

    if (!ensureHttpsHost(url)) {
      lastTransportFail_ = true;
      return false;
    }

    if (!http_.begin(tls_, url)) {
      resetTlsSocket();
      if (attempt == 0 && wasReused) {
        deadSocketRetries_++;
        Serial.printf("[CLOUD] Stale keep-alive begin failed on %s; retrying fresh\n",
                      safePath);
        continue;
      }
      lastTransportFail_ = true;
      if (countAsNetFailure) recordNetFailure("HTTP begin");
      return false;
    }

    if (contentType && contentType[0]) {
      http_.addHeader("Content-Type", contentType);
    }

    const uint8_t* payload =
        body ? reinterpret_cast<const uint8_t*>(body) : nullptr;
    const size_t len = body ? strlen(body) : 0;

    const uint32_t reqStartMs = millis();
    if (strEq(method, "GET")) outCode = http_.GET();
    else if (strEq(method, "PUT")) {
      outCode = http_.PUT(const_cast<uint8_t*>(payload), len);
    } else if (strEq(method, "POST")) {
      outCode = http_.POST(const_cast<uint8_t*>(payload), len);
    } else if (strEq(method, "DELETE")) {
      outCode = http_.sendRequest("DELETE");
    } else {
      resetTlsSocket();
      lastTransportFail_ = true;
      return false;
    }
    lastReqMs_ = static_cast<uint32_t>(millis() - reqStartMs);
    esp_task_wdt_reset();

    if (outCode > 0) {
      outResp = http_.getString();
      if (outCode >= 200 && outCode < 300) {
        // Keep TLS socket open for HTTP/1.1 keep-alive reuse.
        http_.end();
        if (wasReused) {
          reuseHitCount_++;
        } else {
          tlsHandshakeCount_++;
        }
        if (tls_.connected()) {
          lastTlsOkMs_ = millis();
        } else {
          currentHost_[0] = '\0';
          lastTlsOkMs_ = 0;
        }
        if (lastReqMs_ >= 1500u) {
          Serial.printf(
              "[CLOUD] Slow %s %s HTTP %d (%lums, reused=%c, heap=%lu)\n",
              method, safePath, outCode, static_cast<unsigned long>(lastReqMs_),
              wasReused ? 'Y' : 'N',
              static_cast<unsigned long>(ESP.getFreeHeap()));
        }
        recordNetSuccess();
        return true;
      }

      // Non-2xx response: close socket cleanly so no stale state lingers.
      resetTlsSocket();
      handleHttpError(method, url, outCode, outResp, countAsNetFailure);
      return false;
    }

    // outCode <= 0: transport error (or server closed reused keep-alive socket).
    char tlsErr[128] = "";
    const int tlsCode = tls_.lastError(tlsErr, sizeof(tlsErr));
    resetTlsSocket();

    if (attempt == 0 && shouldRetryDeadKeepAlive(method, wasReused, outCode)) {
      deadSocketRetries_++;
      Serial.printf(
          "[CLOUD] Dead keep-alive socket on %s %s (code=%d tlsErr=%d); retrying fresh\n",
          method, safePath, outCode, tlsCode);
      esp_task_wdt_reset();
      continue;
    }

    lastTransportFail_ = true;
    esp_task_wdt_reset();
    IPAddress resolved;
    const bool dnsOk = WiFi.hostByName(host, resolved) == 1;
    esp_task_wdt_reset();
    Serial.printf(
        "[CLOUD] %s %s %s failed code=%d ms=%lu reused=%c rssi=%d dns=%s(%s) tlsErr=%d(%s) ntp=%s heap=%lu min=%lu\n",
        method, host, safePath, outCode, static_cast<unsigned long>(lastReqMs_),
        wasReused ? 'Y' : 'N', WiFi.RSSI(), dnsOk ? "OK" : "FAIL",
        dnsOk ? resolved.toString().c_str() : "0.0.0.0", tlsCode,
        tlsErr[0] ? tlsErr : "none",
        (wifi_ && wifi_->ntpSynced()) ? "YES" : "NO",
        static_cast<unsigned long>(ESP.getFreeHeap()),
        static_cast<unsigned long>(ESP.getMinFreeHeap()));
    if (countAsNetFailure) {
      recordNetFailure("TLS transport");
    }
    return false;
  }

  lastTransportFail_ = true;
  return false;
}

bool CloudManager::signIn(const CloudCredentials& creds) {
  setState(CloudState::AUTHENTICATING);
  String url = String("https://identitytoolkit.googleapis.com/v1/"
                      "accounts:signInWithPassword?key=") +
               creds.apiKey;
  JsonDocument doc;
  doc["email"] = creds.email;
  doc["password"] = creds.password;
  doc["returnSecureToken"] = true;
  String body;
  serializeJson(doc, body);

  int code = -1;
  String resp;
  bool ok = httpRequest("POST", url.c_str(), "application/json", body.c_str(),
                        code, resp, /*countAsNetFailure=*/false);
  if (!ok) {
    if (lastHeapDeferred_) {
      setState(CloudState::CONNECTING);
      return false;
    }
    Serial.printf("[CLOUD] Auth failed HTTP %d\n", code);
    idToken_ = "";
    refreshToken_ = "";
    tokenRefreshNeeded_ = false;
    setState(code == 400 || code == 401 || code == 403 ? CloudState::AUTH_FAILED
                                                       : CloudState::BACKOFF);
    return false;
  }

  JsonDocument respDoc;
  if (deserializeJson(respDoc, resp) != DeserializationError::Ok ||
      respDoc["idToken"].isNull() || respDoc["refreshToken"].isNull()) {
    Serial.println("[CLOUD] Auth response parse error");
    setState(CloudState::AUTH_FAILED);
    return false;
  }

  idToken_ = respDoc["idToken"].as<String>();
  refreshToken_ = respDoc["refreshToken"].as<String>();
  const uint32_t expS = respDoc["expiresIn"].as<String>().toInt();
  tokenExpiresMs_ = (expS > 60u ? expS : 3600u) * 1000u;
  tokenObtainedMs_ = millis();
  lastAuthRefreshMs_ = tokenObtainedMs_;
  tokenRefreshNeeded_ = false;
  authBackoffMs_ = 5000u;
  lastPollMs_ = 0;
  lastWifiSecretPollMs_ = 0;
  lastFeedbackPollMs_ = 0;
  netRetry_.reset();
  Serial.println("[CLOUD] Authenticated with Firebase Identity Toolkit");
  return true;
}

bool CloudManager::refreshIdToken(const CloudCredentials& creds) {
  if (refreshToken_.isEmpty()) return signIn(creds);
  String url = String("https://securetoken.googleapis.com/v1/token?key=") +
               creds.apiKey;
  String body = String("grant_type=refresh_token&refresh_token=") +
                urlEncodeForm(refreshToken_);
  int code = -1;
  String resp;
  bool ok = httpRequest("POST", url.c_str(),
                        "application/x-www-form-urlencoded", body.c_str(), code,
                        resp, /*countAsNetFailure=*/false);
  if (!ok) {
    if (lastHeapDeferred_) return false;
    if (lastTransportFail_ || lastServerTransientFail_) {
      Serial.printf("[CLOUD] Token refresh transient error HTTP %d; keeping token\n",
                    code);
      recordNetFailure("Token refresh");
      return false;
    }
    Serial.printf("[CLOUD] Token refresh failed HTTP %d; clearing for sign-in\n",
                  code);
    idToken_ = "";
    refreshToken_ = "";
    tokenRefreshNeeded_ = false;
    return false;
  }
  JsonDocument respDoc;
  if (deserializeJson(respDoc, resp) != DeserializationError::Ok ||
      respDoc["id_token"].isNull()) {
    idToken_ = "";
    tokenRefreshNeeded_ = false;
    return false;
  }
  idToken_ = respDoc["id_token"].as<String>();
  if (!respDoc["refresh_token"].isNull()) {
    refreshToken_ = respDoc["refresh_token"].as<String>();
  }
  const uint32_t expS = respDoc["expires_in"].as<String>().toInt();
  tokenExpiresMs_ = (expS > 60u ? expS : 3600u) * 1000u;
  tokenObtainedMs_ = millis();
  lastAuthRefreshMs_ = tokenObtainedMs_;
  tokenRefreshNeeded_ = false;
  Serial.println("[CLOUD] ID token refreshed");
  return true;
}

bool CloudManager::bootstrapAfterAuth(const CloudCredentials& creds) {
  static TelemetrySnapshot snap;
  shared_->readInto(snap);

  // 1. Heartbeat first to obtain server timestamp anchor if NTP unsynced.
  if (!publishHeartbeat(creds, snap, true)) {
    if (lastTransportFail_ || lastHeapDeferred_ || lastServerTransientFail_ ||
        tokenRefreshNeeded_) {
      return false;
    }
  }

  // 2. Write meta identity node.
  const uint64_t bootAt =
      wifi_->ntpSynced() ? wifi_->bootEpochMs() : shared_->bootServerEpochMs();
  if (bootAt > 0) metaBootAtSynced_ = true;

  JsonDocument metaDoc;
  metaDoc["deviceId"] = creds.deviceId;
  metaDoc["name"] = FW_DEVICE_NAME;
  metaDoc["fwVersion"] = FW_VERSION;
  metaDoc["board"] = FW_BOARD;
  metaDoc["pinProfile"] = Pins::kPinProfileName;
  metaDoc["bootAt"] = bootAt;
  metaDoc["resetReason"] = resetReason_;
  String metaBody;
  serializeJson(metaDoc, metaBody);

  String base = String(creds.databaseUrl) + "/devices/" + creds.deviceId;
  int code = -1;
  String resp;
  if (!httpRequest("PUT", (base + "/meta.json?auth=" + idToken_).c_str(),
                   "application/json", metaBody.c_str(), code, resp)) {
    return false;
  }

  // 3. Delete stale commands/ and acknowledgements/ on first auth after boot.
  int cmdDelCode = -1;
  int ackDelCode = -1;
  if (!staleCommandsCleared_) {
    const bool delCmdOk =
        httpRequest("DELETE", (base + "/commands.json?auth=" + idToken_).c_str(),
                    nullptr, nullptr, cmdDelCode, resp);
    if (!delCmdOk && (lastTransportFail_ || lastHeapDeferred_ ||
                      lastServerTransientFail_ || tokenRefreshNeeded_)) {
      return false;
    }
    if (delCmdOk || lastPermDenied_) {
      staleCommandsCleared_ = true;
    }
  }
  httpRequest("DELETE",
              (base + "/acknowledgements.json?auth=" + idToken_).c_str(),
              nullptr, nullptr, ackDelCode, resp);
  if (lastTransportFail_ || lastHeapDeferred_ || lastServerTransientFail_ ||
      tokenRefreshNeeded_) {
    return false;
  }

  Serial.printf(
      "[CLOUD] Bootstrap complete (meta written, cmdDel=%d ackDel=%d heap=%lu)\n",
      cmdDelCode, ackDelCode, static_cast<unsigned long>(ESP.getFreeHeap()));

  inFlightCount_ = 0;
  ackRingHead_ = 0;
  ackRingCount_ = 0;
  telemetryPublishSeq_ = 0;
  historySlotSeq_ = 0;
  historyPending_ = false;
  shared_->markAllCloudNodesDirty();
  bootstrapped_ = true;
  return true;
}

bool CloudManager::isInFlight(const char* cmdId) const {
  for (uint8_t i = 0; i < inFlightCount_; ++i) {
    if (strEq(inFlight_[i], cmdId)) return true;
  }
  return false;
}

void CloudManager::addInFlight(const char* cmdId) {
  if (inFlightCount_ < 24 && !isInFlight(cmdId)) {
    copyStr(inFlight_[inFlightCount_++], 32, cmdId);
  }
}

void CloudManager::removeInFlight(const char* cmdId) {
  for (uint8_t i = 0; i < inFlightCount_; ++i) {
    if (strEq(inFlight_[i], cmdId)) {
      inFlightCount_--;
      if (i != inFlightCount_) {
        copyStr(inFlight_[i], 32, inFlight_[inFlightCount_]);
      }
      return;
    }
  }
}

bool CloudManager::consumePendingWifi(char* outSsid, size_t ssidSize,
                                      char* outPass, size_t passSize,
                                      bool& outReboot) {
  if (!pendingWifiReady_.load(std::memory_order_acquire)) return false;
  copyStr(outSsid, ssidSize, pendingWifiSsid_);
  copyStr(outPass, passSize, pendingWifiPass_);
  outReboot = pendingWifiReboot_;
  pendingWifiPass_[0] = '\0';
  pendingWifiReady_.store(false, std::memory_order_release);
  return true;
}

bool CloudManager::pollAdminWifiSecret(const CloudCredentials& creds) {
  if (pendingWifiReady_.load(std::memory_order_acquire)) return false;
  String url = String(creds.databaseUrl) + "/adminSecrets/" + creds.deviceId +
               "/wifi.json?auth=" + idToken_;
  int code = -1;
  String resp;
  if (!httpRequest("GET", url.c_str(), nullptr, nullptr, code, resp, false)) {
    return false;
  }
  if (resp.length() == 0 || resp == "null") {
    return false;
  }

  JsonDocument doc;
  if (deserializeJson(doc, resp) != DeserializationError::Ok ||
      !doc.is<JsonObject>()) {
    return false;
  }
  const char* ssid = doc["ssid"] | "";
  const char* pass = doc["password"] | "";
  const bool wantReboot = doc["reboot"] | true;
  if (ssid[0] == '\0' || strlen(ssid) > 32 || strlen(pass) > 63) {
    return false;
  }

  // Delete secret from Firebase immediately before handing to Core 1.
  int delCode = -1;
  String delResp;
  httpRequest("DELETE", url.c_str(), nullptr, nullptr, delCode, delResp, false);

  copyStr(pendingWifiSsid_, sizeof(pendingWifiSsid_), ssid);
  copyStr(pendingWifiPass_, sizeof(pendingWifiPass_), pass);
  pendingWifiReboot_ = wantReboot;
  pendingWifiReady_.store(true, std::memory_order_release);
  Serial.printf("[CLOUD] Received admin Wi-Fi switch for SSID '%s' (secret deleted from RTDB)\n",
                pendingWifiSsid_);
  return true;
}

bool CloudManager::consumePendingFeedback(char* outName, size_t nameSize,
                                          uint8_t& outRating) {
  if (!pendingFbReady_.load(std::memory_order_acquire)) return false;
  copyStr(outName, nameSize, pendingFbName_);
  outRating = pendingFbRating_;
  pendingFbReady_.store(false, std::memory_order_release);
  return true;
}

bool CloudManager::pollLatestFeedback(const CloudCredentials& creds) {
  if (pendingFbReady_.load(std::memory_order_acquire)) return false;
  String url = String(creds.databaseUrl) +
               "/feedback.json?orderBy=%22%24key%22&limitToLast=1&auth=" +
               idToken_;
  int code = -1;
  String resp;
  const bool ok =
      httpRequest("GET", url.c_str(), nullptr, nullptr, code, resp, false);
  if (!ok) {
    Serial.printf("[FB] Poll failed HTTP %d resp=%.80s\n", code, resp.c_str());
    return false;
  }
  if (resp.length() == 0 || resp == "null") {
    if (!feedbackSeeded_) {
      Serial.println("[FB] Seeded (no entries yet)");
    }
    feedbackSeeded_ = true;
    return false;
  }

  JsonDocument doc;
  if (deserializeJson(doc, resp) != DeserializationError::Ok ||
      !doc.is<JsonObject>()) {
    Serial.printf("[FB] JSON parse error HTTP %d resp=%.80s\n", code,
                  resp.c_str());
    return false;
  }
  JsonObject obj = doc.as<JsonObject>();
  JsonObject::iterator it = obj.begin();
  if (it == obj.end()) {
    feedbackSeeded_ = true;
    return false;
  }
  const char* key = it->key().c_str();
  JsonObject entry = it->value().as<JsonObject>();
  if (!key || key[0] == '\0' || entry.isNull()) return false;

  if (!feedbackSeeded_) {
    copyStr(lastFeedbackKey_, sizeof(lastFeedbackKey_), key);
    feedbackSeeded_ = true;
    Serial.printf("[FB] Seeded latest key='%s'\n", lastFeedbackKey_);
    return false;
  }
  if (strcmp(key, lastFeedbackKey_) == 0) {
    return false;
  }
  copyStr(lastFeedbackKey_, sizeof(lastFeedbackKey_), key);

  const char* rawName = entry["name"] | "Friend";
  char clean[25];
  size_t outLen = 0;
  for (size_t i = 0; rawName[i] != '\0' && outLen < sizeof(clean) - 1; ++i) {
    const unsigned char c = static_cast<unsigned char>(rawName[i]);
    if (c >= 32 && c <= 126) clean[outLen++] = static_cast<char>(c);
  }
  clean[outLen] = '\0';
  if (outLen == 0) copyStr(clean, sizeof(clean), "Friend");

  int rating = entry["rating"] | 5;
  if (rating < 1) rating = 1;
  if (rating > 5) rating = 5;

  copyStr(pendingFbName_, sizeof(pendingFbName_), clean);
  pendingFbRating_ = static_cast<uint8_t>(rating);
  pendingFbReady_.store(true, std::memory_order_release);
  Serial.printf("[CLOUD] New feedback from '%s' (%d/5)\n", pendingFbName_,
                rating);
  return true;
}

bool CloudManager::pollCommands(const CloudCredentials& creds,
                                uint8_t& outEnqueued) {
  outEnqueued = 0;
  String url = String(creds.databaseUrl) + "/devices/" + creds.deviceId +
               "/commands.json?auth=" + idToken_;
  int code = -1;
  String resp;
  if (!httpRequest("GET", url.c_str(), nullptr, nullptr, code, resp)) {
    if (lastPermDenied_) {
      permDeniedPollUntilMs_ = millis() + kPermDeniedPollCooldownMs;
    }
    return false;
  }
  if (resp.isEmpty() || resp == "null") return true;

  JsonDocument doc;
  if (deserializeJson(doc, resp) != DeserializationError::Ok ||
      !doc.is<JsonObject>()) {
    return true;
  }

  const uint64_t nowEpoch = wifi_->nowEpochMs();
  const uint64_t nowMono = static_cast<uint64_t>(millis());
  for (JsonPairConst kv : doc.as<JsonObjectConst>()) {
    const char* key = kv.key().c_str();
    if (!key || !key[0] || isInFlight(key)) continue;

    if (!kv.value().is<JsonObjectConst>()) continue;
    JsonObjectConst cmdObj = kv.value().as<JsonObjectConst>();
    CommandInput cmd;
    parseCommandJson(cmdObj, false, nullptr, creds.deviceId, nowEpoch, nowMono,
                     cmd);
    // Schema requirement: commandId must equal the RTDB key.
    if (!strEq(cmd.commandId, key)) {
      cmd.schemaValid = false;
      copyStr(cmd.commandId, sizeof(cmd.commandId), key);
    }
    if (cmdProc_->enqueueCloud(cmd)) {
      addInFlight(key);
      outEnqueued++;
    }
  }
  return true;
}

void CloudManager::recordAckId(const char* cmdId) {
  if (!cmdId || !isValidCommandId(cmdId)) return;
  copyStr(ackRing_[ackRingHead_], 32, cmdId);
  ackRingHead_ = static_cast<uint8_t>((ackRingHead_ + 1) % 32);
  if (ackRingCount_ < 32) {
    ackRingCount_++;
  }
}

bool CloudManager::pruneOneAck(const CloudCredentials& creds) {
  if (ackRingCount_ <= ACK_KEEP_COUNT) return false;
  const uint8_t oldestIdx =
      static_cast<uint8_t>((ackRingHead_ + 32 - ackRingCount_) % 32);
  char oldId[32];
  copyStr(oldId, sizeof(oldId), ackRing_[oldestIdx]);
  if (!oldId[0] || !isValidCommandId(oldId)) {
    ackRingCount_--;
    return false;
  }

  String delUrl = String(creds.databaseUrl) + "/devices/" + creds.deviceId +
                  "/acknowledgements/" + oldId + ".json?auth=" + idToken_;
  int code = -1;
  String resp;
  const bool delOk =
      httpRequest("DELETE", delUrl.c_str(), nullptr, nullptr, code, resp);
  if (delOk || code == 404) {
    ackRingCount_--;
  }
  return true;
}

bool CloudManager::processAcks(const CloudCredentials& creds, uint8_t maxAcks,
                               uint8_t& outProcessed) {
  bool anyErr = false;
  outProcessed = 0;
  String base = String(creds.databaseUrl) + "/devices/" + creds.deviceId;

  auto uploadAck = [&](const CommandAck& ack) -> bool {
    if (!isValidCommandId(ack.commandId)) {
      Serial.println("[CLOUD] Skipping ACK with invalid commandId");
      return true;
    }
    JsonDocument doc;
    writeAckJson(ack, doc.to<JsonObject>());
    String body;
    serializeJson(doc, body);

    int code = -1;
    String resp;
    String ackUrl =
        base + "/acknowledgements/" + ack.commandId + ".json?auth=" + idToken_;
    const bool ackOk =
        httpRequest("PUT", ackUrl.c_str(), "application/json", body.c_str(),
                    code, resp);
    if (ackOk) {
      recordAckId(ack.commandId);
      if (!ack.mirrorToCloud) {
        String cmdUrl =
            base + "/commands/" + ack.commandId + ".json?auth=" + idToken_;
        int delCode = -1;
        String delResp;
        const bool delOk = httpRequest("DELETE", cmdUrl.c_str(), nullptr,
                                       nullptr, delCode, delResp);
        if (delOk || delCode == 404) {
          removeInFlight(ack.commandId);
        }
      }
      return true;
    }

    // Do NOT delete/drop on auth expiration, heap defer, or transport/5xx errors.
    const bool transient = lastTransportFail_ || lastHeapDeferred_ ||
                           lastServerTransientFail_ || tokenRefreshNeeded_;
    const bool permanent4xx = !transient && !lastPermDenied_ &&
                              code >= 400 && code < 500 && code != 401 &&
                              code != 403 && code != 408 && code != 429;
    if (permanent4xx && !ack.mirrorToCloud) {
      String cmdUrl =
          base + "/commands/" + ack.commandId + ".json?auth=" + idToken_;
      httpRequest("DELETE", cmdUrl.c_str(), nullptr, nullptr, code, resp);
      removeInFlight(ack.commandId);
      return true;
    }
    anyErr = true;
    return false;
  };

  // First retry previously failed ack uploads (up to 4 attempts each).
  for (size_t i = 0; i < 6 && outProcessed < maxAcks; ++i) {
    if (!retryAcks_[i].used) continue;
    ++outProcessed;
    if (uploadAck(retryAcks_[i].ack)) {
      retryAcks_[i] = PendingAckRetry{};
    } else {
      if (!lastHeapDeferred_ && !tokenRefreshNeeded_) {
        retryAcks_[i].attempts++;
      }
      if (retryAcks_[i].attempts >= 4) {
        if (!retryAcks_[i].ack.mirrorToCloud) {
          removeInFlight(retryAcks_[i].ack.commandId);
        }
        retryAcks_[i] = PendingAckRetry{};
      }
      if (lastTransportFail_ || lastHeapDeferred_ || tokenRefreshNeeded_) {
        return false;
      }
    }
  }

  CommandAck ack;
  while (outProcessed < maxAcks && !lastTransportFail_ && !lastHeapDeferred_ &&
         !tokenRefreshNeeded_ &&
         (cmdProc_->popCloudAck(ack) || shared_->popAckMirror(ack))) {
    ++outProcessed;
    if (!uploadAck(ack)) {
      for (size_t i = 0; i < 6; ++i) {
        if (!retryAcks_[i].used) {
          retryAcks_[i].used = true;
          retryAcks_[i].attempts = lastHeapDeferred_ ? 0 : 1;
          retryAcks_[i].ack = ack;
          break;
        }
      }
      if (lastTransportFail_ || lastHeapDeferred_ || tokenRefreshNeeded_) {
        return false;
      }
    }
  }
  return !anyErr;
}

bool CloudManager::pushUrgentDirtyNodes(const CloudCredentials& creds,
                                        const TelemetrySnapshot& snap,
                                        bool& outDidWork) {
  outDidWork = false;
  CloudDirtyFlags df = shared_->consumeDirtyFlags();

  // Put back non-urgent flags immediately; only send reportedState & emergency here.
  if (df.settings) shared_->requeueSettingsDirty();
  if (df.display) shared_->requeueDisplayDirty();
  if (df.diag) shared_->requeueDiagDirty();
  for (size_t i = 0; i < static_cast<size_t>(AlertType::COUNT); ++i) {
    if (df.alerts[i]) shared_->requeueAlertDirty(static_cast<AlertType>(i));
  }

  if (!df.reported && !df.emergency) return true;

  if (permDeniedDirtyUntilMs_ != 0 &&
      static_cast<int32_t>(millis() - permDeniedDirtyUntilMs_) < 0) {
    if (df.reported) shared_->requeueReportedDirty();
    if (df.emergency) shared_->requeueEmergencyDirty();
    return true;
  }

  String base = String(creds.databaseUrl) + "/devices/" + creds.deviceId;
  int code = -1;
  String resp;
  bool ok = true;

  auto sendUrgent = [&](const char* path, JsonDocument& doc) -> bool {
    outDidWork = true;
    String body;
    serializeJson(doc, body);
    if (!httpRequest("PUT", (base + path + "?auth=" + idToken_).c_str(),
                     "application/json", body.c_str(), code, resp)) {
      if (lastPermDenied_) {
        permDeniedDirtyUntilMs_ = millis() + kPermDeniedDirtyCooldownMs;
      }
      ok = false;
      return false;
    }
    return true;
  };

  if (df.emergency) {
    JsonDocument doc;
    writeEmergencyJson(snap.emergency, doc.to<JsonObject>());
    if (!sendUrgent("/emergency.json", doc)) {
      shared_->requeueEmergencyDirty();
      if (df.reported) shared_->requeueReportedDirty();
      return false;
    }
  }
  if (df.reported) {
    JsonDocument doc;
    writeReportedJson(snap.reported, doc.to<JsonObject>());
    if (!sendUrgent("/reportedState.json", doc)) {
      shared_->requeueReportedDirty();
      return false;
    }
  }
  return ok;
}

bool CloudManager::pushOneBackgroundDirtyNode(const CloudCredentials& creds,
                                              const TelemetrySnapshot& snap,
                                              bool& outDidWork) {
  outDidWork = false;
  if (permDeniedDirtyUntilMs_ != 0 &&
      static_cast<int32_t>(millis() - permDeniedDirtyUntilMs_) < 0) {
    return true;
  }

  CloudDirtyFlags df = shared_->consumeDirtyFlags();
  // Always keep urgent flags intact for pushUrgentDirtyNodes.
  if (df.reported) shared_->requeueReportedDirty();
  if (df.emergency) shared_->requeueEmergencyDirty();

  String base = String(creds.databaseUrl) + "/devices/" + creds.deviceId;
  int code = -1;
  String resp;

  auto restoreRemaining = [&](bool keepSettings, bool keepDisplay, bool keepDiag,
                              size_t skipAlertIdx) {
    if (keepSettings && df.settings) shared_->requeueSettingsDirty();
    if (keepDisplay && df.display) shared_->requeueDisplayDirty();
    if (keepDiag && df.diag) shared_->requeueDiagDirty();
    for (size_t i = 0; i < static_cast<size_t>(AlertType::COUNT); ++i) {
      if (i != skipAlertIdx && df.alerts[i]) {
        shared_->requeueAlertDirty(static_cast<AlertType>(i));
      }
    }
  };

  auto sendBg = [&](const char* path, JsonDocument& doc) -> bool {
    outDidWork = true;
    String body;
    serializeJson(doc, body);
    if (!httpRequest("PUT", (base + path + "?auth=" + idToken_).c_str(),
                     "application/json", body.c_str(), code, resp)) {
      if (lastPermDenied_) {
        permDeniedDirtyUntilMs_ = millis() + kPermDeniedDirtyCooldownMs;
      }
      return false;
    }
    return true;
  };

  if (df.settings) {
    restoreRemaining(false, true, true, static_cast<size_t>(AlertType::COUNT));
    JsonDocument doc;
    writeSettingsJson(snap.settings, doc.to<JsonObject>());
    if (!sendBg("/settings.json", doc)) {
      shared_->requeueSettingsDirty();
      return false;
    }
    return true;
  }

  if (df.display) {
    restoreRemaining(false, false, true, static_cast<size_t>(AlertType::COUNT));
    JsonDocument doc;
    writeDisplayJson(snap.display, doc.to<JsonObject>());
    if (!sendBg("/display.json", doc)) {
      shared_->requeueDisplayDirty();
      return false;
    }
    return true;
  }

  if (df.diag && snap.diag.seq > 0) {
    restoreRemaining(false, false, false, static_cast<size_t>(AlertType::COUNT));
    JsonDocument doc;
    writeDiagJson(snap.diag, doc.to<JsonObject>());
    if (!sendBg("/diag.json", doc)) {
      shared_->requeueDiagDirty();
      return false;
    }
    return true;
  }

  for (size_t i = 0; i < static_cast<size_t>(AlertType::COUNT); ++i) {
    if (!df.alerts[i]) continue;
    restoreRemaining(false, false, false, i);
    JsonDocument doc;
    writeAlertJson(snap.alerts[i], doc.to<JsonObject>());
    char path[64];
    snprintf(path, sizeof(path), "/alerts/active/%s.json",
             toString(static_cast<AlertType>(i)));
    if (!sendBg(path, doc)) {
      shared_->requeueAlertDirty(static_cast<AlertType>(i));
      return false;
    }
    return true;
  }

  if (!hasPendingAlertLog_) {
    if (shared_->popAlertLogEvent(pendingAlertLog_)) {
      hasPendingAlertLog_ = true;
      pendingAlertLogAttempts_ = 0;
    }
  }
  if (hasPendingAlertLog_) {
    JsonDocument doc;
    writeAlertJson(pendingAlertLog_.record, doc.to<JsonObject>());
    char path[48];
    snprintf(path, sizeof(path), "/alerts/log/a%02lu.json",
             static_cast<unsigned long>(pendingAlertLog_.slotIndex % ALERT_LOG_SIZE));
    if (sendBg(path, doc)) {
      hasPendingAlertLog_ = false;
      pendingAlertLogAttempts_ = 0;
      return true;
    }
    if (!lastHeapDeferred_ && !tokenRefreshNeeded_) {
      pendingAlertLogAttempts_++;
    }
    if (pendingAlertLogAttempts_ >= 4) {
      hasPendingAlertLog_ = false;
      pendingAlertLogAttempts_ = 0;
    }
    return false;
  }

  return true;
}

bool CloudManager::publishTelemetryLatest(const CloudCredentials& creds,
                                          const TelemetrySnapshot& snap) {
  const uint32_t nextSeq = telemetryPublishSeq_ + 1u;
  JsonDocument doc;
  writeTelemetryJson(snap, nextSeq, doc.to<JsonObject>());
  String body;
  serializeJson(doc, body);

  String url = String(creds.databaseUrl) + "/devices/" + creds.deviceId +
               "/telemetry/latest.json?auth=" + idToken_;
  int code = -1;
  String resp;
  if (!httpRequest("PUT", url.c_str(), "application/json", body.c_str(), code,
                   resp)) {
    return false;
  }

  telemetryPublishSeq_ = nextSeq;
  if (shouldWriteTelemetryHistory(telemetryPublishSeq_, kTelemetryHistoryEveryN)) {
    historyPending_ = true;
    pendingHistoryPublishSeq_ = telemetryPublishSeq_;
  }

  const uint32_t nowLog = millis();
  if (lastOkSummaryLogMs_ == 0 ||
      static_cast<uint32_t>(nowLog - lastOkSummaryLogMs_) >= 30000u) {
    lastOkSummaryLogMs_ = nowLog;
    Serial.printf(
        "[CLOUD] OK seq=%lu hb=%lu req=%lums heap=%lu min=%lu maxAlloc=%lu reuse=%lu hs=%lu deadRetry=%lu heapDefer=%lu fail=%u\n",
        static_cast<unsigned long>(telemetryPublishSeq_),
        static_cast<unsigned long>(hbSeq_),
        static_cast<unsigned long>(lastReqMs_),
        static_cast<unsigned long>(ESP.getFreeHeap()),
        static_cast<unsigned long>(ESP.getMinFreeHeap()),
        static_cast<unsigned long>(ESP.getMaxAllocHeap()),
        static_cast<unsigned long>(reuseHitCount_),
        static_cast<unsigned long>(tlsHandshakeCount_),
        static_cast<unsigned long>(deadSocketRetries_),
        static_cast<unsigned long>(lowHeapDeferrals_),
        netRetry_.consecutiveFailures);
  }
  return true;
}

bool CloudManager::publishTelemetryHistory(const CloudCredentials& creds,
                                           const TelemetrySnapshot& snap) {
  if (!historyPending_) return true;
  JsonDocument doc;
  writeTelemetryJson(snap, pendingHistoryPublishSeq_, doc.to<JsonObject>());
  String body;
  serializeJson(doc, body);

  char slotPath[64];
  snprintf(slotPath, sizeof(slotPath), "/telemetry/history/s%03lu.json",
           static_cast<unsigned long>(historySlotSeq_ % TELEMETRY_HISTORY_SIZE));
  String url = String(creds.databaseUrl) + "/devices/" + creds.deviceId +
               slotPath + "?auth=" + idToken_;
  int code = -1;
  String resp;
  if (!httpRequest("PUT", url.c_str(), "application/json", body.c_str(), code,
                   resp)) {
    return false;
  }
  historySlotSeq_++;
  historyPending_ = false;
  return true;
}

bool CloudManager::publishHeartbeat(const CloudCredentials& creds,
                                    const TelemetrySnapshot& snap,
                                    bool calibrateBootTime) {
  const uint32_t nextHb = hbSeq_ + 1u;
  JsonDocument doc;
  doc["seq"] = nextHb;
  doc["uptimeMs"] = snap.uptimeMs;
  doc["ts"] = snap.ts;
  JsonObject sv = doc["serverTs"].to<JsonObject>();
  sv[".sv"] = "timestamp";
  doc["online"] = true;
  doc["fw"] = FW_VERSION;
  doc["mode"] = toString(snap.net.mode);
  doc["rssi"] = snap.net.rssi;
  String body;
  serializeJson(doc, body);

  String url = String(creds.databaseUrl) + "/devices/" + creds.deviceId +
               "/heartbeat.json?auth=" + idToken_;
  int code = -1;
  String resp;
  if (!httpRequest("PUT", url.c_str(), "application/json", body.c_str(), code,
                   resp)) {
    return false;
  }

  hbSeq_ = nextHb;
  if (calibrateBootTime && !resp.isEmpty()) {
    JsonDocument rdoc;
    if (deserializeJson(rdoc, resp) == DeserializationError::Ok &&
        !rdoc["serverTs"].isNull()) {
      const uint64_t srvMs = rdoc["serverTs"].as<uint64_t>();
      const uint64_t upMs = static_cast<uint64_t>(millis());
      if (srvMs > upMs) {
        shared_->setBootServerEpochMs(srvMs - upMs);
      }
    }
  }
  return true;
}

void CloudManager::taskLoop() {
  esp_task_wdt_add(nullptr);
  Serial.printf("[CLOUD] Task started on core %d (keep-alive enabled)\n",
                xPortGetCoreID());

  for (;;) {
    esp_task_wdt_reset();
    applyPendingSessionReset();
    const uint32_t nowMs = millis();

    SystemSettings settings = cfg_->settings();
    if (settings.connectionMode == ConnectionMode::LOCAL ||
        !cfg_->hasCloudConfig()) {
      if (state_ != CloudState::DISCONNECTED) {
        resetTlsSocket();
        setState(CloudState::DISCONNECTED);
      }
      vTaskDelay(pdMS_TO_TICKS(500));
      continue;
    }

    if (WiFi.status() != WL_CONNECTED) {
      ntpWaitStartMs_ = millis();
      nextNetAttemptMs_ = 0;
      nextHeapAttemptMs_ = 0;
      lastPollMs_ = 0;
      lastWifiSecretPollMs_ = 0;
      lastFeedbackPollMs_ = 0;
      netRetry_.reset();
      if (state_ != CloudState::CONNECTING) {
        resetTlsSocket();
        setState(CloudState::CONNECTING);
      }
      vTaskDelay(pdMS_TO_TICKS(500));
      continue;
    }

    if (ntpWaitStartMs_ == 0) ntpWaitStartMs_ = millis();

    // Wait briefly for NTP time sync so TLS certificate validity checks pass
    // (fallback after 20 s in case UDP port 123 is blocked on a hotspot).
    const uint32_t nowNtpMs = millis();
    if (idToken_.isEmpty() && !wifi_->ntpSynced() &&
        static_cast<uint32_t>(nowNtpMs - ntpWaitStartMs_) < 20000u) {
      static uint32_t lastNtpLogMs = 0;
      if (static_cast<uint32_t>(nowNtpMs - lastNtpLogMs) >= 5000u) {
        lastNtpLogMs = nowNtpMs;
        Serial.println("[CLOUD] Waiting for NTP time sync before TLS...");
      }
      vTaskDelay(pdMS_TO_TICKS(500));
      continue;
    }

    // Heap deferral pause (separate from network backoff/state).
    if (nextHeapAttemptMs_ != 0 &&
        static_cast<int32_t>(millis() - nextHeapAttemptMs_) < 0) {
      vTaskDelay(pdMS_TO_TICKS(100));
      continue;
    }
    nextHeapAttemptMs_ = 0;

    // Network jittered retry pause.
    if (nextNetAttemptMs_ != 0 &&
        static_cast<int32_t>(millis() - nextNetAttemptMs_) < 0) {
      vTaskDelay(pdMS_TO_TICKS(100));
      continue;
    }

    CloudCredentials creds = cfg_->cloud();

    // Authenticate or refresh token (proactively 5 min before expiry, or on TOKEN_EXPIRED).
    if (idToken_.isEmpty()) {
      if (static_cast<int32_t>(nowMs - nextAuthAttemptMs_) < 0) {
        vTaskDelay(pdMS_TO_TICKS(200));
        continue;
      }
      if (!signIn(creds)) {
        if (!lastHeapDeferred_) {
          nextAuthAttemptMs_ = millis() + authBackoffMs_;
          authBackoffMs_ =
              authBackoffMs_ < 60000u ? authBackoffMs_ * 2u : 60000u;
          if (authBackoffMs_ > 60000u) authBackoffMs_ = 60000u;
        }
        vTaskDelay(pdMS_TO_TICKS(200));
        continue;
      }
    } else if (tokenRefreshNeeded_ ||
               (tokenExpiresMs_ > kTokenRefreshMarginMs &&
                static_cast<uint32_t>(nowMs - tokenObtainedMs_) >=
                    (tokenExpiresMs_ - kTokenRefreshMarginMs))) {
      if (!refreshIdToken(creds)) {
        if (!lastHeapDeferred_ && !lastTransportFail_ &&
            !lastServerTransientFail_) {
          nextAuthAttemptMs_ = millis() + 2000u;
        }
        vTaskDelay(pdMS_TO_TICKS(200));
        continue;
      }
    }

    if (!bootstrapped_) {
      if (!bootstrapAfterAuth(creds)) {
        if (!lastHeapDeferred_ && !lastTransportFail_ &&
            !lastServerTransientFail_) {
          nextAuthAttemptMs_ = millis() + 3000u;
        }
        vTaskDelay(pdMS_TO_TICKS(250));
        continue;
      }
      setState(CloudState::ONLINE);
      const uint32_t tNow = millis();
      lastPollMs_ = tNow - static_cast<uint32_t>(settings.commandPollMs);
      lastTelemetryMs_ =
          tNow - static_cast<uint32_t>(settings.telemetryIntervalMs);
      lastHeartbeatMs_ = tNow;
      lastFeedbackPollMs_ = tNow - 8000u;
    }

    // One-time update of meta.bootAt if NTP synced after initial bootstrap.
    if (!metaBootAtSynced_ && wifi_->ntpSynced()) {
      JsonDocument metaDoc;
      metaDoc["deviceId"] = creds.deviceId;
      metaDoc["name"] = FW_DEVICE_NAME;
      metaDoc["fwVersion"] = FW_VERSION;
      metaDoc["board"] = FW_BOARD;
      metaDoc["pinProfile"] = Pins::kPinProfileName;
      metaDoc["bootAt"] = wifi_->bootEpochMs();
      metaDoc["resetReason"] = resetReason_;
      String metaBody;
      serializeJson(metaDoc, metaBody);
      String metaUrl = String(creds.databaseUrl) + "/devices/" +
                       creds.deviceId + "/meta.json?auth=" + idToken_;
      int code = -1;
      String resp;
      if (httpRequest("PUT", metaUrl.c_str(), "application/json",
                      metaBody.c_str(), code, resp)) {
        metaBootAtSynced_ = true;
      } else if (lastPermDenied_) {
        metaBootAtSynced_ = true;  // Do not loop on denied meta write.
      }
      continue;
    }

    // ---------------- Priority-scheduled RTDB loop ----------------
    // Priority 1: Drain up to 2 pending ACKs immediately (no blocking prune).
    uint8_t acksSent = 0;
    processAcks(creds, 2, acksSent);
    if (acksSent > 0 || lastTransportFail_ || lastHeapDeferred_ ||
        tokenRefreshNeeded_) {
      vTaskDelay(pdMS_TO_TICKS(10));
      continue;
    }

    // Priority 2: Poll commands promptly on schedule.
    const bool pollAllowed =
        permDeniedPollUntilMs_ == 0 ||
        static_cast<int32_t>(millis() - permDeniedPollUntilMs_) >= 0;
    if (pollAllowed &&
        static_cast<uint32_t>(millis() - lastPollMs_) >=
            static_cast<uint32_t>(settings.commandPollMs)) {
      lastPollMs_ = millis();
      uint8_t enqueued = 0;
      pollCommands(creds, enqueued);
      if (enqueued > 0) {
        // Yield briefly so core 1 executes the command and queues its ACK,
        // then Priority 1 sends the ACK immediately on the next turn.
        vTaskDelay(pdMS_TO_TICKS(25));
        continue;
      }
      if (lastTransportFail_ || lastHeapDeferred_ || tokenRefreshNeeded_) {
        vTaskDelay(pdMS_TO_TICKS(10));
        continue;
      }
    }

    static TelemetrySnapshot snap;
    shared_->readInto(snap);

    // Priority 3a: Urgent state updates (emergency latch & reportedState).
    bool urgentWork = false;
    pushUrgentDirtyNodes(creds, snap, urgentWork);
    if (urgentWork) {
      vTaskDelay(pdMS_TO_TICKS(10));
      continue;
    }

    // Priority 4: Heartbeat (every 2x telemetryIntervalMs, e.g. 6s).
    if (static_cast<uint32_t>(millis() - lastHeartbeatMs_) >=
        static_cast<uint32_t>(settings.telemetryIntervalMs) * 2u) {
      lastHeartbeatMs_ = millis();
      publishHeartbeat(creds, snap, !shared_->bootServerEpochMs());
      vTaskDelay(pdMS_TO_TICKS(10));
      continue;
    }

    // Priority 5: Telemetry latest (every telemetryIntervalMs, e.g. 3s).
    if (static_cast<uint32_t>(millis() - lastTelemetryMs_) >=
        static_cast<uint32_t>(settings.telemetryIntervalMs)) {
      lastTelemetryMs_ = millis();
      publishTelemetryLatest(creds, snap);
      vTaskDelay(pdMS_TO_TICKS(10));
      continue;
    }

    // Priority 3b: At most ONE background dirty node (settings/display/alert/log).
    bool bgWork = false;
    pushOneBackgroundDirtyNode(creds, snap, bgWork);
    if (bgWork) {
      vTaskDelay(pdMS_TO_TICKS(10));
      continue;
    }

    // Priority 6: Telemetry history (every 5th publish -> ~15s, sequential slots).
    if (historyPending_) {
      publishTelemetryHistory(creds, snap);
      vTaskDelay(pdMS_TO_TICKS(10));
      continue;
    }

    // Priority 7: Check for pending Admin Wi-Fi switch every 10s when idle.
    if (static_cast<uint32_t>(millis() - lastWifiSecretPollMs_) >= 10000u) {
      lastWifiSecretPollMs_ = millis();
      if (pollAdminWifiSecret(creds)) {
        vTaskDelay(pdMS_TO_TICKS(10));
        continue;
      }
    }

    // Priority 8: Poll latest exhibition feedback every 8s when idle.
    if (static_cast<uint32_t>(millis() - lastFeedbackPollMs_) >= 8000u) {
      lastFeedbackPollMs_ = millis();
      if (pollLatestFeedback(creds)) {
        vTaskDelay(pdMS_TO_TICKS(10));
        continue;
      }
    }

    // Priority 9: Prune at most ONE old ACK from RTDB ring when otherwise idle.
    if (pruneOneAck(creds)) {
      vTaskDelay(pdMS_TO_TICKS(10));
      continue;
    }

    vTaskDelay(pdMS_TO_TICKS(25));
  }
}

}  // namespace w2w
