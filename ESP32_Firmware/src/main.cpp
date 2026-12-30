// Smart Waste-to-Wealth v4.0 — ESP32 Main Firmware
// Developer: Code with Akki | LCIT College of Commerce & Science, Dept. of Chemistry
//
// Core 1 (this file / loop): safe GPIO latch, sensors, safety interlocks,
//   actuators, buzzer, OLED, Wi-Fi/NTP, LocalServer (HTTP :80 + UDP :4210),
//   serialized CommandProcessor, and Serial provisioning console.
// Core 0 (CloudManager task): Firebase Auth + RTDB REST over TLS with
//   Google Trust Services root CAs (no setInsecure()).

#include <Arduino.h>
#include <esp_task_wdt.h>
#include <stdio.h>
#include <string.h>

#include "buzzer_manager.h"
#include "cloud_manager.h"
#include "command_processor.h"
#include "config.h"
#include "config_manager.h"
#include "dht_manager.h"
#include "local_server.h"
#include "motor_manager.h"
#include "mq2_manager.h"
#include "oled_manager.h"
#include "pins.h"
#include "protocol_logic.h"
#include "relay_manager.h"
#include "safety_manager.h"
#include "telemetry_snapshot.h"
#include "turbidity_simulator.h"
#include "version.h"
#include "wifi_manager.h"

using namespace w2w;

// Double default Arduino loopTask stack (8 KB -> 16 KB) so WebServer +
// HMAC-SHA256 + ArduinoJson never overflow onto Core 0 / heap_tlsf RAM.
size_t getArduinoLoopTaskStackSize(void) {
  return 16384;
}

