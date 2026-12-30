#include "local_server.h"

#include <Arduino.h>
#include <ArduinoJson.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "config.h"
#include "hmac_crypto.h"
#include "pins.h"
#include "protocol_logic.h"
#include "version.h"

namespace w2w {

namespace {
const char* kCollectHeaders[] = {"X-W2W-Pair", "X-W2W-Counter", "X-W2W-Sig"};
constexpr size_t kMaxLanBodyBytes = 4096u;

bool parseUint64Strict(const char* s, uint64_t& out) {
  if (!s || !s[0]) return false;
  uint64_t v = 0;
  for (size_t i = 0; s[i] != '\0'; ++i) {
    if (s[i] < '0' || s[i] > '9') return false;
    const uint64_t d = static_cast<uint64_t>(s[i] - '0');
    if (v > (UINT64_MAX - d) / 10u) return false;
    v = v * 10u + d;
  }
  out = v;
  return true;
}

// Stack-allocated float formatting avoids repeated heap String allocations.
void setFixedFloat(JsonObject obj, const char* key, float val, int decimals) {
  char buf[20];
  snprintf(buf, sizeof(buf), "%.*f", decimals, static_cast<double>(val));
  obj[key] = serialized(buf);
}

void writeStatusPayload(const TelemetrySnapshot& s,
                        const SafetyManager& safety, JsonObject root) {
  JsonObject tel = root["telemetry"].to<JsonObject>();
  tel["seq"] = s.seq;
  tel["ts"] = s.ts;
  tel["uptimeMs"] = s.uptimeMs;
  JsonObject gas = tel["gas"].to<JsonObject>();
  gas["raw"] = s.gas.raw;
  setFixedFloat(gas, "voltage", s.gas.voltage, 2);
  setFixedFloat(gas, "sensorVoltage", s.gas.sensorVoltage, 2);
  setFixedFloat(gas, "pct", s.gas.pct, 1);
  gas["state"] = toString(s.gas.state);
  gas["threshold"] = s.gas.threshold;
  gas["warmupLeftS"] = s.gas.warmupLeftS;
  JsonObject dht = tel["dht"].to<JsonObject>();
  setFixedFloat(dht, "tempC", s.dht.tempC, 1);
  setFixedFloat(dht, "humidity", s.dht.humidity, 1);
  dht["ok"] = s.dht.ok;
  dht["state"] = toString(s.dht.state);
  setFixedFloat(dht, "tempThresholdC", s.dht.tempThresholdC, 1);
  dht["ageMs"] = s.dht.ageMs;
  JsonObject turb = tel["turbidity"].to<JsonObject>();
  setFixedFloat(turb, "ntu", s.turbidity.ntu, 1);
  turb["simulated"] = s.turbidity.simulated;
  turb["source"] = s.turbidity.source;
  JsonObject wl = tel["waterLevel"].to<JsonObject>();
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
  JsonObject net = tel["net"].to<JsonObject>();
  net["rssi"] = s.net.rssi;
  net["mode"] = toString(s.net.mode);
  net["ip"] = s.net.ip;
  net["cloud"] = s.net.cloud;
  net["wifi"] = s.net.wifi;
  tel["heap"] = s.heap;

  JsonObject rep = root["reportedState"].to<JsonObject>();
  rep["revision"] = s.reported.revision;
  rep["ts"] = s.reported.ts;
  JsonObject s1 = rep["stage1"].to<JsonObject>();
  s1["on"] = s.reported.stage1On;
  s1["speed"] = s.reported.stage1Speed;
  s1["rampPct"] = s.reported.stage1RampPct;
  s1["outputVerified"] = false;
  JsonObject s2 = rep["stage2"].to<JsonObject>();
  s2["monitoring"] = true;
  JsonObject s3 = rep["stage3"].to<JsonObject>();
  s3["on"] = s.reported.stage3On;
  JsonObject s4 = rep["stage4"].to<JsonObject>();
  s4["on"] = s.reported.stage4On;
  s4["speed"] = s.reported.stage4Speed;
  s4["rampPct"] = s.reported.stage4RampPct;
  s4["outputVerified"] = false;
  JsonObject s5 = rep["stage5"].to<JsonObject>();
  s5["on"] = s.reported.stage5On;
  rep["emergency"] = s.reported.emergency;
  rep["safetyLock"] = toString(s.reported.safetyLock);
  rep["powerBudgetVerified"] = s.reported.powerBudgetVerified;
  JsonObject bz = rep["buzzer"].to<JsonObject>();
  bz["silenced"] = s.reported.buzzerSilenced;
  bz["silenceLeftS"] = s.reported.buzzerSilenceLeftS;
  bz["testPattern"] = toString(s.reported.buzzerTestPattern);
  JsonObject lease = rep["controlLease"].to<JsonObject>();
  lease["source"] = toString(s.reported.controlLease.source);
  lease["holder"] = s.reported.controlLease.holder;
  lease["untilMs"] = s.reported.controlLease.untilMs;

  JsonObject st = root["settings"].to<JsonObject>();
  st["gasThresholdRaw"] = s.settings.gasThresholdRaw;
  st["gasHysteresisRaw"] = s.settings.gasHysteresisRaw;
  st["gasWarmupS"] = s.settings.gasWarmupS;
  setFixedFloat(st, "tempThresholdC", s.settings.tempThresholdC, 1);
  setFixedFloat(st, "tempHysteresisC", s.settings.tempHysteresisC, 1);
  st["telemetryIntervalMs"] = s.settings.telemetryIntervalMs;
  st["commandPollMs"] = s.settings.commandPollMs;
  st["failsafeTimeoutS"] = s.settings.failsafeTimeoutS;
  st["failsafeAction"] = toString(s.settings.failsafeAction);
  st["motorMaxRunS"] = s.settings.motorMaxRunS;
  st["autoShutdownOnGas"] = s.settings.autoShutdownOnGas;
  st["autoShutdownOnTemp"] = s.settings.autoShutdownOnTemp;
  st["connectionMode"] = toString(s.settings.connectionMode);
  st["controlLeaseS"] = s.settings.controlLeaseS;
  st["allowSimultaneousMotors"] = s.settings.allowSimultaneousMotors;

  JsonObject disp = root["display"].to<JsonObject>();
  disp["mode"] = toString(s.display.mode);
  disp["text"] = s.display.text;
  disp["durationS"] = s.display.durationS;
  disp["driver"] = toString(s.display.driver);
  if (s.display.i2cAddress > 0) {
    char addrBuf[8];
    snprintf(addrBuf, sizeof(addrBuf), "0x%02X", s.display.i2cAddress);
    disp["i2cAddress"] = addrBuf;
  } else {
    disp["i2cAddress"] = "";
  }
  disp["detected"] = s.display.detected;
  disp["appliedAt"] = s.display.appliedAt;
  disp["revision"] = s.display.revision;

  if (s.diag.seq > 0) {
    JsonObject dg = root["diag"].to<JsonObject>();
    dg["seq"] = s.diag.seq;
    dg["ts"] = s.diag.ts;
    dg["uptimeMs"] = s.diag.uptimeMs;
    dg["overall"] = toString(s.diag.overall);
    dg["source"] = toString(s.diag.source);
    dg["freeHeap"] = s.diag.freeHeap;
    dg["resetReason"] = s.diag.resetReason;
    dg["abnormalResets"] = s.diag.abnormalResets;
    dg["buzzerChirped"] = s.diag.buzzerChirped;
    JsonObject chk = dg["checks"].to<JsonObject>();
    auto putCheck = [&](const char* key, const DiagCheckItem& item) {
      JsonObject c = chk[key].to<JsonObject>();
      c["status"] = toString(item.status);
      c["detail"] = item.detail;
    };
    putCheck("oled", s.diag.oled);
    putCheck("dht11", s.diag.dht11);
    putCheck("mq2", s.diag.mq2);
    putCheck("nvs", s.diag.nvs);
    putCheck("network", s.diag.network);
    putCheck("memory", s.diag.memory);
    putCheck("buzzer", s.diag.buzzer);
    putCheck("waterLower", s.diag.waterLower);
    putCheck("waterUpper", s.diag.waterUpper);
    putCheck("l298n", s.diag.l298n);
    putCheck("relays", s.diag.relays);
  }

  JsonObject em = root["emergency"].to<JsonObject>();
  em["latched"] = s.emergency.latched;
  em["cause"] = toString(s.emergency.cause);
  em["reason"] = s.emergency.reason;
  em["by"] = s.emergency.by;
  em["since"] = s.emergency.since;
  em["resetBy"] = s.emergency.resetBy;
  em["resetAt"] = s.emergency.resetAt;

  JsonArray alerts = root["alerts"].to<JsonArray>();
  for (size_t i = 0; i < static_cast<size_t>(AlertType::COUNT); ++i) {
    if (s.alerts[i].active) {
      JsonObject a = alerts.add<JsonObject>();
      a["type"] = toString(s.alerts[i].type);
      a["active"] = s.alerts[i].active;
      a["level"] = toString(s.alerts[i].level);
      a["message"] = s.alerts[i].message;
      setFixedFloat(a, "value", s.alerts[i].value, 1);
      a["since"] = s.alerts[i].since;
      a["clearedAt"] = s.alerts[i].clearedAt;
    }
  }

  JsonArray alertLog = root["alertLog"].to<JsonArray>();
  static AlertRecord hist[20];
  const size_t histCount = safety.copyAlertHistoryTo(hist, 20);
  for (size_t i = 0; i < histCount; ++i) {
    JsonObject a = alertLog.add<JsonObject>();
    a["type"] = toString(hist[i].type);
    a["active"] = hist[i].active;
    a["level"] = toString(hist[i].level);
    a["message"] = hist[i].message;
    setFixedFloat(a, "value", hist[i].value, 1);
    a["since"] = hist[i].since;
    a["clearedAt"] = hist[i].clearedAt;
  }

  JsonObject hb = root["heartbeat"].to<JsonObject>();
  hb["seq"] = s.heartbeat.seq;
  hb["uptimeMs"] = s.heartbeat.uptimeMs;
  hb["ts"] = s.heartbeat.ts;
  hb["online"] = true;
  hb["fw"] = FW_VERSION;
  hb["mode"] = toString(s.net.mode);
  hb["rssi"] = s.net.rssi;
}
}  // namespace

LocalServer::LocalServer() : server_(LOCAL_HTTP_PORT) {}

void LocalServer::begin(const LocalServerDeps& deps) {
  deps_ = deps;
  server_.collectHeaders(kCollectHeaders, 3);

  server_.on("/api/info", HTTP_GET, [this]() { onInfo(); });
  server_.on("/api/pair/challenge", HTTP_GET, [this]() { onPairChallenge(); });
  server_.on("/api/pair", HTTP_POST, [this]() { onPair(); });
  server_.on("/api/pair/counter", HTTP_GET, [this]() { onPairCounter(); });
  server_.on("/api/status", HTTP_GET, [this]() { onStatus(); });
  server_.on("/api/command", HTTP_POST, [this]() { onCommand(); });
  server_.on("/api/wifi", HTTP_POST, [this]() { onWifi(); });
  server_.on("/api/cloud", HTTP_POST, [this]() { onCloud(); });
  server_.on("/api/pin", HTTP_POST, [this]() { onPin(); });
  server_.on("/api/reboot", HTTP_POST, [this]() { onReboot(); });
  server_.onNotFound([this]() {
    sendJson(404, "{\"error\":\"NOT_FOUND\"}");
  });

  server_.begin();
  udp_.begin(UDP_DISCOVERY_PORT);
  started_ = true;
  Serial.printf("[LOCAL] HTTP :%u and UDP discovery :%u ready\n",
                LOCAL_HTTP_PORT, UDP_DISCOVERY_PORT);
}

void LocalServer::sendJson(int status, const String& json) {
  server_.send(status, "application/json", json);
}

void LocalServer::handleDiscovery() {
  int pktLen = udp_.parsePacket();
  if (pktLen <= 0) return;
  char buf[64]{};
  int readLen = udp_.read(buf, sizeof(buf) - 1);
  if (readLen <= 0) return;
  buf[readLen] = '\0';

  // Trim trailing CR/LF/space
  while (readLen > 0 &&
         (buf[readLen - 1] == '\r' || buf[readLen - 1] == '\n' ||
          buf[readLen - 1] == ' ')) {
    buf[--readLen] = '\0';
  }
  if (!strEq(buf, "W2W_DISCOVER_V1")) return;

  char devId[40];
  char ip[20];
  deps_.cfg->deviceId(devId, sizeof(devId));
  deps_.wifi->ipString(ip, sizeof(ip));

  JsonDocument doc;
  doc["svc"] = "w2w";
  doc["deviceId"] = devId;
  doc["ip"] = ip;
  doc["fw"] = FW_VERSION;
  doc["name"] = FW_DEVICE_NAME;
  doc["paired"] = deps_.cfg->pairingCount() > 0;
  String out;
  serializeJson(doc, out);

  udp_.beginPacket(udp_.remoteIP(), udp_.remotePort());
  udp_.print(out);
  udp_.endPacket();
}

bool LocalServer::checkLockout(uint32_t nowMonoMs) {
  if (lockoutUntilMs_ == 0) return false;
  if (static_cast<int32_t>(nowMonoMs - lockoutUntilMs_) < 0) {
    uint32_t remS =
        (static_cast<uint32_t>(lockoutUntilMs_ - nowMonoMs) + 999u) / 1000u;
    JsonDocument doc;
    doc["error"] = "LOCKED";
    doc["retryAfterS"] = remS;
    String out;
    serializeJson(doc, out);
    sendJson(429, out);
    return true;
  }
  lockoutUntilMs_ = 0;
  failedPairAttempts_ = 0;
  return false;
}

bool LocalServer::verifySignedRequest(const char* method, const char* path,
                                      const String& body, char outPairId[12]) {
  String pairHdr = server_.header("X-W2W-Pair");
  String cntHdr = server_.header("X-W2W-Counter");
  String sigHdr = server_.header("X-W2W-Sig");

  if (pairHdr.isEmpty() || cntHdr.isEmpty() || sigHdr.isEmpty()) {
    sendJson(401, "{\"error\":\"UNAUTHORIZED\",\"message\":\"Missing auth headers\"}");
    return false;
  }

  static PairingRecord rec;
  if (!deps_.cfg->findPairing(pairHdr.c_str(), rec)) {
    sendJson(401, "{\"error\":\"UNAUTHORIZED\",\"message\":\"Unknown pairId\"}");
    return false;
  }

  uint64_t counter = 0;
  if (!parseUint64Strict(cntHdr.c_str(), counter)) {
    sendJson(401, "{\"error\":\"UNAUTHORIZED\",\"message\":\"Invalid counter\"}");
    return false;
  }

  if (body.length() > kMaxLanBodyBytes) {
    sendJson(413, "{\"error\":\"PAYLOAD_TOO_LARGE\"}");
    return false;
  }
  // Verify HMAC-SHA256 signature BEFORE reporting counter value (prevents probing).
  const size_t bufLen = strlen(method) + strlen(path) + body.length() + 48u;
  char* signBuf = static_cast<char*>(malloc(bufLen));
  if (!signBuf) {
    sendJson(500, "{\"error\":\"BUSY\"}");
    return false;
  }
  size_t actualLen = 0;
  bool built = buildRequestSigningString(method, path, counter, body.c_str(),
                                         signBuf, bufLen, &actualLen);
  char expectedSig[65] = "";
  bool sigOk = built && hmacSha256Hex(rec.sessionKey,
                                      reinterpret_cast<const uint8_t*>(signBuf),
                                      actualLen, expectedSig) &&
               ctEqualHexLower(expectedSig, sigHdr.c_str());
  free(signBuf);

  if (!sigOk) {
    sendJson(401, "{\"error\":\"UNAUTHORIZED\",\"message\":\"Invalid signature\"}");
    return false;
  }

  if (counter <= rec.counter) {
    JsonDocument doc;
    doc["error"] = "REPLAY";
    doc["lastCounter"] = rec.counter;
    String out;
    serializeJson(doc, out);
    sendJson(409, out);
    return false;
  }

  const uint32_t nowMs = millis();
  deps_.cfg->updatePairingCounter(rec.pairId, counter, nowMs);
  deps_.safety->logic().markLocalActivity(nowMs);
  copyStr(outPairId, 12, rec.pairId);
  return true;
}

void LocalServer::onInfo() {
  char devId[40];
  deps_.cfg->deviceId(devId, sizeof(devId));
  JsonDocument doc;
  doc["deviceId"] = devId;
  doc["fw"] = FW_VERSION;
  doc["name"] = FW_DEVICE_NAME;
  doc["paired"] = deps_.cfg->pairingCount();
  doc["mode"] = toString(deps_.settings->connectionMode);
  doc["pinProfile"] = Pins::kPinProfileName;
  doc["safeMode"] = deps_.safety->logic().isSafeMode();
  String out;
  serializeJson(doc, out);
  sendJson(200, out);
}

void LocalServer::onPairChallenge() {
  if (checkLockout(millis())) return;
  randomHexLower(16, activeChallenge_);
  challengeCreatedMs_ = millis();

  char devId[40];
  deps_.cfg->deviceId(devId, sizeof(devId));
  JsonDocument doc;
  doc["deviceId"] = devId;
  doc["challenge"] = activeChallenge_;
  doc["expiresInS"] = PAIR_CHALLENGE_TTL_S;
  String out;
  serializeJson(doc, out);
  sendJson(200, out);
}

void LocalServer::onPair() {
  const uint32_t nowMs = millis();
  if (checkLockout(nowMs)) return;

  if (!activeChallenge_[0] ||
      static_cast<uint32_t>(nowMs - challengeCreatedMs_) >
          PAIR_CHALLENGE_TTL_S * 1000u) {
    activeChallenge_[0] = '\0';
    sendJson(401, "{\"error\":\"UNAUTHORIZED\",\"message\":\"Challenge expired\"}");
    return;
  }

  JsonDocument doc;
  if (deserializeJson(doc, server_.arg("plain")) != DeserializationError::Ok) {
    sendJson(400, "{\"error\":\"INVALID_COMMAND\"}");
    return;
  }
  const char* clientNonce = doc["clientNonce"] | "";
  const char* proof = doc["proof"] | "";
  const char* clientName = doc["clientName"] | "client";
  if (!isValidHexString(clientNonce, 32) || !isValidHexString(proof, 64)) {
    sendJson(400, "{\"error\":\"INVALID_PARAMS\"}");
    return;
  }

  char pin[12] = "";
  if (!deps_.cfg->getPinForHmac(pin, sizeof(pin))) {
    sendJson(500, "{\"error\":\"BUSY\"}");
    return;
  }

  char proofMsg[96];
  char expectedProof[65];
  buildPairingProofMessage(activeChallenge_, clientNonce, proofMsg,
                           sizeof(proofMsg));
  bool ok = hmacSha256Hex(pin, proofMsg, expectedProof) &&
            ctEqualHexLower(expectedProof, proof);

  if (!ok) {
    failedPairAttempts_++;
    if (failedPairAttempts_ >= PAIR_MAX_FAILED_ATTEMPTS) {
      lockoutUntilMs_ = nowMs + PAIR_LOCKOUT_S * 1000u;
      activeChallenge_[0] = '\0';
    }
    sendJson(401, "{\"error\":\"UNAUTHORIZED\",\"message\":\"Invalid pairing proof\"}");
    return;
  }

  char sessionMsg[112];
  char sessionKey[65];
  buildSessionKeyMessage(activeChallenge_, clientNonce, sessionMsg,
                         sizeof(sessionMsg));
  hmacSha256Hex(pin, sessionMsg, sessionKey);
  memset(pin, 0, sizeof(pin));

  // Single-use challenge cleared immediately after success.
  activeChallenge_[0] = '\0';
  failedPairAttempts_ = 0;

  char pairId[9];
  randomHexLower(4, pairId);
  deps_.cfg->addPairing(pairId, sessionKey, clientName);
  deps_.safety->logic().markLocalActivity(nowMs);

  char devId[40];
  deps_.cfg->deviceId(devId, sizeof(devId));
  JsonDocument resp;
  resp["pairId"] = pairId;
  resp["deviceId"] = devId;
  resp["counter"] = 0;
  String out;
  serializeJson(resp, out);
  sendJson(200, out);
}

void LocalServer::onPairCounter() {
  String pairId = server_.arg("pairId");
  static PairingRecord rec;
  if (!deps_.cfg->findPairing(pairId.c_str(), rec)) {
    sendJson(404, "{\"error\":\"UNAUTHORIZED\",\"message\":\"Unknown pairId\"}");
    return;
  }
  JsonDocument doc;
  doc["pairId"] = rec.pairId;
  doc["counter"] = rec.counter;
  String out;
  serializeJson(doc, out);
  sendJson(200, out);
}

void LocalServer::onStatus() {
  char pairId[12] = "";
  if (!verifySignedRequest("GET", "/api/status", "", pairId)) return;

  static TelemetrySnapshot snap;
  deps_.shared->readInto(snap);
  JsonDocument doc;
  writeStatusPayload(snap, *deps_.safety, doc.to<JsonObject>());
  String out;
  serializeJson(doc, out);
  sendJson(200, out);
}

void LocalServer::onCommand() {
  String body = server_.arg("plain");
  char pairId[12] = "";
  if (!verifySignedRequest("POST", "/api/command", body, pairId)) return;

  JsonDocument doc;
  if (deserializeJson(doc, body) != DeserializationError::Ok ||
      !doc.is<JsonObject>()) {
    sendJson(400, "{\"error\":\"INVALID_COMMAND\"}");
    return;
  }

  char devId[40];
  deps_.cfg->deviceId(devId, sizeof(devId));
  static CommandInput cmd;
  parseCommandJson(doc.as<JsonObjectConst>(), true, pairId, devId,
                   deps_.wifi->nowEpochMs(), static_cast<uint64_t>(millis()),
                   cmd);

  static CommandAck ack;
  ack = CommandAck{};
  deps_.cmdProc->executeLocalSync(cmd, ack, *deps_.reported, *deps_.settings,
                                  *deps_.display, *deps_.motors, *deps_.relays,
                                  *deps_.buzzer, *deps_.oled, *deps_.safety,
                                  *deps_.cfg, *deps_.wifi, *deps_.shared,
                                  *deps_.gasAlarm, *deps_.tempAlarm);
  if (deps_.onStateMutated && deps_.shared->hasStagedDirty()) {
    deps_.onStateMutated(millis());
  }

  JsonDocument ackDoc;
  writeAckJson(ack, ackDoc.to<JsonObject>());
  String out;
  serializeJson(ackDoc, out);
  sendJson(200, out);
}

void LocalServer::onWifi() {
  String body = server_.arg("plain");
  char pairId[12] = "";
  if (!verifySignedRequest("POST", "/api/wifi", body, pairId)) return;

  JsonDocument doc;
  if (deserializeJson(doc, body) != DeserializationError::Ok) {
    sendJson(400, "{\"error\":\"INVALID_PARAMS\"}");
    return;
  }
  const char* ssid = doc["ssid"] | "";
  const char* pass = doc["password"] | "";
  if (!deps_.cfg->setWifi(ssid, pass)) {
    sendJson(400, "{\"error\":\"INVALID_PARAMS\"}");
    return;
  }
  sendJson(200, "{\"ok\":true,\"rebootRequired\":true}");
}

void LocalServer::onCloud() {
  String body = server_.arg("plain");
  char pairId[12] = "";
  if (!verifySignedRequest("POST", "/api/cloud", body, pairId)) return;

  JsonDocument doc;
  if (deserializeJson(doc, body) != DeserializationError::Ok) {
    sendJson(400, "{\"error\":\"INVALID_PARAMS\"}");
    return;
  }
  const char* apiKey = doc["apiKey"] | "";
  const char* dbUrl = doc["databaseUrl"] | "";
  const char* email = doc["email"] | "";
  const char* pass = doc["password"] | "";
  const char* devId = doc["deviceId"] | "";
  if (!deps_.cfg->setCloud(apiKey, dbUrl, email, pass, devId)) {
    sendJson(400, "{\"error\":\"INVALID_PARAMS\"}");
    return;
  }
  deps_.cmdProc->setDeviceId(devId);
  if (deps_.onCloudConfigChanged) {
    deps_.onCloudConfigChanged();
  }
  sendJson(200, "{\"ok\":true}");
}

void LocalServer::onPin() {
  String body = server_.arg("plain");
  char pairId[12] = "";
  if (!verifySignedRequest("POST", "/api/pin", body, pairId)) return;

  JsonDocument doc;
  if (deserializeJson(doc, body) != DeserializationError::Ok) {
    sendJson(400, "{\"error\":\"INVALID_PARAMS\"}");
    return;
  }
  const char* newPin = doc["newPin"] | "";
  if (!deps_.cfg->setPin(newPin)) {
    sendJson(400, "{\"error\":\"INVALID_PARAMS\",\"message\":\"PIN must be 6-8 digits\"}");
    return;
  }
  sendJson(200, "{\"ok\":true}");
}

void LocalServer::onReboot() {
  String body = server_.arg("plain");
  char pairId[12] = "";
  if (!verifySignedRequest("POST", "/api/reboot", body, pairId)) return;

  JsonDocument doc;
  if (deserializeJson(doc, body) != DeserializationError::Ok) {
    sendJson(400, "{\"error\":\"INVALID_PARAMS\"}");
    return;
  }
  const char* confirm = doc["confirm"] | "";
  if (!strEq(confirm, "REBOOT")) {
    sendJson(400, "{\"error\":\"BAD_CONFIRMATION\"}");
    return;
  }
  if (deps_.motors->stage1().isOn() || deps_.motors->stage4().isOn() ||
      deps_.relays->pump().isOn() || deps_.relays->heatLed().isOn()) {
    sendJson(409, "{\"error\":\"BUSY\",\"message\":\"All actuators must be OFF before reboot\"}");
    return;
  }
  deps_.cfg->flushCountersNow();
  rebootPending_ = true;
  rebootAtMs_ = millis() + 350u;
  sendJson(200, "{\"ok\":true}");
}

void LocalServer::update(uint32_t nowMonoMs) {
  if (!started_) return;
  handleDiscovery();
  server_.handleClient();
  deps_.cfg->flushCountersIfDue(nowMonoMs);

  if (rebootPending_ &&
      static_cast<int32_t>(nowMonoMs - rebootAtMs_) >= 0) {
    Serial.println("[LOCAL] Rebooting by signed request...");
    Serial.flush();
    ESP.restart();
  }
}

}  // namespace w2w
