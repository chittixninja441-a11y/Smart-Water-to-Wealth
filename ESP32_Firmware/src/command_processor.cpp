#include "command_processor.h"

#include <Arduino.h>

#include "config.h"
#include "hmac_crypto.h"

namespace w2w {

namespace {
bool jsonIsInt(const JsonVariantConst& v) {
  return v.is<int32_t>() || v.is<int64_t>() || v.is<uint32_t>();
}
bool jsonIsNum(const JsonVariantConst& v) {
  return v.is<float>() || v.is<double>() || jsonIsInt(v);
}
}  // namespace

bool parseCommandJson(const JsonObjectConst& obj, bool fromLocal,
                      const char* localPairId, const char* defaultDeviceId,
                      uint64_t nowEpochMs, uint64_t nowMonoMs64,
                      CommandInput& out, CommandProcessor* imgProc) {
  out = CommandInput{};
  out.fromLocal = fromLocal;
  out.firstSeenMonoMs = nowMonoMs64;
  out.receivedMonoMs = static_cast<uint32_t>(nowMonoMs64);
  out.receivedEpochMs = nowEpochMs;

  const char* cid = obj["commandId"] | "";
  copyStr(out.commandId, sizeof(out.commandId), cid);

  const char* dev = obj["deviceId"] | "";
  if (fromLocal && dev[0] == '\0') {
    copyStr(out.deviceId, sizeof(out.deviceId), defaultDeviceId);
  } else {
    copyStr(out.deviceId, sizeof(out.deviceId), dev);
  }

  if (fromLocal) {
    copyStr(out.source, sizeof(out.source), "local");
    copyStr(out.sender, sizeof(out.sender), localPairId ? localPairId : "");
    copyStr(out.senderRole, sizeof(out.senderRole), "operator");
    out.createdAt = nowEpochMs;
  } else {
    copyStr(out.source, sizeof(out.source), obj["source"] | "");
    copyStr(out.sender, sizeof(out.sender), obj["sender"] | "");
    copyStr(out.senderRole, sizeof(out.senderRole),
            obj["senderRole"] | "operator");
    out.createdAt = obj["createdAt"].as<uint64_t>();
  }

  const char* act = obj["action"] | "";
  copyStr(out.rawAction, sizeof(out.rawAction), act);
  out.action = parseCommandAction(act);

  if (obj["ttlMs"].isNull()) {
    out.ttlMs = fromLocal ? 15000u : 0u;
  } else if (jsonIsInt(obj["ttlMs"])) {
    const int64_t t = obj["ttlMs"].as<int64_t>();
    out.ttlMs = (t > 0 && t < 1000000LL) ? static_cast<uint32_t>(t) : 0u;
  } else {
    out.schemaValid = false;
  }

  out.priority = (out.action == CommandAction::EMERGENCY_STOP)
                     ? 10
                     : (obj["priority"] | 0);

  const JsonObjectConst params = obj["params"].as<JsonObjectConst>();
  if (!params.isNull()) {
    if (!params["stage"].isNull() && jsonIsInt(params["stage"])) {
      out.hasStage = true;
      out.stage = params["stage"].as<int32_t>();
    }
    if (!params["on"].isNull() && params["on"].is<bool>()) {
      out.hasOn = true;
      out.on = params["on"].as<bool>();
    }
    if (!params["speed"].isNull() && jsonIsInt(params["speed"])) {
      out.hasSpeed = true;
      out.speed = params["speed"].as<int32_t>();
    }
    if (!params["reason"].isNull() && params["reason"].is<const char*>()) {
      copyStr(out.reason, sizeof(out.reason), params["reason"].as<const char*>());
    }
    if (!params["confirm"].isNull() && params["confirm"].is<const char*>()) {
      copyStr(out.confirm, sizeof(out.confirm),
              params["confirm"].as<const char*>());
    }
    if (!params["durationS"].isNull()) {
      if (jsonIsInt(params["durationS"])) {
        out.hasDurationS = true;
        out.durationS = params["durationS"].as<int32_t>();
        out.hasDisplayDuration = true;
        out.displayDurationS = params["durationS"].as<int32_t>();
      } else {
        out.hasDurationS = true;
        out.durationS = -1;
        out.hasDisplayDuration = true;
        out.displayDurationS = -1;
      }
    }
    if (!params["mode"].isNull() && params["mode"].is<const char*>()) {
      DisplayMode m;
      if (parseDisplayMode(params["mode"].as<const char*>(), m)) {
        out.hasDisplayMode = true;
        out.displayMode = m;
      }
    }
    if (!params["text"].isNull() && params["text"].is<const char*>()) {
      out.hasDisplayText = true;
      copyStr(out.displayText, sizeof(out.displayText),
              params["text"].as<const char*>());
    }
    if (!params["driver"].isNull() && params["driver"].is<const char*>()) {
      OledDriver d;
      if (parseOledDriver(params["driver"].as<const char*>(), d)) {
        out.hasDisplayDriver = true;
        out.displayDriver = d;
      }
    }
    if (!params["pattern"].isNull() && params["pattern"].is<const char*>()) {
      BuzzerTestPattern tp;
      bool isStop = false;
      if (parseBuzzerTestPattern(params["pattern"].as<const char*>(), tp,
                                 isStop)) {
        out.hasBuzzerTestPattern = true;
        out.buzzerTestPattern = tp;
        out.buzzerTestStop = isStop;
      }
    }

    if (out.action == CommandAction::SET_OLED_IMAGE) {
      out.hasOledImage = true;
      const char* imgB64 = params["image"].is<const char*>()
                               ? params["image"].as<const char*>()
                               : nullptr;
      const char* sha = params["sha256"].is<const char*>()
                            ? params["sha256"].as<const char*>()
                            : nullptr;
      const int32_t w = jsonIsInt(params["width"])
                            ? params["width"].as<int32_t>()
                            : 0;
      const int32_t h = jsonIsInt(params["height"])
                            ? params["height"].as<int32_t>()
                            : 0;
      if (imgProc != nullptr) {
        imgProc->stageOledImage(imgB64, sha, w, h, out);
      } else {
        out.oledImageInvalid = true;
      }
    }

    if (out.action == CommandAction::SET_SETTINGS) {
      SettingsPatch& p = out.settingsPatch;
      auto bad = [&]() { out.hasSettingsError = true; };
      if (!params["gasThresholdRaw"].isNull()) {
        if (jsonIsInt(params["gasThresholdRaw"])) {
          p.hasGasThresholdRaw = true;
          p.gasThresholdRaw = params["gasThresholdRaw"].as<int32_t>();
        } else bad();
      }
      if (!params["gasHysteresisRaw"].isNull()) {
        if (jsonIsInt(params["gasHysteresisRaw"])) {
          p.hasGasHysteresisRaw = true;
          p.gasHysteresisRaw = params["gasHysteresisRaw"].as<int32_t>();
        } else bad();
      }
      if (!params["gasWarmupS"].isNull()) {
        if (jsonIsInt(params["gasWarmupS"])) {
          p.hasGasWarmupS = true;
          p.gasWarmupS = params["gasWarmupS"].as<int32_t>();
        } else bad();
      }
      if (!params["tempThresholdC"].isNull()) {
        if (jsonIsNum(params["tempThresholdC"])) {
          p.hasTempThresholdC = true;
          p.tempThresholdC = params["tempThresholdC"].as<float>();
        } else bad();
      }
      if (!params["tempHysteresisC"].isNull()) {
        if (jsonIsNum(params["tempHysteresisC"])) {
          p.hasTempHysteresisC = true;
          p.tempHysteresisC = params["tempHysteresisC"].as<float>();
        } else bad();
      }
      if (!params["telemetryIntervalMs"].isNull()) {
        if (jsonIsInt(params["telemetryIntervalMs"])) {
          p.hasTelemetryIntervalMs = true;
          p.telemetryIntervalMs = params["telemetryIntervalMs"].as<int32_t>();
        } else bad();
      }
      if (!params["commandPollMs"].isNull()) {
        if (jsonIsInt(params["commandPollMs"])) {
          p.hasCommandPollMs = true;
          p.commandPollMs = params["commandPollMs"].as<int32_t>();
        } else bad();
      }
      if (!params["failsafeTimeoutS"].isNull()) {
        if (jsonIsInt(params["failsafeTimeoutS"])) {
          p.hasFailsafeTimeoutS = true;
          p.failsafeTimeoutS = params["failsafeTimeoutS"].as<int32_t>();
        } else bad();
      }
      if (!params["failsafeAction"].isNull()) {
        FailsafeAction fa;
        if (params["failsafeAction"].is<const char*>() &&
            parseFailsafeAction(params["failsafeAction"].as<const char*>(), fa)) {
          p.hasFailsafeAction = true;
          p.failsafeAction = fa;
        } else bad();
      }
      if (!params["motorMaxRunS"].isNull()) {
        if (jsonIsInt(params["motorMaxRunS"])) {
          p.hasMotorMaxRunS = true;
          p.motorMaxRunS = params["motorMaxRunS"].as<int32_t>();
        } else bad();
      }
      if (!params["autoShutdownOnGas"].isNull()) {
        if (params["autoShutdownOnGas"].is<bool>()) {
          p.hasAutoShutdownOnGas = true;
          p.autoShutdownOnGas = params["autoShutdownOnGas"].as<bool>();
        } else bad();
      }
      if (!params["autoShutdownOnTemp"].isNull()) {
        if (params["autoShutdownOnTemp"].is<bool>()) {
          p.hasAutoShutdownOnTemp = true;
          p.autoShutdownOnTemp = params["autoShutdownOnTemp"].as<bool>();
        } else bad();
      }
      if (!params["connectionMode"].isNull()) {
        ConnectionMode cm;
        if (params["connectionMode"].is<const char*>() &&
            parseConnectionMode(params["connectionMode"].as<const char*>(), cm)) {
          p.hasConnectionMode = true;
          p.connectionMode = cm;
        } else bad();
      }
      if (!params["controlLeaseS"].isNull()) {
        if (jsonIsInt(params["controlLeaseS"])) {
          p.hasControlLeaseS = true;
          p.controlLeaseS = params["controlLeaseS"].as<int32_t>();
        } else bad();
      }
      if (!params["allowSimultaneousMotors"].isNull()) {
        if (params["allowSimultaneousMotors"].is<bool>()) {
          p.hasAllowSimultaneousMotors = true;
          p.allowSimultaneousMotors =
              params["allowSimultaneousMotors"].as<bool>();
        } else bad();
      }
    }
  }
  return true;
}

void writeAckJson(const CommandAck& ack, JsonObject obj) {
  obj["commandId"] = ack.commandId;
  obj["action"] = ack.action;
  obj["source"] = ack.source;
  obj["sender"] = ack.sender;
  obj["status"] = toString(ack.status);
  obj["result"] = ack.result;
  obj["error"] = toString(ack.error);
  obj["revision"] = ack.revision;
  obj["receivedAt"] = ack.receivedAt;
  obj["executedAt"] = ack.executedAt;
}

void CommandProcessor::begin(const char* deviceId, const HwCapabilities& caps) {
  core_.reset(deviceId, caps);
  if (!cmdQueue_) {
    cmdQueue_ = xQueueCreate(COMMAND_QUEUE_LEN, sizeof(CommandInput));
  }
  if (!estopQueue_) {
    estopQueue_ = xQueueCreate(4, sizeof(CommandInput));
  }
  if (!cloudAckQueue_) {
    cloudAckQueue_ = xQueueCreate(COMMAND_QUEUE_LEN, sizeof(CommandAck));
  }
  if (!imageMutex_) {
    imageMutex_ = xSemaphoreCreateMutex();
  }
}

bool CommandProcessor::stageOledImage(const char* b64,
                                      const char* expectedSha256,
                                      int32_t width, int32_t height,
                                      CommandInput& cmd) {
  cmd.imageWidth = width;
  cmd.imageHeight = height;
  if (!b64 || !expectedSha256 ||
      width != static_cast<int32_t>(kOledImageWidth) ||
      height != static_cast<int32_t>(kOledImageHeight) ||
      !isValidHexString(expectedSha256, 64)) {
    cmd.oledImageInvalid = true;
    return false;
  }
  if (!imageMutex_) {
    cmd.oledImageBusy = true;
    return false;
  }
  xSemaphoreTake(imageMutex_, portMAX_DELAY);
  if (imageStaged_) {
    cmd.oledImageBusy = true;
    xSemaphoreGive(imageMutex_);
    return false;
  }
  bool ok = decodeOledImageBase64Strict(b64, stagedImage_);
  char actualHash[65] = "";
  if (ok) {
    ok = sha256Hex(stagedImage_, kOledImageBytes, actualHash) &&
         ctEqualHexLower(actualHash, expectedSha256);
  }
  if (!ok) {
    memset(stagedImage_, 0, sizeof(stagedImage_));
    cmd.oledImageInvalid = true;
    xSemaphoreGive(imageMutex_);
    return false;
  }
  if (nextImageTicket_ == 0) nextImageTicket_ = 1;
  imageTicket_ = nextImageTicket_++;
  copyStr(stagedImageHash_, sizeof(stagedImageHash_), actualHash);
  imageStaged_ = true;
  cmd.imageTicket = imageTicket_;
  cmd.oledImageHashMatch = true;
  xSemaphoreGive(imageMutex_);
  return true;
}

void CommandProcessor::releaseOledImageTicket(uint32_t ticket) {
  if (ticket == 0 || !imageMutex_) return;
  xSemaphoreTake(imageMutex_, portMAX_DELAY);
  if (imageStaged_ && imageTicket_ == ticket) {
    imageStaged_ = false;
    imageTicket_ = 0;
    stagedImageHash_[0] = '\0';
  }
  xSemaphoreGive(imageMutex_);
}

bool CommandProcessor::applyStagedOledImage(uint32_t ticket,
                                            ConfigManager& cfg,
                                            OledManager& oled,
                                            DisplayState& display,
                                            bool& outWroteFlash) {
  outWroteFlash = false;
  if (ticket == 0 || !imageMutex_) return false;
  xSemaphoreTake(imageMutex_, portMAX_DELAY);
  if (!imageStaged_ || imageTicket_ != ticket) {
    xSemaphoreGive(imageMutex_);
    return false;
  }
  bool ok = cfg.saveOledImage(stagedImage_, stagedImageHash_, outWroteFlash);
  if (ok) {
    if (outWroteFlash || !oled.hasCustomImage()) {
      oled.setCustomImage(stagedImage_);
    }
    display.hasImage = true;
    copyStr(display.imageHash, sizeof(display.imageHash), stagedImageHash_);
  }
  imageStaged_ = false;
  imageTicket_ = 0;
  stagedImageHash_[0] = '\0';
  xSemaphoreGive(imageMutex_);
  return ok;
}

bool CommandProcessor::enqueueCloud(const CommandInput& cmd) {
  if (cmd.action == CommandAction::EMERGENCY_STOP || cmd.priority >= 10) {
    if (!estopQueue_) return false;
    return xQueueSend(estopQueue_, &cmd, 0) == pdTRUE;
  }
  if (!cmdQueue_) {
    releaseOledImageTicket(cmd.imageTicket);
    return false;
  }
  if (xQueueSend(cmdQueue_, &cmd, 0) != pdTRUE) {
    releaseOledImageTicket(cmd.imageTicket);
    return false;
  }
  return true;
}

bool CommandProcessor::popCloudAck(CommandAck& outAck) {
  if (!cloudAckQueue_) return false;
  return xQueueReceive(cloudAckQueue_, &outAck, 0) == pdTRUE;
}

void CommandProcessor::cancelStagger() {
  staggerActive_ = false;
  staggerStep_ = 0;
}

void CommandProcessor::applyEffects(
    const CommandEffects& fx, const CommandInput& cmd, CommandAck& ack,
    uint32_t nowMonoMs, uint64_t nowEpochMs, const char* sender,
    ReportedState& reported, const SystemSettings& settings,
    DisplayState& display, MotorManager& motors, RelayManager& relays,
    BuzzerManager& buzzer, OledManager& oled, SafetyManager& safety,
    ConfigManager& cfg, SharedState& shared) {
  if (fx.cancelStagger) cancelStagger();

  if (fx.allOff) {
    motors.stopAll(nowMonoMs);
    relays.allOff(nowMonoMs);
  }
  if (fx.emergencyStop) {
    buzzer.clearSilence();
    safety.raiseOrUpdateAlert(AlertType::EMERGENCY_STOP, AlertLevel::CRITICAL,
                              fx.emergencyReason, 1.0f, nowEpochMs, shared);
    shared.markEmergencyDirty();
    shared.markReportedDirty();
  }
  if (fx.emergencyReset) {
    safety.clearAlert(AlertType::EMERGENCY_STOP, nowEpochMs, shared);
    safety.clearAlert(AlertType::FAILSAFE, nowEpochMs, shared);
    shared.markEmergencyDirty();
    shared.markReportedDirty();
  }
  if (fx.setStage1) {
    if (fx.stage1On) {
      motors.stage1().start(fx.stage1Speed, nowMonoMs);
    } else {
      motors.stage1().stop(nowMonoMs);
    }
  } else if (fx.setStage1Speed) {
    motors.stage1().setSpeed(fx.stage1Speed, nowMonoMs);
  }
  if (fx.setStage3) {
    if (fx.stage3On) relays.pump().set(true, nowMonoMs);
    else relays.pump().forceOff(nowMonoMs);
    reported.stage3On = relays.pump().isOn();
  }
  if (fx.setStage4) {
    if (fx.stage4On) {
      motors.stage4().start(fx.stage4Speed, nowMonoMs);
    } else {
      motors.stage4().stop(nowMonoMs);
    }
  } else if (fx.setStage4Speed) {
    motors.stage4().setSpeed(fx.stage4Speed, nowMonoMs);
  }
  if (fx.setStage5) {
    if (fx.stage5On) relays.heatLed().set(true, nowMonoMs);
    else relays.heatLed().forceOff(nowMonoMs);
    reported.stage5On = relays.heatLed().isOn();
  }
  if (fx.startAllStaggered) {
    staggerActive_ = true;
    staggerStep_ = 0;
    staggerNextMs_ = nowMonoMs;
    staggerInc_[0] = fx.staggerIncludeStage1;
    staggerInc_[1] = fx.staggerIncludeStage3;
    staggerInc_[2] = fx.staggerIncludeStage5;
    staggerInc_[3] = fx.staggerIncludeStage4;
    updateStagger(nowMonoMs, reported, settings, motors, relays, shared);
  }
  if (fx.silenceBuzzer) {
    if (fx.silenceDurationS == 0) {
      buzzer.clearSilence();
    } else {
      buzzer.silence(fx.silenceDurationS, nowMonoMs);
    }
    reported.buzzerSilenced = buzzer.isSilenced(nowMonoMs);
    reported.buzzerSilenceLeftS = buzzer.silenceLeftS(nowMonoMs);
    shared.markReportedDirty();
  }
  if (fx.testBuzzer) {
    if (fx.testBuzzerPattern == BuzzerTestPattern::NONE) {
      buzzer.stopTest(nowMonoMs);
    } else {
      BuzzerPattern bp = BuzzerPattern::NONE;
      if (fx.testBuzzerPattern == BuzzerTestPattern::GAS) bp = BuzzerPattern::GAS;
      else if (fx.testBuzzerPattern == BuzzerTestPattern::TEMP) bp = BuzzerPattern::TEMP;
      else if (fx.testBuzzerPattern == BuzzerTestPattern::EMERGENCY) bp = BuzzerPattern::EMERGENCY;
      buzzer.startTest(bp, 5000u, nowMonoMs);
    }
    const BuzzerPattern activeTest = buzzer.testPattern(nowMonoMs);
    reported.buzzerTestPattern =
        activeTest == BuzzerPattern::GAS
            ? BuzzerTestPattern::GAS
            : (activeTest == BuzzerPattern::TEMP
                   ? BuzzerTestPattern::TEMP
                   : (activeTest == BuzzerPattern::EMERGENCY
                          ? BuzzerTestPattern::EMERGENCY
                          : BuzzerTestPattern::NONE));
    shared.markReportedDirty();
  }
  if (fx.applyOledImage) {
    bool wroteFlash = false;
    if (applyStagedOledImage(fx.oledImageTicket, cfg, oled, display,
                             wroteFlash)) {
      display.mode = DisplayMode::IMAGE;
      display.durationS = cmd.hasDisplayDuration
                              ? static_cast<uint32_t>(cmd.displayDurationS)
                              : 0;
      display.appliedAt = nowEpochMs;
      display.appliedMonoMs = nowMonoMs;
      display.revision++;
      cfg.saveDisplayConfig(display);
      shared.markDisplayDirty();
      copyStr(ack.result, sizeof(ack.result),
              wroteFlash ? "OLED image saved & displayed"
                         : "OLED image displayed (unchanged, flash skipped)");
    } else {
      ack.status = CommandStatus::REJECTED;
      ack.error = CommandError::BUSY;
      copyStr(ack.result, sizeof(ack.result),
              "failed to persist OLED image; kept previous image");
    }
  }
  if (fx.settingsChanged) {
    cfg.saveSettings(settings);
    shared.markSettingsDirty();
  }
  if (fx.displayChanged) {
    cfg.saveDisplayConfig(display);
    shared.markDisplayDirty();
  }
  if (fx.stateChanged) {
    reported.ts = nowEpochMs;
    shared.markReportedDirty();
  }
  (void)sender;
}

void CommandProcessor::updateStagger(uint32_t nowMonoMs,
                                     ReportedState& reported,
                                     const SystemSettings& settings,
                                     MotorManager& motors, RelayManager& relays,
                                     SharedState& shared) {
  (void)settings;
  if (!staggerActive_) return;
  if (static_cast<int32_t>(nowMonoMs - staggerNextMs_) < 0) return;

  while (staggerStep_ < 4 && !staggerInc_[staggerStep_]) {
    staggerStep_++;
  }
  if (staggerStep_ >= 4) {
    staggerActive_ = false;
    return;
  }

  switch (staggerStep_) {
    case 0:
      motors.stage1().start(reported.stage1Speed > 0 ? reported.stage1Speed
                                                     : DEFAULT_MOTOR_SPEED_PCT,
                            nowMonoMs);
      reported.stage1On = true;
      break;
    case 1:
      relays.pump().set(true, nowMonoMs);
      reported.stage3On = relays.pump().isOn();
      break;
    case 2:
      relays.heatLed().set(true, nowMonoMs);
      reported.stage5On = relays.heatLed().isOn();
      break;
    case 3:
      motors.stage4().start(reported.stage4Speed > 0 ? reported.stage4Speed
                                                     : DEFAULT_MOTOR4_SPEED_PCT,
                            nowMonoMs);
      reported.stage4On = true;
      break;
  }
  reported.revision++;
  shared.markReportedDirty();
  staggerStep_++;
  staggerNextMs_ = nowMonoMs + ALL_ON_STAGGER_MS;
}

void CommandProcessor::processPending(
    ReportedState& reported, SystemSettings& settings, DisplayState& display,
    MotorManager& motors, RelayManager& relays, BuzzerManager& buzzer,
    OledManager& oled, SafetyManager& safety, ConfigManager& cfg,
    WifiManager& wifi, SharedState& shared, bool gasAlarmActive,
    bool tempAlarmActive) {
  // Always drain priority EMERGENCY_STOP queue first (never overwrites pending E-STOPs).
  CommandInput prio;
  while (estopQueue_ && xQueueReceive(estopQueue_, &prio, 0) == pdTRUE) {
    TimeContext tc;
    tc.ntpSynced = wifi.ntpSynced();
    tc.nowEpochMs = wifi.nowEpochMs();
    tc.bootEpochMs = wifi.bootEpochMs();
    tc.bootServerEpochMs = shared.bootServerEpochMs();
    tc.nowMonoMs = millis();
    tc.nowMonoMs64 = static_cast<uint64_t>(tc.nowMonoMs);

    CommandExecResult res =
        core_.process(prio, tc, reported, settings, display, safety.logic(),
                      gasAlarmActive, tempAlarmActive);
    applyEffects(res.effects, prio, res.ack, tc.nowMonoMs, tc.nowEpochMs,
                 prio.sender, reported, settings, display, motors, relays,
                 buzzer, oled, safety, cfg, shared);
    if (prio.imageTicket != 0) releaseOledImageTicket(prio.imageTicket);
    if (!prio.fromLocal && cloudAckQueue_) {
      xQueueSend(cloudAckQueue_, &res.ack, 0);
    }
  }

  // Drain queued normal commands serially.
  CommandInput cmd;
  while (cmdQueue_ && xQueueReceive(cmdQueue_, &cmd, 0) == pdTRUE) {
    TimeContext tc;
    tc.ntpSynced = wifi.ntpSynced();
    tc.nowEpochMs = wifi.nowEpochMs();
    tc.bootEpochMs = wifi.bootEpochMs();
    tc.bootServerEpochMs = shared.bootServerEpochMs();
    tc.nowMonoMs = millis();
    tc.nowMonoMs64 = static_cast<uint64_t>(tc.nowMonoMs);

    CommandExecResult res =
        core_.process(cmd, tc, reported, settings, display, safety.logic(),
                      gasAlarmActive, tempAlarmActive);
    applyEffects(res.effects, cmd, res.ack, tc.nowMonoMs, tc.nowEpochMs,
                 cmd.sender, reported, settings, display, motors, relays,
                 buzzer, oled, safety, cfg, shared);
    if (cmd.imageTicket != 0) releaseOledImageTicket(cmd.imageTicket);
    if (!cmd.fromLocal && cloudAckQueue_) {
      xQueueSend(cloudAckQueue_, &res.ack, 0);
    }
  }
}

void CommandProcessor::executeLocalSync(
    const CommandInput& cmd, CommandAck& outAck, ReportedState& reported,
    SystemSettings& settings, DisplayState& display, MotorManager& motors,
    RelayManager& relays, BuzzerManager& buzzer, OledManager& oled,
    SafetyManager& safety, ConfigManager& cfg, WifiManager& wifi,
    SharedState& shared, bool gasAlarmActive, bool tempAlarmActive) {
  // First process any already-queued priority / cloud commands serially.
  processPending(reported, settings, display, motors, relays, buzzer, oled,
                 safety, cfg, wifi, shared, gasAlarmActive, tempAlarmActive);

  // Route local command through the exact same CommandCore on core 1 and
  // return its acknowledgement synchronously to the HTTP handler.
  TimeContext tc;
  tc.ntpSynced = wifi.ntpSynced();
  tc.nowEpochMs = wifi.nowEpochMs();
  tc.bootEpochMs = wifi.bootEpochMs();
  tc.bootServerEpochMs = shared.bootServerEpochMs();
  tc.nowMonoMs = millis();
  tc.nowMonoMs64 = static_cast<uint64_t>(tc.nowMonoMs);

  CommandExecResult res =
      core_.process(cmd, tc, reported, settings, display, safety.logic(),
                    gasAlarmActive, tempAlarmActive);
  applyEffects(res.effects, cmd, res.ack, tc.nowMonoMs, tc.nowEpochMs,
               cmd.sender, reported, settings, display, motors, relays, buzzer,
               oled, safety, cfg, shared);
  if (cmd.imageTicket != 0) releaseOledImageTicket(cmd.imageTicket);
  outAck = res.ack;
  if (outAck.mirrorToCloud) {
    shared.pushAckMirror(outAck);
  }
}

}  // namespace w2w