namespace {

// Latch every actuator/indicator output pin to its OFF level immediately.
void forceAllOutputsOffEarly() {
  digitalWrite(Pins::L298N_ENA, LOW);
  digitalWrite(Pins::L298N_IN1, LOW);
  digitalWrite(Pins::L298N_IN2, LOW);
  digitalWrite(Pins::L298N_ENB, LOW);
  digitalWrite(Pins::L298N_IN3, LOW);
  digitalWrite(Pins::L298N_IN4, LOW);
  digitalWrite(Pins::RELAY_IN1, kRelayOffLevel);
  digitalWrite(Pins::RELAY_IN2, kRelayOffLevel);
  digitalWrite(Pins::BUZZER, kBuzzerOffLevel);

  pinMode(Pins::L298N_ENA, OUTPUT);
  pinMode(Pins::L298N_IN1, OUTPUT);
  pinMode(Pins::L298N_IN2, OUTPUT);
  pinMode(Pins::L298N_ENB, OUTPUT);
  pinMode(Pins::L298N_IN3, OUTPUT);
  pinMode(Pins::L298N_IN4, OUTPUT);
  pinMode(Pins::RELAY_IN1, OUTPUT);
  pinMode(Pins::RELAY_IN2, OUTPUT);
  pinMode(Pins::BUZZER, OUTPUT);
}

ConfigManager gConfig;
SharedState gShared;
MotorManager gMotors;
RelayManager gRelays;
Mq2Manager gMq2;
DhtManager gDht;
TurbiditySimulator gTurbidity;
BuzzerManager gBuzzer;
OledManager gOled;
WifiManager gWifi;
SafetyManager gSafety;
CommandProcessor gCmdProc;
CloudManager gCloud;
LocalServer gLocal;

SystemSettings gSettings;
DisplayState gDisplay;
ReportedState gReported;
DiagReport gDiag;
uint32_t gDiagSeq = 0;
bool gBootDiagDone = false;
bool gGasAlarm = false;
bool gTempAlarm = false;
#if WATER_LEVEL_SENSORS_ENABLED
DualTankWaterLogic gWaterLevel;
WaterLevelReading gWaterReading;
uint32_t gLastWaterSampleMs = 0;
uint16_t readMedian5Adc(uint8_t pin) {
  uint16_t v[5];
  for (int i = 0; i < 5; ++i) v[i] = analogRead(pin);
  for (int i = 0; i < 4; ++i) {
    for (int j = i + 1; j < 5; ++j) {
      if (v[j] < v[i]) {
        const uint16_t tmp = v[i];
        v[i] = v[j];
        v[j] = tmp;
      }
    }
  }
  return v[2];
}

WaterLevelDecision sampleWaterLevelNow(uint32_t nowMs) {
  uint16_t lowerOffRaw = 0;
  uint16_t upperOffRaw = 0;
  if (Pins::WATER_POWER_PIN >= 0) {
    digitalWrite(static_cast<uint8_t>(Pins::WATER_POWER_PIN), LOW);
    delay(2);
    lowerOffRaw = readMedian5Adc(Pins::WATER_LOWER_ADC_PIN);
    upperOffRaw = readMedian5Adc(Pins::WATER_UPPER_ADC_PIN);
    digitalWrite(static_cast<uint8_t>(Pins::WATER_POWER_PIN), HIGH);
    delay(WATER_PULSE_SETTLE_MS);
  }
  const uint16_t lowerRaw = readMedian5Adc(Pins::WATER_LOWER_ADC_PIN);
  const uint16_t upperRaw = readMedian5Adc(Pins::WATER_UPPER_ADC_PIN);
  if (Pins::WATER_POWER_PIN >= 0) {
    digitalWrite(static_cast<uint8_t>(Pins::WATER_POWER_PIN), LOW);
  }
  const bool safetyLocked =
      gSafety.logic().currentLock(gGasAlarm, gTempAlarm) != SafetyLock::NONE;
  const WaterLevelDecision wl = gWaterLevel.update(
      lowerRaw, upperRaw, gRelays.pump().isOn(), safetyLocked, nowMs);
  gWaterReading.enabled = true;
  gWaterReading.lowerRaw = lowerRaw;
  gWaterReading.upperRaw = upperRaw;
  gWaterReading.lowerOffRaw = lowerOffRaw;
  gWaterReading.upperOffRaw = upperOffRaw;
  gWaterReading.lowerPct = wl.lowerPct;
  gWaterReading.upperPct = wl.upperPct;
  gWaterReading.state = wl.state;
  gWaterReading.lowerFault =
      (Pins::WATER_POWER_PIN >= 0) && (lowerOffRaw > 1500u);
  gWaterReading.upperFault =
      (Pins::WATER_POWER_PIN >= 0) && (upperOffRaw > 1500u);
  gWaterReading.lockLow =
      wl.lockLowWater || wl.lowerPct <= 25u || wl.state == WaterLevelState::LOCK_LOW_WATER;
  gWaterReading.lockOverflow =
      wl.lockOverflow || wl.upperPct >= 80u || wl.state == WaterLevelState::LOCK_OVERFLOW;
  return wl;
}
#endif

uint32_t gTelemetrySeq = 0;
uint32_t gLastSnapshotMs = 0;
uint32_t gLastHeartbeatMs = 0;
uint32_t gHeartbeatSeq = 0;

// Serial provisioning line buffer
char gSerialBuf[256]{};
size_t gSerialLen = 0;

void publishSnapshotNow(uint32_t nowMs) {
  static TelemetrySnapshot snap;
  snap = TelemetrySnapshot{};
  snap.seq = ++gTelemetrySeq;
  snap.ts = gWifi.nowEpochMs();
  snap.uptimeMs = nowMs;
  snap.gas = gMq2.reading();
  snap.dht = gDht.reading();
  snap.turbidity = gTurbidity.reading();
#if WATER_LEVEL_SENSORS_ENABLED
  snap.waterLevel = gWaterReading;
#else
  snap.waterLevel = WaterLevelReading{};
#endif

  snap.net.rssi = gWifi.rssi();
  snap.net.mode = gSettings.connectionMode;
  gWifi.ipString(snap.net.ip, sizeof(snap.net.ip));
  snap.net.wifi = gWifi.staConnected();
  snap.net.apActive = gWifi.apActive();
  snap.net.cloudState = gShared.cloudState();
  snap.net.cloud = gShared.cloudOnline();

  snap.heap = ESP.getFreeHeap();

  // Sync dynamic motor ramp% & actual relay states into reportedState
  gReported.stage1On = gMotors.stage1().isOn();
  gReported.stage1RampPct = gMotors.stage1().rampPct();
  gReported.stage3On = gRelays.pump().isOn();
  gReported.stage4On = gMotors.stage4().isOn();
  gReported.stage4RampPct = gMotors.stage4().rampPct();
  gReported.stage5On = gRelays.heatLed().isOn();
  gReported.emergency = gSafety.logic().isEmergencyLatched();
  gReported.safetyLock = gSafety.logic().currentLock(gGasAlarm, gTempAlarm);
  gReported.powerBudgetVerified =
      (HW_POWER_BUDGET_VERIFIED != 0) && gSettings.allowSimultaneousMotors;
  gReported.buzzerSilenced = gBuzzer.isSilenced(nowMs);
  gReported.buzzerSilenceLeftS = gBuzzer.silenceLeftS(nowMs);
  const BuzzerPattern activeTest = gBuzzer.testPattern(nowMs);
  gReported.buzzerTestPattern =
      activeTest == BuzzerPattern::GAS
          ? BuzzerTestPattern::GAS
          : (activeTest == BuzzerPattern::TEMP
                 ? BuzzerTestPattern::TEMP
                 : (activeTest == BuzzerPattern::EMERGENCY
                        ? BuzzerTestPattern::EMERGENCY
                        : BuzzerTestPattern::NONE));
  gReported.controlLease = gCmdProc.core().lease().state();

  snap.reported = gReported;
  snap.settings = gSettings;
  snap.display = gDisplay;
  snap.emergency = gSafety.logic().emergency();
  gSafety.copyAlertsTo(snap.alerts);

  if (static_cast<uint32_t>(nowMs - gLastHeartbeatMs) >=
      static_cast<uint32_t>(gSettings.telemetryIntervalMs) * 2u) {
    gLastHeartbeatMs = nowMs;
    gHeartbeatSeq++;
  }
  snap.heartbeat.seq = gHeartbeatSeq;
  snap.heartbeat.uptimeMs = nowMs;
  snap.heartbeat.ts = snap.ts;
  snap.heartbeat.online = true;
  snap.heartbeat.mode = gSettings.connectionMode;
  snap.heartbeat.rssi = snap.net.rssi;

  snap.diag = gDiag;
  snap.safeMode = gSafety.logic().isSafeMode();
  snap.ntpSynced = gWifi.ntpSynced();
  snap.buzzerSilenced = gBuzzer.isSilenced(nowMs);
  snap.buzzerSilenceLeftS = gBuzzer.silenceLeftS(nowMs);

  gShared.publish(snap);
}

void runSelfDiagnostics(DiagSource source, bool chirpBuzzer, uint32_t nowMs) {
  DiagInputs in;
  in.seq = ++gDiagSeq;
  in.ts = gWifi.nowEpochMs();
  in.uptimeMs = nowMs;
  in.source = source;

  in.oledWasDetected = gOled.detected();
  in.oledDriver = gOled.driver();
  in.oledProbeOk = gOled.probeNow();
  in.oledAddress = gOled.address();

  const DhtReading& dht = gDht.reading();
  in.dhtOk = dht.ok;
  in.dhtFault = gDht.isFault();
  in.dhtTempC = dht.tempC;
  in.dhtHumidity = dht.humidity;

  const GasReading& gas = gMq2.reading();
  in.gasState = gas.state;
  in.gasRaw = gas.raw;
  in.gasSensorVoltage = gas.sensorVoltage;
  in.gasThreshold = gas.threshold;
  in.gasWarmupLeftS = gas.warmupLeftS;

  in.nvsOk = gConfig.nvsOk();
  in.hasWifi = gConfig.hasWifiConfig();
  in.hasCloud = gConfig.hasCloudConfig();
  in.isDefaultPin = gConfig.isDefaultPin();

  in.connectionMode = gSettings.connectionMode;
  in.wifiConnected = gWifi.staConnected();
  in.apActive = gWifi.apActive();
  in.rssi = gWifi.rssi();
  in.ntpSynced = gWifi.ntpSynced();
  in.cloudOnline = gShared.cloudOnline();
  in.cloudState = gShared.cloudState();

  in.freeHeap = ESP.getFreeHeap();
  in.resetReason = gSafety.resetReasonStr();
  in.abnormalResets = gSafety.abnormalResetCount();
  in.safeMode = gSafety.logic().isSafeMode();

  in.buzzerSilenced = gBuzzer.isSilenced(nowMs);
  in.buzzerSilenceLeftS = gBuzzer.silenceLeftS(nowMs);
  if (chirpBuzzer && source != DiagSource::BOOT) {
    if (in.safeMode || gGasAlarm || gTempAlarm ||
        gSafety.logic().isEmergencyLatched()) {
      in.buzzerChirpBlocked = true;
    } else {
      in.buzzerChirped = gBuzzer.chirpOnce(50u, nowMs);
      if (!in.buzzerChirped) in.buzzerChirpBlocked = true;
    }
  }

#if WATER_LEVEL_SENSORS_ENABLED
  sampleWaterLevelNow(nowMs);
  in.waterEnabled = true;
  in.waterLowerRaw = gWaterReading.lowerRaw;
  in.waterLowerOffRaw = gWaterReading.lowerOffRaw;
  in.waterLowerPct = gWaterReading.lowerPct;
  in.waterLowerFault = gWaterReading.lowerFault;
  in.waterUpperRaw = gWaterReading.upperRaw;
  in.waterUpperOffRaw = gWaterReading.upperOffRaw;
  in.waterUpperPct = gWaterReading.upperPct;
  in.waterUpperFault = gWaterReading.upperFault;
#endif
  in.stage1On = gMotors.stage1().isOn();
  in.stage4On = gMotors.stage4().isOn();
  in.stage3On = gRelays.pump().isOn();
  in.stage5On = gRelays.heatLed().isOn();

  gDiag = evaluateDiagnostics(in);
  Serial.printf("[DIAG] #%lu (%s) overall=%s\n",
                static_cast<unsigned long>(gDiag.seq), toString(gDiag.source),
                toString(gDiag.overall));
  Serial.printf("  OLED   : %-4s | %s\n", toString(gDiag.oled.status), gDiag.oled.detail);
  Serial.printf("  DHT11  : %-4s | %s\n", toString(gDiag.dht11.status), gDiag.dht11.detail);
  Serial.printf("  MQ-2   : %-4s | %s\n", toString(gDiag.mq2.status), gDiag.mq2.detail);
  Serial.printf("  NVS    : %-4s | %s\n", toString(gDiag.nvs.status), gDiag.nvs.detail);
  Serial.printf("  Network: %-4s | %s\n", toString(gDiag.network.status), gDiag.network.detail);
  Serial.printf("  Memory : %-4s | %s\n", toString(gDiag.memory.status), gDiag.memory.detail);
  Serial.printf("  Buzzer : %-4s | %s\n", toString(gDiag.buzzer.status), gDiag.buzzer.detail);
  Serial.printf("  WaterL : %-4s | %s\n", toString(gDiag.waterLower.status), gDiag.waterLower.detail);
  Serial.printf("  WaterU : %-4s | %s\n", toString(gDiag.waterUpper.status), gDiag.waterUpper.detail);
  Serial.printf("  L298N  : %-4s | %s\n", toString(gDiag.l298n.status), gDiag.l298n.detail);
  Serial.printf("  Relays : %-4s | %s\n", toString(gDiag.relays.status), gDiag.relays.detail);

  gShared.markDiagDirty();
  publishSnapshotNow(nowMs);
}

void printSerialStatus() {
  char devId[40];
  char ip[20];
  gConfig.deviceId(devId, sizeof(devId));
  gWifi.ipString(ip, sizeof(ip));
  Serial.println("--- W2W v4.0 STATUS ---");
  Serial.printf("DeviceId: %s | FW: %s | PinProfile: %s\n", devId, FW_VERSION,
                Pins::kPinProfileName);
  Serial.printf("Reset: %s | SafeMode: %s | Heap: %luB\n",
                gSafety.resetReasonStr(),
                gSafety.logic().isSafeMode() ? "YES" : "NO",
                static_cast<unsigned long>(ESP.getFreeHeap()));
  Serial.printf("Mode: %s | WiFi: %s | IP: %s | AP: %s | Cloud: %s\n",
                toString(gSettings.connectionMode),
                gWifi.staConnected() ? "UP" : "DOWN", ip,
                gWifi.apSsid(), toString(gShared.cloudState()));
  Serial.printf("Pairings: %u | OLED: %s (%s 0x%02X)\n",
                gConfig.pairingCount(), gOled.detected() ? "OK" : "NONE",
                toString(gDisplay.driver), gDisplay.i2cAddress);
  Serial.printf("MQ2: raw=%u %.1f%% %s | DHT: %.1fC %.0f%% %s | NTU: %.1f [SIM]\n",
                gMq2.reading().raw, gMq2.reading().pct,
                toString(gMq2.reading().state), gDht.reading().tempC,
                gDht.reading().humidity, toString(gDht.reading().state),
                gTurbidity.reading().ntu);
#if WATER_LEVEL_SENSORS_ENABLED
  Serial.printf("Water: L=%u%%(raw=%u,off=%u%s) U=%u%%(raw=%u,off=%u%s) | %s\n",
                gWaterReading.lowerPct, gWaterReading.lowerRaw,
                gWaterReading.lowerOffRaw,
                gWaterReading.lowerFault ? ",FAULT" : (gWaterReading.lockLow ? ",LOW" : ""),
                gWaterReading.upperPct, gWaterReading.upperRaw,
                gWaterReading.upperOffRaw,
                gWaterReading.upperFault ? ",FAULT" : (gWaterReading.lockOverflow ? ",FULL" : ""),
                toString(gWaterReading.state));
#else
  Serial.println("Water: DISABLED (WATER_LEVEL_SENSORS_ENABLED=0)");
#endif
  Serial.printf("Outputs: S1=%s S3=%s S4=%s S5=%s | Lock=%s | Rev=%lu\n",
                gReported.stage1On ? "ON" : "OFF",
                gReported.stage3On ? "ON" : "OFF",
                gReported.stage4On ? "ON" : "OFF",
                gReported.stage5On ? "ON" : "OFF",
                toString(gSafety.logic().currentLock(gGasAlarm, gTempAlarm)),
                static_cast<unsigned long>(gReported.revision));
  Serial.println("Commands: wifi <ssid> <pass> | cloud <apiKey> <dbUrl> <email> <pass> <deviceId> | mode <local|hybrid|cloud> | pin <digits> | diag [chirp] | fb [name] [1-5] | water | status | factory-reset CONFIRM");
}

void handleSerialCommand(char* line) {
  // Trim leading spaces
  while (*line == ' ' || *line == '\t') ++line;
  if (!line[0]) return;

  // Tokenize up to 7 space-delimited args (never echo passwords/PIN!)
  char* argv[7]{};
  int argc = 0;
  char* p = line;
  while (*p && argc < 7) {
    argv[argc++] = p;
    while (*p && *p != ' ' && *p != '\t') ++p;
    if (*p) {
      *p++ = '\0';
      while (*p == ' ' || *p == '\t') ++p;
    }
  }

  if (strEq(argv[0], "status")) {
    printSerialStatus();
  } else if (strEq(argv[0], "diag")) {
    const bool chirp = argc >= 2 && (strEq(argv[1], "chirp") || strEq(argv[1], "CHIRP"));
    runSelfDiagnostics(DiagSource::SERIAL_CLI, chirp, millis());
  } else if (strEq(argv[0], "fb")) {
    const char* name = argc >= 2 ? argv[1] : "Visitor";
    int rating = argc >= 3 ? atoi(argv[2]) : 5;
    if (rating < 1) rating = 1;
    if (rating > 5) rating = 5;
    gOled.showFeedbackReaction(name, static_cast<uint8_t>(rating), millis(), 8000u);
    gBuzzer.playThankYou(millis());
    Serial.printf("[CLI] OLED feedback popup triggered: '%s' (%d/5) for 8s\n", name, rating);
  } else if (strEq(argv[0], "water")) {
#if WATER_LEVEL_SENSORS_ENABLED
    sampleWaterLevelNow(millis());
    Serial.printf("[WATER] Pins: Lower=D%u(GPIO%u) Upper=VP(GPIO%u) Power=D%d\n",
                  Pins::WATER_LOWER_ADC_PIN, Pins::WATER_LOWER_ADC_PIN,
                  Pins::WATER_UPPER_ADC_PIN, Pins::WATER_POWER_PIN);
    Serial.printf("[WATER] Lower: off=%u on=%u -> %u%% (dry=%u wet=%u) %s\n",
                  gWaterReading.lowerOffRaw, gWaterReading.lowerRaw,
                  gWaterReading.lowerPct, WATER_LOWER_DRY_RAW,
                  WATER_LOWER_WET_RAW,
                  gWaterReading.lowerFault
                      ? "[FAULT:SIGNAL_HIGH_OFF]"
                      : (gWaterReading.lowerRaw >= 4080u
                             ? "[MAX:CHECK_WIRING_OR_WET]"
                             : (gWaterReading.lockLow ? "[LOW/DRY]" : "[OK]")));
    Serial.printf("[WATER] Upper: off=%u on=%u -> %u%% (dry=%u wet=%u) %s\n",
                  gWaterReading.upperOffRaw, gWaterReading.upperRaw,
                  gWaterReading.upperPct, WATER_UPPER_DRY_RAW,
                  WATER_UPPER_WET_RAW,
                  gWaterReading.upperFault
                      ? "[FAULT:SIGNAL_HIGH_OFF]"
                      : (gWaterReading.upperRaw >= 4080u
                             ? "[MAX:CHECK_WIRING_OR_FULL]"
                             : (gWaterReading.lockOverflow ? "[FULL/OVF]" : "[OK]")));
    Serial.printf("[WATER] State: %s | Pump: %s\n",
                  toString(gWaterReading.state),
                  gRelays.pump().isOn() ? "ON" : "OFF");
#else
    Serial.println("[WATER] Disabled (WATER_LEVEL_SENSORS_ENABLED=0)");
#endif
  } else if (strEq(argv[0], "wifi")) {
    if (argc < 2) {
      Serial.println("[CLI] Usage: wifi <ssid> <pass>");
      return;
    }
    const char* pass = argc >= 3 ? argv[2] : "";
    if (gConfig.setWifi(argv[1], pass)) {
      Serial.printf("[CLI] Saved Wi-Fi SSID '%s' (reboot to apply cleanly)\n",
                    argv[1]);
    } else {
      Serial.println("[CLI] Invalid Wi-Fi parameters");
    }
  } else if (strEq(argv[0], "cloud")) {
    if (argc < 6) {
      Serial.println(
          "[CLI] Usage: cloud <apiKey> <dbUrl> <email> <pass> <deviceId>");
      return;
    }
    if (gConfig.setCloud(argv[1], argv[2], argv[3], argv[4], argv[5])) {
      gCmdProc.setDeviceId(argv[5]);
      gCloud.resetSession();
      Serial.printf("[CLI] Saved Firebase config for deviceId '%s' (cloud session reset)\n", argv[5]);
    } else {
      Serial.println("[CLI] Invalid cloud config (https:// URL and valid deviceId required)");
    }
  } else if (strEq(argv[0], "mode")) {
    if (argc < 2) {
      Serial.printf("[CLI] Current mode: %s. Usage: mode <local|hybrid|cloud>\n",
                    toString(gSettings.connectionMode));
      return;
    }
    ConnectionMode nextMode;
    if (strEq(argv[1], "local") || strEq(argv[1], "LOCAL")) {
      nextMode = ConnectionMode::LOCAL;
    } else if (strEq(argv[1], "hybrid") || strEq(argv[1], "HYBRID")) {
      nextMode = ConnectionMode::HYBRID;
    } else if (strEq(argv[1], "cloud") || strEq(argv[1], "CLOUD")) {
      nextMode = ConnectionMode::CLOUD;
    } else {
      Serial.println("[CLI] Usage: mode <local|hybrid|cloud>");
      return;
    }
    gSettings.connectionMode = nextMode;
    gConfig.saveSettings(gSettings);
    gShared.markSettingsDirty();
    Serial.printf("[CLI] ESP32 connectionMode set to %s (Cloud sync %s)\n",
                  toString(nextMode),
                  nextMode == ConnectionMode::LOCAL ? "OFF" : "ON");
  } else if (strEq(argv[0], "pin")) {
    if (argc < 2) {
      Serial.println("[CLI] Usage: pin <6-8 digits>");
      return;
    }
    if (gConfig.setPin(argv[1])) {
      Serial.println("[CLI] PIN updated; all local pairings revoked");
    } else {
      Serial.println("[CLI] Invalid PIN (must be 6-8 digits)");
    }
  } else if (strEq(argv[0], "factory-reset")) {
    if (argc == 2 && strEq(argv[1], "CONFIRM")) {
      gMotors.stopAll(millis());
      gRelays.allOff(millis());
      gConfig.factoryReset();
      Serial.println("[CLI] Factory reset complete; rebooting...");
      Serial.flush();
      ESP.restart();
    } else {
      Serial.println("[CLI] Usage: factory-reset CONFIRM");
    }
  } else {
    Serial.println("[CLI] Unknown command. Type 'status' for help.");
  }
}

void pollSerialConsole() {
  while (Serial.available() > 0) {
    char c = static_cast<char>(Serial.read());
    if (c == '\r') continue;
    if (c == '\n') {
      gSerialBuf[gSerialLen] = '\0';
      handleSerialCommand(gSerialBuf);
      gSerialLen = 0;
    } else if (gSerialLen + 1 < sizeof(gSerialBuf)) {
      gSerialBuf[gSerialLen++] = c;
    }
  }
}

}  // namespace

