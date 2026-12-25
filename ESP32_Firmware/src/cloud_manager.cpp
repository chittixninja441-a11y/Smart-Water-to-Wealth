#include "cloud_manager.h"

#include <Arduino.h>
#include <ArduinoJson.h>
#include <WiFi.h>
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
constexpr uint32_t kMinHeapForTls = 36000u;
constexpr uint32_t kTokenRefreshMarginMs = 300000u;  // 5 minutes before expiry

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

void writeTelemetryJson(const TelemetrySnapshot& s, JsonObject obj) {
  obj["seq"] = s.seq;
  obj["ts"] = s.ts;
  obj["uptimeMs"] = s.uptimeMs;

  JsonObject gas = obj["gas"].to<JsonObject>();
  gas["raw"] = s.gas.raw;
  gas["voltage"] = serialized(String(s.gas.voltage, 2));
  gas["sensorVoltage"] = serialized(String(s.gas.sensorVoltage, 2));
  gas["pct"] = serialized(String(s.gas.pct, 1));
  gas["state"] = toString(s.gas.state);
  gas["threshold"] = s.gas.threshold;
  gas["warmupLeftS"] = s.gas.warmupLeftS;

  JsonObject dht = obj["dht"].to<JsonObject>();
  dht["tempC"] = serialized(String(s.dht.tempC, 1));
  dht["humidity"] = serialized(String(s.dht.humidity, 1));
  dht["ok"] = s.dht.ok;
  dht["state"] = toString(s.dht.state);
  dht["tempThresholdC"] = serialized(String(s.dht.tempThresholdC, 1));
  dht["ageMs"] = s.dht.ageMs;

  JsonObject turb = obj["turbidity"].to<JsonObject>();
  turb["ntu"] = serialized(String(s.turbidity.ntu, 1));
  turb["simulated"] = s.turbidity.simulated;
  turb["source"] = s.turbidity.source;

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
  JsonObject lease = obj["controlLease"].to<JsonObject>();
  lease["source"] = toString(r.controlLease.source);
  lease["holder"] = r.controlLease.holder;
  lease["untilMs"] = r.controlLease.untilMs;
}

