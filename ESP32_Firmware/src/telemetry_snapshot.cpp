#include "telemetry_snapshot.h"

namespace w2w {

void SharedState::begin() {
  if (!mutex_) {
    mutex_ = xSemaphoreCreateMutex();
  }
}

void SharedState::publish(const TelemetrySnapshot& snap) {
  if (!mutex_) return;
  xSemaphoreTake(mutex_, portMAX_DELAY);
  snap_ = snap;
  snap_.net.cloudState = cloudState_;
  snap_.net.cloud = cloudOnline_;
  if (hasStagedDirty_) {
    if (stagedDirty_.reported) dirty_.reported = true;
    if (stagedDirty_.settings) dirty_.settings = true;
    if (stagedDirty_.display) dirty_.display = true;
    if (stagedDirty_.diag) dirty_.diag = true;
    if (stagedDirty_.emergency) dirty_.emergency = true;
    for (size_t i = 0; i < static_cast<size_t>(AlertType::COUNT); ++i) {
      if (stagedDirty_.alerts[i]) dirty_.alerts[i] = true;
    }
    stagedDirty_ = CloudDirtyFlags{};
    hasStagedDirty_ = false;
  }
  xSemaphoreGive(mutex_);
}

TelemetrySnapshot SharedState::read() const {
  TelemetrySnapshot copy;
  readInto(copy);
  return copy;
}

void SharedState::readInto(TelemetrySnapshot& out) const {
  if (!mutex_) return;
  xSemaphoreTake(mutex_, portMAX_DELAY);
  out = snap_;
  out.net.cloudState = cloudState_;
  out.net.cloud = cloudOnline_;
  xSemaphoreGive(mutex_);
}

void SharedState::setCloudState(CloudState st, bool online) {
  if (!mutex_) return;
  xSemaphoreTake(mutex_, portMAX_DELAY);
  cloudState_ = st;
  cloudOnline_ = online;
  snap_.net.cloudState = st;
  snap_.net.cloud = online;
  xSemaphoreGive(mutex_);
}

CloudState SharedState::cloudState() const {
  if (!mutex_) return CloudState::DISCONNECTED;
  xSemaphoreTake(mutex_, portMAX_DELAY);
  CloudState st = cloudState_;
  xSemaphoreGive(mutex_);
  return st;
}

bool SharedState::cloudOnline() const {
  if (!mutex_) return false;
  xSemaphoreTake(mutex_, portMAX_DELAY);
  bool on = cloudOnline_;
  xSemaphoreGive(mutex_);
  return on;
}

void SharedState::setBootServerEpochMs(uint64_t bootServerMs) {
  if (!mutex_) return;
  xSemaphoreTake(mutex_, portMAX_DELAY);
  if (bootServerEpochMs_ == 0 && bootServerMs > 0) {
    bootServerEpochMs_ = bootServerMs;
  }
  xSemaphoreGive(mutex_);
}

uint64_t SharedState::bootServerEpochMs() const {
  if (!mutex_) return 0;
  xSemaphoreTake(mutex_, portMAX_DELAY);
  uint64_t v = bootServerEpochMs_;
  xSemaphoreGive(mutex_);
  return v;
}

void SharedState::setLastCloudOkMonoMs(uint32_t monoMs) {
  if (!mutex_) return;
  xSemaphoreTake(mutex_, portMAX_DELAY);
  hasCloudActivity_ = true;
  lastCloudOkMonoMs_ = monoMs;
  xSemaphoreGive(mutex_);
}

bool SharedState::consumeCloudActivity(uint32_t& outMonoMs) {
  if (!mutex_) return false;
  xSemaphoreTake(mutex_, portMAX_DELAY);
  bool has = hasCloudActivity_;
  outMonoMs = lastCloudOkMonoMs_;
  hasCloudActivity_ = false;
  xSemaphoreGive(mutex_);
  return has;
}

void SharedState::markReportedDirty() {
  if (!mutex_) return;
  xSemaphoreTake(mutex_, portMAX_DELAY);
  stagedDirty_.reported = true;
  hasStagedDirty_ = true;
  xSemaphoreGive(mutex_);
}

void SharedState::markSettingsDirty() {
  if (!mutex_) return;
  xSemaphoreTake(mutex_, portMAX_DELAY);
  stagedDirty_.settings = true;
  hasStagedDirty_ = true;
  xSemaphoreGive(mutex_);
}

void SharedState::markDisplayDirty() {
  if (!mutex_) return;
  xSemaphoreTake(mutex_, portMAX_DELAY);
  stagedDirty_.display = true;
  hasStagedDirty_ = true;
  xSemaphoreGive(mutex_);
}

void SharedState::markDiagDirty() {
  if (!mutex_) return;
  xSemaphoreTake(mutex_, portMAX_DELAY);
  stagedDirty_.diag = true;
  hasStagedDirty_ = true;
  xSemaphoreGive(mutex_);
}

void SharedState::markEmergencyDirty() {
  if (!mutex_) return;
  xSemaphoreTake(mutex_, portMAX_DELAY);
  stagedDirty_.emergency = true;
  hasStagedDirty_ = true;
  xSemaphoreGive(mutex_);
}

void SharedState::markAlertDirty(AlertType type) {
  if (!mutex_) return;
  const size_t idx = static_cast<size_t>(type);
  if (idx >= static_cast<size_t>(AlertType::COUNT)) return;
  xSemaphoreTake(mutex_, portMAX_DELAY);
  stagedDirty_.alerts[idx] = true;
  hasStagedDirty_ = true;
  xSemaphoreGive(mutex_);
}

void SharedState::markAllCloudNodesDirty() {
  if (!mutex_) return;
  xSemaphoreTake(mutex_, portMAX_DELAY);
  dirty_.reported = true;
  dirty_.settings = true;
  dirty_.display = true;
  dirty_.diag = true;
  dirty_.emergency = true;
  for (size_t i = 0; i < static_cast<size_t>(AlertType::COUNT); ++i) {
    dirty_.alerts[i] = true;
  }
  xSemaphoreGive(mutex_);
}

bool SharedState::hasStagedDirty() const {
  if (!mutex_) return false;
  xSemaphoreTake(mutex_, portMAX_DELAY);
  const bool pending = hasStagedDirty_;
  xSemaphoreGive(mutex_);
  return pending;
}

void SharedState::requeueReportedDirty() {
  if (!mutex_) return;
  xSemaphoreTake(mutex_, portMAX_DELAY);
  dirty_.reported = true;
  xSemaphoreGive(mutex_);
}

void SharedState::requeueSettingsDirty() {
  if (!mutex_) return;
  xSemaphoreTake(mutex_, portMAX_DELAY);
  dirty_.settings = true;
  xSemaphoreGive(mutex_);
}

void SharedState::requeueDisplayDirty() {
  if (!mutex_) return;
  xSemaphoreTake(mutex_, portMAX_DELAY);
  dirty_.display = true;
  xSemaphoreGive(mutex_);
}

void SharedState::requeueDiagDirty() {
  if (!mutex_) return;
  xSemaphoreTake(mutex_, portMAX_DELAY);
  dirty_.diag = true;
  xSemaphoreGive(mutex_);
}

void SharedState::requeueEmergencyDirty() {
  if (!mutex_) return;
  xSemaphoreTake(mutex_, portMAX_DELAY);
  dirty_.emergency = true;
  xSemaphoreGive(mutex_);
}

void SharedState::requeueAlertDirty(AlertType type) {
  if (!mutex_) return;
  const size_t idx = static_cast<size_t>(type);
  if (idx >= static_cast<size_t>(AlertType::COUNT)) return;
  xSemaphoreTake(mutex_, portMAX_DELAY);
  dirty_.alerts[idx] = true;
  xSemaphoreGive(mutex_);
}

CloudDirtyFlags SharedState::consumeDirtyFlags() {
  CloudDirtyFlags copy;
  if (!mutex_) return copy;
  xSemaphoreTake(mutex_, portMAX_DELAY);
  copy = dirty_;
  dirty_ = CloudDirtyFlags{};
  xSemaphoreGive(mutex_);
  return copy;
}

void SharedState::pushAlertLogEvent(const AlertRecord& rec) {
  if (!mutex_) return;
  xSemaphoreTake(mutex_, portMAX_DELAY);
  AlertLogEvent ev;
  ev.record = rec;
  ev.slotIndex = nextAlertSlot_;
  nextAlertSlot_ = (nextAlertSlot_ + 1) % 50u;
  if (alertCount_ == kAlertQueueCap) {
    alertTail_ = (alertTail_ + 1) % kAlertQueueCap;
    --alertCount_;
  }
  alertLogQ_[alertHead_] = ev;
  alertHead_ = (alertHead_ + 1) % kAlertQueueCap;
  ++alertCount_;
  xSemaphoreGive(mutex_);
}

bool SharedState::popAlertLogEvent(AlertLogEvent& out) {
  if (!mutex_) return false;
  xSemaphoreTake(mutex_, portMAX_DELAY);
  if (alertCount_ == 0) {
    xSemaphoreGive(mutex_);
    return false;
  }
  out = alertLogQ_[alertTail_];
  alertTail_ = (alertTail_ + 1) % kAlertQueueCap;
  --alertCount_;
  xSemaphoreGive(mutex_);
  return true;
}

void SharedState::pushAckMirror(const CommandAck& ack) {
  if (!mutex_) return;
  xSemaphoreTake(mutex_, portMAX_DELAY);
  if (ackCount_ == kAckMirrorCap) {
    ackTail_ = (ackTail_ + 1) % kAckMirrorCap;
    --ackCount_;
  }
  ackQ_[ackHead_] = ack;
  ackHead_ = (ackHead_ + 1) % kAckMirrorCap;
  ++ackCount_;
  xSemaphoreGive(mutex_);
}

bool SharedState::popAckMirror(CommandAck& out) {
  if (!mutex_) return false;
  xSemaphoreTake(mutex_, portMAX_DELAY);
  if (ackCount_ == 0) {
    xSemaphoreGive(mutex_);
    return false;
  }
  out = ackQ_[ackTail_];
  ackTail_ = (ackTail_ + 1) % kAckMirrorCap;
  --ackCount_;
  xSemaphoreGive(mutex_);
  return true;
}

}  // namespace w2w