void setup() {
  // 1. VERY FIRST ACTION: latch every output pin to its OFF level before
  //    Serial, Wi-Fi, or any library initializes.
  forceAllOutputsOffEarly();

  Serial.begin(115200);
  const uint32_t bootMs = millis();

  Serial.println("\n====================================================");
  Serial.printf(" Smart Waste-to-Wealth v%s (%s)\n", FW_VERSION, FW_BOARD);
  Serial.printf(" %s | %s | %s\n", FW_ORG_BRAND, FW_DEVELOPER_NAME,
                FW_DEVELOPER_DEPT);
  Serial.printf(" Pin profile: %s | HW_POWER_BUDGET_VERIFIED=%d\n",
                Pins::kPinProfileName, HW_POWER_BUDGET_VERIFIED);
  Serial.printf(" Relay active-HIGH=%d | Buzzer active-HIGH=%d | MQ2 div=%.1f\n",
                RELAY_GPIO_ACTIVE_HIGH, BUZZER_GPIO_ACTIVE_HIGH,
                static_cast<double>(MQ2_DIVIDER_RATIO));
  Serial.println("====================================================");

  // 2. Configuration & shared state
  gShared.begin();
  gConfig.begin();
  gSettings = gConfig.settings();
  gDisplay = gConfig.displayConfig();
  gDisplay.appliedMonoMs = bootMs;

  char devId[40];
  gConfig.deviceId(devId, sizeof(devId));

  // 3. Hardware managers (all outputs remain OFF)
  gMotors.begin();
  gRelays.begin();
  gBuzzer.begin();
  gBuzzer.playStartup(bootMs);
  gMq2.begin(bootMs);
  gDht.begin(bootMs);
  gTurbidity.begin(bootMs);
#if WATER_LEVEL_SENSORS_ENABLED
  if (Pins::WATER_POWER_PIN >= 0) {
    pinMode(static_cast<uint8_t>(Pins::WATER_POWER_PIN), OUTPUT);
    digitalWrite(static_cast<uint8_t>(Pins::WATER_POWER_PIN), LOW);
  }
  WaterLevelConfig wlCfg;
  wlCfg.lowerDryRaw = WATER_LOWER_DRY_RAW;
  wlCfg.lowerWetRaw = WATER_LOWER_WET_RAW;
  wlCfg.upperDryRaw = WATER_UPPER_DRY_RAW;
  wlCfg.upperWetRaw = WATER_UPPER_WET_RAW;
  gWaterLevel.reset(wlCfg);
  gWaterReading.enabled = true;
#endif

  // 4. Crash-loop safe mode check
  const bool safeMode = gSafety.beginBootCheck(0, gShared);

  // 5. OLED display (optional; keeps running if absent)
  gDisplay.detected = gOled.begin(gDisplay.driver);
  gDisplay.i2cAddress = gOled.address();
  gDisplay.driver = gOled.driver();
  if (gDisplay.detected) {
    gOled.showWelcomeScreen(millis(), 3500u);
  }

  // 6. Command processor (single serialized queue + priority E-STOP slot)
  HwCapabilities caps;
  caps.stage1Verified = HW_STAGE1_VERIFIED != 0;
  caps.stage3Verified = HW_STAGE3_VERIFIED != 0;
  caps.stage4Verified = HW_STAGE4_VERIFIED != 0;
  caps.stage5Verified = HW_STAGE5_VERIFIED != 0;
  caps.powerBudgetVerified = HW_POWER_BUDGET_VERIFIED != 0;
  gCmdProc.begin(devId, caps);
  gCmdProc.setDiagCallback([](bool chirpBuzzer, uint32_t tsMs) {
    runSelfDiagnostics(DiagSource::COMMAND, chirpBuzzer, tsMs);
  });

  // 7. Wi-Fi (STA + SoftAP policy) & LocalServer (port 80 + UDP 4210)
  gWifi.begin(gConfig, gSettings.connectionMode);

  LocalServerDeps deps;
  deps.cfg = &gConfig;
  deps.shared = &gShared;
  deps.cmdProc = &gCmdProc;
  deps.wifi = &gWifi;
  deps.motors = &gMotors;
  deps.relays = &gRelays;
  deps.buzzer = &gBuzzer;
  deps.oled = &gOled;
  deps.safety = &gSafety;
  deps.reported = &gReported;
  deps.settings = &gSettings;
  deps.display = &gDisplay;
  deps.gasAlarm = &gGasAlarm;
  deps.tempAlarm = &gTempAlarm;
  deps.onStateMutated = [](uint32_t tsMs) { publishSnapshotNow(tsMs); };
  deps.onCloudConfigChanged = []() { gCloud.resetSession(); };
  gLocal.begin(deps);

  // Print SoftAP default reminder once (never print PIN or Wi-Fi password)
  Serial.printf("[WIFI] SoftAP SSID: %s (change default SoftAP password & PIN!)\n",
                gWifi.apSsid());

  // 8. Initialize task watchdog covering loop() (core 1) and cloud task (core 0)
  esp_task_wdt_init(CLOUD_WDT_TIMEOUT_S, true);
  esp_task_wdt_add(nullptr);

  // 9. Publish initial snapshot and start CloudManager task on core 0
  publishSnapshotNow(bootMs);
  gCloud.begin(gConfig, gShared, gCmdProc, gWifi, gSafety.resetReasonStr(),
               safeMode);
}

