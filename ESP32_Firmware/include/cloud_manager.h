#pragma once
#include <HTTPClient.h>
#include <WiFiClientSecure.h>
#include <atomic>
#include <freertos/FreeRTOS.h>
#include <freertos/task.h>
#include <stdint.h>

#include "command_processor.h"
#include "config_manager.h"
#include "telemetry_snapshot.h"
#include "wifi_manager.h"

namespace w2w {

class CloudManager {
 public:
  void begin(ConfigManager& cfg, SharedState& shared, CommandProcessor& cmdProc,
             WifiManager& wifi, const char* resetReason, bool safeMode);
  // Thread-safe: call from Core 1 after updating Firebase credentials at runtime.
  void resetSession();
  // Thread-safe: Core 1 consumes a pending Cloud Admin Wi-Fi update (already
  // deleted from Firebase RTDB) to save in NVS and safely reboot if outputs OFF.
  bool consumePendingWifi(char* outSsid, size_t ssidSize, char* outPass,
                          size_t passSize, bool& outReboot);
  // Thread-safe: Core 1 consumes a newly submitted exhibition feedback entry
  // to show a brief "Thank you <name>!" reaction with mood eyes on OLED.
  bool consumePendingFeedback(char* outName, size_t nameSize, uint8_t& outRating);

  CloudState state() const { return state_; }

 private:
  static void taskTrampoline(void* arg);
  void taskLoop();
  void applyPendingSessionReset();
  void setState(CloudState st);
  void resetTlsSocket();
  void recordNetSuccess();
  void recordNetFailure(const char* context);
  void handleHttpError(const char* method, const char* url, int code,
                       const String& resp, bool countAsNetFailure = true);

  bool ensureHttpsHost(const char* url);
  bool httpRequest(const char* method, const char* url, const char* contentType,
                   const char* body, int& outCode, String& outResp,
                   bool countAsNetFailure = true);
  bool signIn(const CloudCredentials& creds);
  bool refreshIdToken(const CloudCredentials& creds);
  bool bootstrapAfterAuth(const CloudCredentials& creds);
  bool pollCommands(const CloudCredentials& creds, uint8_t& outEnqueued);
  bool pollAdminWifiSecret(const CloudCredentials& creds);
  bool pollLatestFeedback(const CloudCredentials& creds);
  bool processAcks(const CloudCredentials& creds, uint8_t maxAcks,
                   uint8_t& outProcessed);
  bool pushUrgentDirtyNodes(const CloudCredentials& creds,
                            const TelemetrySnapshot& snap, bool& outDidWork);
  bool pushOneBackgroundDirtyNode(const CloudCredentials& creds,
                                  const TelemetrySnapshot& snap,
                                  bool& outDidWork);
  bool publishTelemetryLatest(const CloudCredentials& creds,
                              const TelemetrySnapshot& snap);
  bool publishTelemetryHistory(const CloudCredentials& creds,
                               const TelemetrySnapshot& snap);
  bool publishHeartbeat(const CloudCredentials& creds,
                        const TelemetrySnapshot& snap, bool calibrateBootTime);
  void recordAckId(const char* cmdId);
  bool pruneOneAck(const CloudCredentials& creds);
  bool isInFlight(const char* cmdId) const;
  void addInFlight(const char* cmdId);
  void removeInFlight(const char* cmdId);

  ConfigManager* cfg_ = nullptr;
  SharedState* shared_ = nullptr;
  CommandProcessor* cmdProc_ = nullptr;
  WifiManager* wifi_ = nullptr;
  const char* resetReason_ = "UNKNOWN";
  bool safeMode_ = false;
  TaskHandle_t task_ = nullptr;
  std::atomic<bool> sessionResetRequested_{false};

  WiFiClientSecure tls_;
  HTTPClient http_;
  char currentHost_[96] = "";
  bool tlsInitialized_ = false;
  uint32_t lastTlsOkMs_ = 0;

  // Diagnostics & link counters
  uint32_t reuseHitCount_ = 0;
  uint32_t tlsHandshakeCount_ = 0;
  uint32_t deadSocketRetries_ = 0;
  uint32_t lowHeapDeferrals_ = 0;
  uint32_t lastLowHeapLogMs_ = 0;
  uint32_t lastOkSummaryLogMs_ = 0;
  uint32_t lastReqMs_ = 0;

  CloudState state_ = CloudState::DISCONNECTED;
  String idToken_;
  String refreshToken_;
  uint32_t tokenObtainedMs_ = 0;
  uint32_t tokenExpiresMs_ = 0;
  uint32_t lastAuthRefreshMs_ = 0;
  bool tokenRefreshNeeded_ = false;
  bool bootstrapped_ = false;
  bool staleCommandsCleared_ = false;
  bool metaBootAtSynced_ = false;

  CloudRetryPolicy netRetry_;
  uint32_t nextNetAttemptMs_ = 0;
  uint32_t nextHeapAttemptMs_ = 0;
  uint32_t authBackoffMs_ = 5000u;
  uint32_t nextAuthAttemptMs_ = 0;
  uint32_t permDeniedPollUntilMs_ = 0;
  uint32_t permDeniedDirtyUntilMs_ = 0;
  uint32_t ntpWaitStartMs_ = 0;

  bool lastTransportFail_ = false;
  bool lastHeapDeferred_ = false;
  bool lastPermDenied_ = false;
  bool lastServerTransientFail_ = false;
  HttpAuthErrorKind lastAuthError_ = HttpAuthErrorKind::NONE;

  uint32_t lastPollMs_ = 0;
  uint32_t lastWifiSecretPollMs_ = 0;
  uint32_t lastFeedbackPollMs_ = 0;
  uint32_t lastTelemetryMs_ = 0;
  uint32_t lastHeartbeatMs_ = 0;
  uint32_t hbSeq_ = 0;
  uint32_t telemetryPublishSeq_ = 0;
  uint32_t historySlotSeq_ = 0;
  bool historyPending_ = false;
  uint32_t pendingHistoryPublishSeq_ = 0;

  // In-flight cloud command IDs (avoid re-enqueueing before delete)
  char inFlight_[24][32]{};
  uint8_t inFlightCount_ = 0;

  // Written ack IDs ring for pruning to ACK_KEEP_COUNT (20)
  char ackRing_[32][32]{};
  uint8_t ackRingHead_ = 0;
  uint8_t ackRingCount_ = 0;

  // Pending retry buffer for failed ACK uploads (prevents silent ack loss)
  struct PendingAckRetry {
    bool used = false;
    uint8_t attempts = 0;
    CommandAck ack;
  };
  PendingAckRetry retryAcks_[6]{};

  // Single-slot retry buffer so failed /alerts/log PUTs are not dropped.
  bool hasPendingAlertLog_ = false;
  uint8_t pendingAlertLogAttempts_ = 0;
  AlertLogEvent pendingAlertLog_{};

  // Single-slot SPSC handoff for Cloud Admin Wi-Fi switch (Core 0 -> Core 1).
  std::atomic<bool> pendingWifiReady_{false};
  char pendingWifiSsid_[33] = "";
  char pendingWifiPass_[65] = "";
  bool pendingWifiReboot_ = true;

  // Live exhibition feedback reaction state (persists across Wi-Fi reconnects).
  bool feedbackSeeded_ = false;
  char lastFeedbackKey_[32] = "";
  std::atomic<bool> pendingFbReady_{false};
  char pendingFbName_[28] = "";
  uint8_t pendingFbRating_ = 5;
};

}  // namespace w2w
