#pragma once
// Thread-safe mutex-protected shared state between core-1 control loop
// and core-0 CloudManager task.

#include <freertos/FreeRTOS.h>
#include <freertos/semphr.h>
#include <stdint.h>

#include "types.h"

namespace w2w {

struct CloudDirtyFlags {
  bool reported = false;
  bool settings = false;
  bool display = false;
  bool diag = false;
  bool emergency = false;
  bool alerts[static_cast<size_t>(AlertType::COUNT)]{};
  uint32_t alertLogCount = 0;
};

struct AlertLogEvent {
  AlertRecord record;
  uint32_t slotIndex = 0;  // 0..49 -> "a00".."a49"
};

class SharedState {
 public:
  void begin();

  void publish(const TelemetrySnapshot& snap);
  TelemetrySnapshot read() const;
  void readInto(TelemetrySnapshot& out) const;

  void setCloudState(CloudState st, bool online);
  CloudState cloudState() const;
  bool cloudOnline() const;

  void setBootServerEpochMs(uint64_t bootServerMs);
  uint64_t bootServerEpochMs() const;

  void setLastCloudOkMonoMs(uint32_t monoMs);
  bool consumeCloudActivity(uint32_t& outMonoMs);

  void markReportedDirty();
  void markSettingsDirty();
  void markDisplayDirty();
  void markDiagDirty();
  void markEmergencyDirty();
  void markAlertDirty(AlertType type);
  void markAllCloudNodesDirty();
  bool hasStagedDirty() const;
  // Core-0 retry helpers: re-queue already-committed dirty flags directly.
  void requeueReportedDirty();
  void requeueSettingsDirty();
  void requeueDisplayDirty();
  void requeueDiagDirty();
  void requeueEmergencyDirty();
  void requeueAlertDirty(AlertType type);
  CloudDirtyFlags consumeDirtyFlags();

  void pushAlertLogEvent(const AlertRecord& rec);
  bool popAlertLogEvent(AlertLogEvent& out);

  void pushAckMirror(const CommandAck& ack);
  bool popAckMirror(CommandAck& out);

 private:
  mutable SemaphoreHandle_t mutex_ = nullptr;
  TelemetrySnapshot snap_;
  CloudState cloudState_ = CloudState::DISCONNECTED;
  bool cloudOnline_ = false;
  uint64_t bootServerEpochMs_ = 0;
  bool hasCloudActivity_ = false;
  uint32_t lastCloudOkMonoMs_ = 0;
  CloudDirtyFlags dirty_;
  CloudDirtyFlags stagedDirty_;
  bool hasStagedDirty_ = false;

  static constexpr size_t kAlertQueueCap = 24;
  AlertLogEvent alertLogQ_[kAlertQueueCap]{};
  size_t alertHead_ = 0;
  size_t alertTail_ = 0;
  size_t alertCount_ = 0;
  uint32_t nextAlertSlot_ = 0;

  static constexpr size_t kAckMirrorCap = 12;
  CommandAck ackQ_[kAckMirrorCap]{};
  size_t ackHead_ = 0;
  size_t ackTail_ = 0;
  size_t ackCount_ = 0;
};

}  // namespace w2w