void loop() {
  esp_task_wdt_reset();
  const uint32_t nowMs = millis();

  // Feed cloud activity into SafetyLogic failsafe monitor on core 1
  uint32_t cloudOkMs = 0;
  if (gShared.consumeCloudActivity(cloudOkMs)) {
    const uint32_t actNowMs = millis();
    // Clamp cross-core timestamp if Core 0 stamped slightly ahead of actNowMs.
    if (static_cast<int32_t>(actNowMs - cloudOkMs) < 0) {
      cloudOkMs = actNowMs;
    }
    gSafety.logic().markCloudActivity(cloudOkMs);
  }

  // Track uptime stability for crash-loop safe-mode window
  gSafety.tickBootStability(nowMs / 1000u);

  // Update sensors
  gMq2.update(nowMs, gSettings);
  gDht.update(nowMs, gSettings);
  gTurbidity.update(gRelays.pump().isOn(), nowMs);
#if WATER_LEVEL_SENSORS_ENABLED
  if (static_cast<uint32_t>(nowMs - gLastWaterSampleMs) >=
      WATER_SAMPLE_INTERVAL_MS) {
    gLastWaterSampleMs = nowMs;
    const WaterLevelDecision wl = sampleWaterLevelNow(millis());
    if (wl.stopNow && gRelays.pump().isOn()) {
      gRelays.pump().forceOff(millis());
      gReported.stage3On = false;
      gReported.revision++;
      gShared.markReportedDirty();
      Serial.printf("[WATER] Pump cutoff (lower=%u%% raw=%u upper=%u%% raw=%u)\n",
                    wl.lowerPct, gWaterReading.lowerRaw, wl.upperPct,
                    gWaterReading.upperRaw);
    }
  }
#endif

  // Automatic non-moving Self-Run Diagnostics ~4s after boot once sensors
  // and Wi-Fi have had a chance to settle (motors/pump never start).
  if (!gBootDiagDone && nowMs >= 4000u) {
    gBootDiagDone = true;
    runSelfDiagnostics(DiagSource::BOOT, false, nowMs);
  }

  gGasAlarm = gMq2.isAlarm();
  gTempAlarm = gDht.isAlarm();
  const bool gasFault = gMq2.isFault();
  const bool dhtFault = gDht.isFault();

  // Evaluate safety interlocks independently of network
  const uint64_t nowEpoch = gWifi.nowEpochMs();
  SafetyEvents sev =
      gSafety.evaluate(gGasAlarm, gTempAlarm, gasFault, dhtFault,
                       gMq2.reading().raw, gDht.reading().tempC, nowMs,
                       nowEpoch, gSettings, gShared);
  if (sev.triggerShutdownAll) {
    gCmdProc.cancelStagger();
    gMotors.stopAll(nowMs);
    gRelays.allOff(nowMs);
    gReported.stage1On = false;
    gReported.stage1RampPct = 0;
    gReported.stage3On = false;
    gReported.stage4On = false;
    gReported.stage4RampPct = 0;
    gReported.stage5On = false;
    gReported.revision++;
    gShared.markReportedDirty();
  } else if (sev.triggerShutdownMotors) {
    gCmdProc.cancelStagger();
    gMotors.stopAll(nowMs);
    gReported.stage1On = false;
    gReported.stage1RampPct = 0;
    gReported.stage4On = false;
    gReported.stage4RampPct = 0;
    gReported.revision++;
    gShared.markReportedDirty();
  }

  // Update staggered ALL_ON and process queued commands (cloud + priority E-STOP)
  gCmdProc.updateStagger(nowMs, gReported, gSettings, gMotors, gRelays, gShared);
  gCmdProc.processPending(gReported, gSettings, gDisplay, gMotors, gRelays,
                          gBuzzer, gOled, gSafety, gConfig, gWifi, gShared,
                          gGasAlarm, gTempAlarm);

  // Update motor soft-start ramps and max-run timeouts (use fresh millis() so
  // commands executed in processPending() cannot be ahead of update timestamp).
  gMotors.update(millis(), static_cast<uint32_t>(gSettings.motorMaxRunS));
  if (gMotors.stage1().consumeTimedOut()) {
    gReported.stage1On = false;
    gReported.stage1RampPct = 0;
    gReported.revision++;
    gSafety.raiseOrUpdateAlert(AlertType::MOTOR_TIMEOUT, AlertLevel::WARNING,
                               "Stage 1 motor reached motorMaxRunS timeout",
                               static_cast<float>(gSettings.motorMaxRunS),
                               nowEpoch, gShared);
    gShared.markReportedDirty();
  }
  if (gMotors.stage4().consumeTimedOut()) {
    gReported.stage4On = false;
    gReported.stage4RampPct = 0;
    gReported.revision++;
    gSafety.raiseOrUpdateAlert(AlertType::MOTOR_TIMEOUT, AlertLevel::WARNING,
                               "Stage 4 motor reached motorMaxRunS timeout",
                               static_cast<float>(gSettings.motorMaxRunS),
                               nowEpoch, gShared);
    gShared.markReportedDirty();
  }

  // Update non-blocking buzzer alarm priority
  BuzzerPattern bp = BuzzerPattern::NONE;
  if (gGasAlarm) bp = BuzzerPattern::GAS;
  else if (gSafety.logic().isEmergencyLatched() || gSafety.logic().isSafeMode()) {
    bp = BuzzerPattern::EMERGENCY;
  } else if (gTempAlarm) bp = BuzzerPattern::TEMP;
  else if (gasFault || dhtFault) bp = BuzzerPattern::FAULT;
  const uint32_t bzNowMs = millis();
  static bool prevBzSilenced = false;
  static BuzzerPattern prevBzTest = BuzzerPattern::NONE;
  gBuzzer.setPattern(bp, bzNowMs);
  gBuzzer.update(bzNowMs);
  const bool curBzSilenced = gBuzzer.isSilenced(bzNowMs);
  const BuzzerPattern curBzTest = gBuzzer.testPattern(bzNowMs);
  if (curBzSilenced != prevBzSilenced || curBzTest != prevBzTest) {
    prevBzSilenced = curBzSilenced;
    prevBzTest = curBzTest;
    gReported.buzzerSilenced = curBzSilenced;
    gReported.buzzerSilenceLeftS = gBuzzer.silenceLeftS(bzNowMs);
    gReported.buzzerTestPattern =
        curBzTest == BuzzerPattern::GAS
            ? BuzzerTestPattern::GAS
            : (curBzTest == BuzzerPattern::TEMP
                   ? BuzzerTestPattern::TEMP
                   : (curBzTest == BuzzerPattern::EMERGENCY
                          ? BuzzerTestPattern::EMERGENCY
                          : BuzzerTestPattern::NONE));
    gShared.markReportedDirty();
  }

  // Network & Local LAN server
  gWifi.update(nowMs, gSettings.connectionMode, gConfig.wifi());
  gLocal.update(nowMs);

  // Publish shared snapshot periodically or immediately whenever state mutated
  // so staged dirty flags never expose a stale pre-change snapshot to Core 0.
  if (gShared.hasStagedDirty() ||
      static_cast<uint32_t>(nowMs - gLastSnapshotMs) >= 250u) {
    const uint32_t pubMs = millis();
    gLastSnapshotMs = pubMs;
    publishSnapshotNow(pubMs);
  }
  static TelemetrySnapshot latestSnap;
  gShared.readInto(latestSnap);
  if (gOled.update(millis(), latestSnap, gDisplay)) {
    gConfig.saveDisplayConfig(gDisplay);
    gShared.markDisplayDirty();
  }

  pollSerialConsole();

  // Apply Cloud Admin Wi-Fi switch (already deleted from Firebase RTDB)
  {
    char newSsid[33] = "";
    char newPass[65] = "";
    bool wantReboot = true;
    if (gCloud.consumePendingWifi(newSsid, sizeof(newSsid), newPass,
                                  sizeof(newPass), wantReboot)) {
      if (gConfig.setWifi(newSsid, newPass)) {
        Serial.printf("[CLOUD] Saved new Wi-Fi SSID '%s' in NVS\n", newSsid);
        if (wantReboot) {
          const bool anyOn = gReported.stage1On || gReported.stage3On ||
                             gReported.stage4On || gReported.stage5On;
          if (!anyOn) {
            Serial.println("[CLOUD] Outputs OFF -> rebooting to connect...");
            Serial.flush();
            delay(150);
            ESP.restart();
          } else {
            Serial.println("[CLOUD] Reboot skipped (outputs ON); new Wi-Fi applies on next reboot");
          }
        }
      } else {
        Serial.println("[CLOUD] Failed to save incoming Wi-Fi SSID to NVS");
      }
    }
  }

  // Show brief OLED thank-you reaction when new exhibition feedback arrives
  {
    char fbName[28] = "";
    uint8_t fbRating = 5;
    if (gCloud.consumePendingFeedback(fbName, sizeof(fbName), fbRating)) {
      const uint32_t fbMs = millis();
      gOled.showFeedbackReaction(fbName, fbRating, fbMs, 8000u);
      gBuzzer.playThankYou(fbMs);
      Serial.printf("[OLED] Showing feedback popup: '%s' (%u/5) for 8s\n",
                    fbName, static_cast<unsigned>(fbRating));
    }
  }

  if (gShared.hasStagedDirty()) {
    const uint32_t pubMs = millis();
    gLastSnapshotMs = pubMs;
    publishSnapshotNow(pubMs);
  }

  // Brief yield (1 ms) keeps FreeRTOS idle task healthy without hurting safety paths.
  delay(1);
}
