#include "mq2_manager.h"

#include <Arduino.h>

#include "config.h"
#include "pins.h"

namespace w2w {

namespace {
uint16_t median5(uint16_t v[5]) {
  for (int i = 0; i < 5; ++i) {
    for (int j = i + 1; j < 5; ++j) {
      if (v[j] < v[i]) {
        uint16_t t = v[i];
        v[i] = v[j];
        v[j] = t;
      }
    }
  }
  return v[2];
}
}  // namespace

void Mq2Manager::begin(uint32_t nowMonoMs) {
  analogReadResolution(12);
  analogSetPinAttenuation(Pins::MQ2_AO, ADC_11db);

  GasConfig cfg;
  cfg.dividerRatio = MQ2_DIVIDER_RATIO;
  cfg.windowSize = MQ2_MOVING_AVG_WINDOW;
  cfg.stuckLowRaw = MQ2_STUCK_LOW_RAW;
  cfg.stuckHighRaw = MQ2_STUCK_HIGH_RAW;
  cfg.faultPersistMs = MQ2_FAULT_PERSIST_MS;
  logic_.reset(nowMonoMs, cfg);
  lastSampleMs_ = nowMonoMs - MQ2_SAMPLE_INTERVAL_MS;
}

void Mq2Manager::update(uint32_t nowMonoMs, const SystemSettings& settings) {
  if (static_cast<uint32_t>(nowMonoMs - lastSampleMs_) <
      MQ2_SAMPLE_INTERVAL_MS) {
    return;
  }
  lastSampleMs_ = nowMonoMs;

  uint16_t raws[5]{};
  uint32_t mvs[5]{};
  for (int i = 0; i < 5; ++i) {
    raws[i] = static_cast<uint16_t>(analogRead(Pins::MQ2_AO));
    mvs[i] = static_cast<uint32_t>(analogReadMilliVolts(Pins::MQ2_AO));
  }
  const uint16_t rawMed = median5(raws);
  uint32_t mvSum = 0;
  for (int i = 0; i < 5; ++i) mvSum += mvs[i];
  const uint32_t mvAvg = mvSum / 5u;

  logic_.ingest(rawMed, mvAvg, nowMonoMs, settings);
}

}  // namespace w2w