void writeSettingsJson(const SystemSettings& s, JsonObject obj) {
  obj["gasThresholdRaw"] = s.gasThresholdRaw;
  obj["gasHysteresisRaw"] = s.gasHysteresisRaw;
  obj["gasWarmupS"] = s.gasWarmupS;
  obj["tempThresholdC"] = serialized(String(s.tempThresholdC, 1));
  obj["tempHysteresisC"] = serialized(String(s.tempHysteresisC, 1));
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
  obj["value"] = serialized(String(a.value, 1));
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
  // Disable HTTPClient connection reuse: Arduino-ESP32 2.0.17 + WiFiClientSecure
  // hits start_ssl_client: -1 when reusing a socket closed by Firebase/hotspots.
  http_.setReuse(false);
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

bool CloudManager::ensureHttpsHost(const char* url) {
  char host[96];
  extractHost(url, host, sizeof(host));
  if (!host[0]) return false;
  if (!strEq(host, currentHost_)) {
    http_.end();
    tls_.stop();
    copyStr(currentHost_, sizeof(currentHost_), host);
  }
  return true;
}

bool CloudManager::httpRequest(const char* method, const char* url,
                               const char* contentType, const char* body,
                               int& outCode, String& outResp) {
  outCode = -1;
  outResp = "";
  lastTransportFail_ = false;
  esp_task_wdt_reset();
  if (!tlsInitialized_ || !url || strncmp(url, "https://", 8) != 0) {
    lastTransportFail_ = true;
    return false;
  }
  if (ESP.getFreeHeap() < kMinHeapForTls) {
    Serial.printf("[CLOUD] Low heap (%luB), deferring TLS\n",
                  static_cast<unsigned long>(ESP.getFreeHeap()));
    lastTransportFail_ = true;
    return false;
  }
  if (!ensureHttpsHost(url)) {
    lastTransportFail_ = true;
    return false;
  }

  if (!http_.begin(tls_, url)) {
    currentHost_[0] = '\0';
    lastTransportFail_ = true;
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
  else if (strEq(method, "PUT")) outCode = http_.PUT(const_cast<uint8_t*>(payload), len);
  else if (strEq(method, "POST")) outCode = http_.POST(const_cast<uint8_t*>(payload), len);
  else if (strEq(method, "DELETE")) outCode = http_.sendRequest("DELETE");
  else {
    http_.end();
    lastTransportFail_ = true;
    return false;
  }
  const uint32_t elapsedMs = static_cast<uint32_t>(millis() - reqStartMs);
  esp_task_wdt_reset();

  if (outCode > 0) {
    outResp = http_.getString();
    http_.end();
    tls_.stop();
    if (outCode >= 200 && outCode < 300) {
      netBackoffMs_ = 5000u;
      nextNetAttemptMs_ = 0;
      shared_->setLastCloudOkMonoMs(millis());
      return true;
    }
    Serial.printf("[CLOUD] %s %s HTTP %d (%lums)\n", method, currentHost_,
                  outCode, static_cast<unsigned long>(elapsedMs));
  } else {
    lastTransportFail_ = true;
    char tlsErr[128] = "";
    int tlsCode = tls_.lastError(tlsErr, sizeof(tlsErr));
    http_.end();
    tls_.stop();
    esp_task_wdt_reset();
    IPAddress resolved;
    bool dnsOk = WiFi.hostByName(currentHost_, resolved) == 1;
    esp_task_wdt_reset();
    Serial.printf(
        "[CLOUD] %s %s failed code=%d ms=%lu rssi=%d dns=%s(%s) tlsErr=%d(%s) ntp=%s heap=%lu\n",
        method, currentHost_, outCode, static_cast<unsigned long>(elapsedMs),
        WiFi.RSSI(), dnsOk ? "OK" : "FAIL",
        dnsOk ? resolved.toString().c_str() : "0.0.0.0", tlsCode,
        tlsErr[0] ? tlsErr : "none",
        (wifi_ && wifi_->ntpSynced()) ? "YES" : "NO",
        static_cast<unsigned long>(ESP.getFreeHeap()));
    currentHost_[0] = '\0';
  }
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
                        code, resp);
  if (!ok) {
    Serial.printf("[CLOUD] Auth failed HTTP %d\n", code);
    idToken_ = "";
    refreshToken_ = "";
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
  backoffMs_ = 5000u;
  Serial.println("[CLOUD] Authenticated with Firebase Identity Toolkit");
  return true;
}

bool CloudManager::refreshIdToken(const CloudCredentials& creds) {
  if (refreshToken_.isEmpty()) return signIn(creds);
  String url = String("https://securetoken.googleapis.com/v1/token?key=") +
               creds.apiKey;
  String body =
      String("grant_type=refresh_token&refresh_token=") +
      urlEncodeForm(refreshToken_);
  int code = -1;
  String resp;
  bool ok = httpRequest("POST", url.c_str(),
                        "application/x-www-form-urlencoded", body.c_str(), code,
                        resp);
  if (!ok) {
    Serial.printf("[CLOUD] Token refresh failed HTTP %d; re-authenticating\n",
                  code);
    idToken_ = "";
    refreshToken_ = "";
    return false;
  }
  JsonDocument respDoc;
  if (deserializeJson(respDoc, resp) != DeserializationError::Ok ||
      respDoc["id_token"].isNull()) {
    idToken_ = "";
    return false;
  }
  idToken_ = respDoc["id_token"].as<String>();
  if (!respDoc["refresh_token"].isNull()) {
    refreshToken_ = respDoc["refresh_token"].as<String>();
  }
  const uint32_t expS = respDoc["expires_in"].as<String>().toInt();
  tokenExpiresMs_ = (expS > 60u ? expS : 3600u) * 1000u;
  tokenObtainedMs_ = millis();
  Serial.println("[CLOUD] ID token refreshed");
  return true;
}

bool CloudManager::bootstrapAfterAuth(const CloudCredentials& creds) {
  static TelemetrySnapshot snap;
  shared_->readInto(snap);
  // 1. Heartbeat first to obtain server timestamp anchor if NTP unsynced.
  if (!publishHeartbeat(creds, snap, true) && lastTransportFail_) {
    return false;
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
    if (code == 401) idToken_ = "";
    return false;
  }

  // 3. Delete stale commands/ and acknowledgements/ on first auth after boot.
  int cmdDelCode = -1;
  int ackDelCode = -1;
  httpRequest("DELETE", (base + "/commands.json?auth=" + idToken_).c_str(),
              nullptr, nullptr, cmdDelCode, resp);
  if (!lastTransportFail_) {
    httpRequest("DELETE",
                (base + "/acknowledgements.json?auth=" + idToken_).c_str(),
                nullptr, nullptr, ackDelCode, resp);
  }
  Serial.printf("[CLOUD] Bootstrap complete (meta written, cmdDel=%d ackDel=%d)\n",
                cmdDelCode, ackDelCode);

  inFlightCount_ = 0;
  ackRingHead_ = 0;
  ackRingCount_ = 0;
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

bool CloudManager::pollCommands(const CloudCredentials& creds) {
  String url = String(creds.databaseUrl) + "/devices/" + creds.deviceId +
               "/commands.json?auth=" + idToken_;
  int code = -1;
  String resp;
  if (!httpRequest("GET", url.c_str(), nullptr, nullptr, code, resp)) {
    if (code == 401) idToken_ = "";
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
    }
  }
  return true;
}

void CloudManager::recordAckIdAndPrune(const CloudCredentials& creds,
                                       const char* cmdId) {
  if (ackRingCount_ < 32) {
    copyStr(ackRing_[ackRingHead_], 32, cmdId);
    ackRingHead_ = static_cast<uint8_t>((ackRingHead_ + 1) % 32);
    ackRingCount_++;
  } else {
    copyStr(ackRing_[ackRingHead_], 32, cmdId);
    ackRingHead_ = static_cast<uint8_t>((ackRingHead_ + 1) % 32);
  }

  // Keep only the last ACK_KEEP_COUNT (20) acknowledgements in RTDB.
  while (ackRingCount_ > ACK_KEEP_COUNT) {
    const uint8_t oldestIdx =
        static_cast<uint8_t>((ackRingHead_ + 32 - ackRingCount_) % 32);
    char oldId[32];
    copyStr(oldId, sizeof(oldId), ackRing_[oldestIdx]);
    ackRingCount_--;
    if (oldId[0]) {
      String delUrl = String(creds.databaseUrl) + "/devices/" + creds.deviceId +
                      "/acknowledgements/" + oldId + ".json?auth=" + idToken_;
      int code = -1;
      String resp;
      httpRequest("DELETE", delUrl.c_str(), nullptr, nullptr, code, resp);
    }
  }
}

bool CloudManager::processAcks(const CloudCredentials& creds) {
  bool anyErr = false;
  uint8_t processed = 0;
  String base = String(creds.databaseUrl) + "/devices/" + creds.deviceId;

  auto uploadAck = [&](const CommandAck& ack) -> bool {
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
      recordAckIdAndPrune(creds, ack.commandId);
      if (!ack.mirrorToCloud) {
        String cmdUrl =
            base + "/commands/" + ack.commandId + ".json?auth=" + idToken_;
        httpRequest("DELETE", cmdUrl.c_str(), nullptr, nullptr, code, resp);
        removeInFlight(ack.commandId);
      }
      return true;
    }

    if (code == 401) idToken_ = "";
    // Permanent 4xx rejection (except 401/408/429): delete cloud command so it
    // does not wedge the queue; transient failures stay queued for retry.
    const bool permanent4xx =
        code >= 400 && code < 500 && code != 401 && code != 408 && code != 429;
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
  for (size_t i = 0; i < 6 && processed < 6; ++i) {
    if (!retryAcks_[i].used) continue;
    ++processed;
    if (uploadAck(retryAcks_[i].ack)) {
      retryAcks_[i] = PendingAckRetry{};
    } else {
      retryAcks_[i].attempts++;
      if (retryAcks_[i].attempts >= 4) {
        if (!retryAcks_[i].ack.mirrorToCloud) {
          removeInFlight(retryAcks_[i].ack.commandId);
        }
        retryAcks_[i] = PendingAckRetry{};
      }
      if (lastTransportFail_) {
        return false;
      }
    }
  }

  CommandAck ack;
  while (processed < 6 && !lastTransportFail_ &&
         (cmdProc_->popCloudAck(ack) || shared_->popAckMirror(ack))) {
    ++processed;
    if (!uploadAck(ack)) {
      for (size_t i = 0; i < 6; ++i) {
        if (!retryAcks_[i].used) {
          retryAcks_[i].used = true;
          retryAcks_[i].attempts = 1;
          retryAcks_[i].ack = ack;
          break;
        }
      }
      if (lastTransportFail_) {
        return false;
      }
    }
  }
  return !anyErr;
}

bool CloudManager::pushDirtyNodes(const CloudCredentials& creds,
                                  const TelemetrySnapshot& snap) {
  CloudDirtyFlags df = shared_->consumeDirtyFlags();
  String base = String(creds.databaseUrl) + "/devices/" + creds.deviceId;
  int code = -1;
  String resp;
  bool ok = true;
  bool aborted = false;

  auto sendPut = [&](const char* path, JsonDocument& doc) -> bool {
    String body;
    serializeJson(doc, body);
    if (!httpRequest("PUT", (base + path + "?auth=" + idToken_).c_str(),
                     "application/json", body.c_str(), code, resp)) {
      if (code == 401) idToken_ = "";
      if (lastTransportFail_) aborted = true;
      ok = false;
      return false;
    }
    return true;
  };

  if (df.reported) {
    if (aborted) {
      shared_->markReportedDirty();
    } else {
      JsonDocument doc;
      writeReportedJson(snap.reported, doc.to<JsonObject>());
      if (!sendPut("/reportedState.json", doc)) shared_->markReportedDirty();
    }
  }
  if (df.settings) {
    if (aborted) {
      shared_->markSettingsDirty();
    } else {
      JsonDocument doc;
      writeSettingsJson(snap.settings, doc.to<JsonObject>());
      if (!sendPut("/settings.json", doc)) shared_->markSettingsDirty();
    }
  }
  if (df.display) {
    if (aborted) {
      shared_->markDisplayDirty();
    } else {
      JsonDocument doc;
      writeDisplayJson(snap.display, doc.to<JsonObject>());
      if (!sendPut("/display.json", doc)) shared_->markDisplayDirty();
    }
  }
  if (df.emergency) {
    if (aborted) {
      shared_->markEmergencyDirty();
    } else {
      JsonDocument doc;
      writeEmergencyJson(snap.emergency, doc.to<JsonObject>());
      if (!sendPut("/emergency.json", doc)) shared_->markEmergencyDirty();
    }
  }
  for (size_t i = 0; i < static_cast<size_t>(AlertType::COUNT); ++i) {
    if (!df.alerts[i]) continue;
    if (aborted) {
      shared_->markAlertDirty(static_cast<AlertType>(i));
      continue;
    }
    JsonDocument doc;
    writeAlertJson(snap.alerts[i], doc.to<JsonObject>());
    char path[64];
    snprintf(path, sizeof(path), "/alerts/active/%s.json",
             toString(static_cast<AlertType>(i)));
    if (!sendPut(path, doc)) {
      shared_->markAlertDirty(static_cast<AlertType>(i));
    }
  }

  AlertLogEvent ev;
  uint8_t logsSent = 0;
  while (!aborted && logsSent < 4 && shared_->popAlertLogEvent(ev)) {
    ++logsSent;
    JsonDocument doc;
    writeAlertJson(ev.record, doc.to<JsonObject>());
    char path[48];
    snprintf(path, sizeof(path), "/alerts/log/a%02lu.json",
             static_cast<unsigned long>(ev.slotIndex % ALERT_LOG_SIZE));
    sendPut(path, doc);
  }
  return ok;
}

bool CloudManager::publishTelemetry(const CloudCredentials& creds,
                                    const TelemetrySnapshot& snap) {
  JsonDocument doc;
  writeTelemetryJson(snap, doc.to<JsonObject>());
  String body;
  serializeJson(doc, body);

  String base = String(creds.databaseUrl) + "/devices/" + creds.deviceId;
  int code = -1;
  String resp;
  if (!httpRequest("PUT",
                   (base + "/telemetry/latest.json?auth=" + idToken_).c_str(),
                   "application/json", body.c_str(), code, resp)) {
    if (code == 401) idToken_ = "";
    return false;
  }
  static uint32_t lastOkLogMs = 0;
  if (static_cast<uint32_t>(millis() - lastOkLogMs) >= 15000u) {
    lastOkLogMs = millis();
    Serial.printf("[CLOUD] Telemetry OK seq=%lu heap=%lu\n",
                  static_cast<unsigned long>(snap.seq),
                  static_cast<unsigned long>(ESP.getFreeHeap()));
  }

  char slotPath[64];
  snprintf(slotPath, sizeof(slotPath), "/telemetry/history/s%03lu.json",
           static_cast<unsigned long>(snap.seq % TELEMETRY_HISTORY_SIZE));
  httpRequest("PUT", (base + slotPath + "?auth=" + idToken_).c_str(),
              "application/json", body.c_str(), code, resp);
  return true;
}

bool CloudManager::publishHeartbeat(const CloudCredentials& creds,
                                    const TelemetrySnapshot& snap,
                                    bool calibrateBootTime) {
  JsonDocument doc;
  doc["seq"] = ++hbSeq_;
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
    if (code == 401) idToken_ = "";
    return false;
  }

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
  Serial.printf("[CLOUD] Task started on core %d\n", xPortGetCoreID());

  for (;;) {
    esp_task_wdt_reset();
    const uint32_t nowMs = millis();

    SystemSettings settings = cfg_->settings();
    if (settings.connectionMode == ConnectionMode::LOCAL ||
        !cfg_->hasCloudConfig()) {
      if (state_ != CloudState::DISCONNECTED) {
        http_.end();
        tls_.stop();
        currentHost_[0] = '\0';
        setState(CloudState::DISCONNECTED);
      }
      vTaskDelay(pdMS_TO_TICKS(500));
      continue;
    }

    if (WiFi.status() != WL_CONNECTED) {
      ntpWaitStartMs_ = millis();
      nextNetAttemptMs_ = 0;
      netBackoffMs_ = 5000u;
      if (state_ != CloudState::CONNECTING) {
        http_.end();
        tls_.stop();
        currentHost_[0] = '\0';
        setState(CloudState::CONNECTING);
      }
      vTaskDelay(pdMS_TO_TICKS(500));
      continue;
    }

    if (ntpWaitStartMs_ == 0) ntpWaitStartMs_ = millis();

    // Wait briefly for NTP time sync so TLS certificate validity checks pass
    // (fallback after 20 s in case UDP port 123 is blocked on a hotspot).
    uint32_t nowNtpMs = millis();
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

    if (nextNetAttemptMs_ != 0 &&
        static_cast<int32_t>(millis() - nextNetAttemptMs_) < 0) {
      vTaskDelay(pdMS_TO_TICKS(250));
      continue;
    }

    auto scheduleNetBackoff = [&]() {
      setState(CloudState::BACKOFF);
      nextNetAttemptMs_ = millis() + netBackoffMs_;
      netBackoffMs_ = netBackoffMs_ < 30000u ? netBackoffMs_ * 2u : 30000u;
      if (netBackoffMs_ > 30000u) netBackoffMs_ = 30000u;
    };

    CloudCredentials creds = cfg_->cloud();

    // Authenticate or refresh token 5 min before expiry
    if (idToken_.isEmpty()) {
      if (static_cast<int32_t>(nowMs - nextAuthAttemptMs_) < 0) {
        vTaskDelay(pdMS_TO_TICKS(250));
        continue;
      }
      if (!signIn(creds)) {
        nextAuthAttemptMs_ = millis() + backoffMs_;
        backoffMs_ = backoffMs_ < 120000u ? backoffMs_ * 2u : 120000u;
        if (backoffMs_ > 120000u) backoffMs_ = 120000u;
        vTaskDelay(pdMS_TO_TICKS(250));
        continue;
      }
    } else if (tokenExpiresMs_ > kTokenRefreshMarginMs &&
               static_cast<uint32_t>(nowMs - tokenObtainedMs_) >=
                   (tokenExpiresMs_ - kTokenRefreshMarginMs)) {
      if (!refreshIdToken(creds)) {
        setState(CloudState::BACKOFF);
        nextAuthAttemptMs_ = millis() + 5000u;
        vTaskDelay(pdMS_TO_TICKS(250));
        continue;
      }
    }

    if (!bootstrapped_) {
      if (!bootstrapAfterAuth(creds)) {
        setState(CloudState::BACKOFF);
        nextAuthAttemptMs_ = millis() + 5000u;
        vTaskDelay(pdMS_TO_TICKS(500));
        continue;
      }
      setState(CloudState::ONLINE);
      lastPollMs_ = millis() - settings.commandPollMs;
      lastTelemetryMs_ = millis() - settings.telemetryIntervalMs;
      lastHeartbeatMs_ = millis();
    }

    // Update meta.bootAt once if NTP synced after bootstrap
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
      }
    }

    // 1. Drain ACKs immediately
    processAcks(creds);
    if (lastTransportFail_) {
      scheduleNetBackoff();
      vTaskDelay(pdMS_TO_TICKS(250));
      continue;
    }
    esp_task_wdt_reset();

    // 2. Poll commands
    if (static_cast<uint32_t>(millis() - lastPollMs_) >=
        static_cast<uint32_t>(settings.commandPollMs)) {
      lastPollMs_ = millis();
      if (!pollCommands(creds)) {
        if (lastTransportFail_) {
          scheduleNetBackoff();
          vTaskDelay(pdMS_TO_TICKS(250));
          continue;
        }
        setState(CloudState::BACKOFF);
      } else if (state_ != CloudState::ONLINE) {
        setState(CloudState::ONLINE);
      }
    }
    esp_task_wdt_reset();

    // 3. Push dirty state/settings/display/emergency/alerts
    static TelemetrySnapshot snap;
    shared_->readInto(snap);
    pushDirtyNodes(creds, snap);
    if (lastTransportFail_) {
      scheduleNetBackoff();
      vTaskDelay(pdMS_TO_TICKS(250));
      continue;
    }

    // 4. Publish telemetry + history ring
    if (static_cast<uint32_t>(millis() - lastTelemetryMs_) >=
        static_cast<uint32_t>(settings.telemetryIntervalMs)) {
      lastTelemetryMs_ = millis();
      shared_->readInto(snap);
      if (publishTelemetry(creds, snap)) {
        if (state_ != CloudState::ONLINE) setState(CloudState::ONLINE);
      } else {
        if (lastTransportFail_) {
          scheduleNetBackoff();
          vTaskDelay(pdMS_TO_TICKS(250));
          continue;
        }
        setState(CloudState::BACKOFF);
      }
    }
    esp_task_wdt_reset();

    // 5. Publish heartbeat every 2x telemetryIntervalMs
    if (static_cast<uint32_t>(millis() - lastHeartbeatMs_) >=
        static_cast<uint32_t>(settings.telemetryIntervalMs) * 2u) {
      lastHeartbeatMs_ = millis();
      shared_->readInto(snap);
      publishHeartbeat(creds, snap, !shared_->bootServerEpochMs());
      if (lastTransportFail_) {
        scheduleNetBackoff();
        vTaskDelay(pdMS_TO_TICKS(250));
        continue;
      }
    }

    vTaskDelay(pdMS_TO_TICKS(50));
  }
}

}  // namespace w2w
