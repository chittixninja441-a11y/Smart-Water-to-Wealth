#pragma once
#include <WebServer.h>
#include <WiFiUdp.h>
#include <stdint.h>

#include "buzzer_manager.h"
#include "command_processor.h"
#include "config_manager.h"
#include "motor_manager.h"
#include "oled_manager.h"
#include "relay_manager.h"
#include "safety_manager.h"
#include "telemetry_snapshot.h"
#include "wifi_manager.h"

namespace w2w {

struct LocalServerDeps {
  ConfigManager* cfg = nullptr;
  SharedState* shared = nullptr;
  CommandProcessor* cmdProc = nullptr;
  WifiManager* wifi = nullptr;
  MotorManager* motors = nullptr;
  RelayManager* relays = nullptr;
  BuzzerManager* buzzer = nullptr;
  OledManager* oled = nullptr;
  SafetyManager* safety = nullptr;
  ReportedState* reported = nullptr;
  SystemSettings* settings = nullptr;
  DisplayState* display = nullptr;
  bool* gasAlarm = nullptr;
  bool* tempAlarm = nullptr;
  void (*onStateMutated)(uint32_t nowMonoMs) = nullptr;
  void (*onCloudConfigChanged)() = nullptr;
};

class LocalServer {
 public:
  LocalServer();

  void begin(const LocalServerDeps& deps);
  void update(uint32_t nowMonoMs);

 private:
  void handleDiscovery();
  void sendJson(int status, const String& json);
  bool checkLockout(uint32_t nowMonoMs);
  bool verifySignedRequest(const char* method, const char* path,
                           const String& body, char outPairId[12]);

  void onInfo();
  void onPairChallenge();
  void onPair();
  void onPairCounter();
  void onStatus();
  void onCommand();
  void onWifi();
  void onCloud();
  void onPin();
  void onReboot();

  LocalServerDeps deps_;
  WebServer server_;
  WiFiUDP udp_;
  bool started_ = false;

  // Pairing challenge + brute-force lockout
  char activeChallenge_[33] = "";
  uint32_t challengeCreatedMs_ = 0;
  uint8_t failedPairAttempts_ = 0;
  uint32_t lockoutUntilMs_ = 0;

  // Deferred reboot so HTTP response flushes cleanly
  bool rebootPending_ = false;
  uint32_t rebootAtMs_ = 0;
};

}  // namespace w2w
