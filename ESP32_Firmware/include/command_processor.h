#pragma once
#include <ArduinoJson.h>
#include <freertos/FreeRTOS.h>
#include <freertos/queue.h>
#include <freertos/semphr.h>
#include <stdint.h>

#include "buzzer_manager.h"
#include "config_manager.h"
#include "motor_manager.h"
#include "oled_manager.h"
#include "protocol_logic.h"
#include "relay_manager.h"
#include "safety_manager.h"
#include "telemetry_snapshot.h"
#include "wifi_manager.h"

namespace w2w {

class CommandProcessor;

// Shared JSON parsers/serializers used by both CloudManager and LocalServer.
bool parseCommandJson(const JsonObjectConst& obj, bool fromLocal,
                      const char* localPairId, const char* defaultDeviceId,
                      uint64_t nowEpochMs, uint64_t nowMonoMs64,
                      CommandInput& out, CommandProcessor* imgProc = nullptr);
void writeAckJson(const CommandAck& ack, JsonObject obj);

class CommandProcessor {
 public:
  void begin(const char* deviceId, const HwCapabilities& caps);

  // Thread-safe enqueue from core-0 CloudManager (returns false if full).
  bool enqueueCloud(const CommandInput& cmd);

  // Core-1 synchronous execution for LocalServer (routes through the same
  // serialized queue + priority E-STOP slot and returns ack directly).
  void executeLocalSync(const CommandInput& cmd, CommandAck& outAck,
                        ReportedState& reported, SystemSettings& settings,
                        DisplayState& display, MotorManager& motors,
                        RelayManager& relays, BuzzerManager& buzzer,
                        OledManager& oled, SafetyManager& safety,
                        ConfigManager& cfg, WifiManager& wifi,
                        SharedState& shared, bool gasAlarmActive,
                        bool tempAlarmActive);

  // Core-1 queue drain (called every loop).
  void processPending(ReportedState& reported, SystemSettings& settings,
                      DisplayState& display, MotorManager& motors,
                      RelayManager& relays, BuzzerManager& buzzer,
                      OledManager& oled, SafetyManager& safety,
                      ConfigManager& cfg, WifiManager& wifi,
                      SharedState& shared, bool gasAlarmActive,
                      bool tempAlarmActive);

  // 1-slot OLED image staging mailbox (keeps CommandInput small).
  bool stageOledImage(const char* b64, const char* expectedSha256,
                      int32_t width, int32_t height, CommandInput& cmd);
  void releaseOledImageTicket(uint32_t ticket);

  // Updates non-blocking staggered ALL_ON sequence.
  void updateStagger(uint32_t nowMonoMs, ReportedState& reported,
                     const SystemSettings& settings, MotorManager& motors,
                     RelayManager& relays, SharedState& shared);
  void cancelStagger();

  // Thread-safe dequeue of acks produced for cloud commands (core-0 consumes).
  bool popCloudAck(CommandAck& outAck);

  void setDeviceId(const char* deviceId) { core_.setDeviceId(deviceId); }
  CommandCore& core() { return core_; }

 private:
  void applyEffects(const CommandEffects& fx, const CommandInput& cmd,
                    CommandAck& ack, uint32_t nowMonoMs, uint64_t nowEpochMs,
                    const char* sender, ReportedState& reported,
                    const SystemSettings& settings, DisplayState& display,
                    MotorManager& motors, RelayManager& relays,
                    BuzzerManager& buzzer, OledManager& oled,
                    SafetyManager& safety, ConfigManager& cfg,
                    SharedState& shared);
  bool applyStagedOledImage(uint32_t ticket, ConfigManager& cfg,
                            OledManager& oled, DisplayState& display,
                            bool& outWroteFlash);

  CommandCore core_;
  QueueHandle_t cmdQueue_ = nullptr;
  QueueHandle_t estopQueue_ = nullptr;
  QueueHandle_t cloudAckQueue_ = nullptr;
  SemaphoreHandle_t imageMutex_ = nullptr;
  bool imageStaged_ = false;
  uint32_t imageTicket_ = 0;
  uint32_t nextImageTicket_ = 1;
  uint8_t stagedImage_[kOledImageBytes]{};
  char stagedImageHash_[65] = "";

  // Non-blocking staggered ALL_ON state
  bool staggerActive_ = false;
  uint8_t staggerStep_ = 0;
  uint32_t staggerNextMs_ = 0;
  bool staggerInc_[4] = {false, false, false, false};  // s1, s3, s5, s4
};

}  // namespace w2w
