#include "dht_manager.h"

#include <Arduino.h>

#include "config.h"
#include "pins.h"

namespace w2w {

DhtManager::DhtManager() : dht_(Pins::DHT11_DATA, DHT11) {}

void DhtManager::begin(uint32_t nowMonoMs) {
  dht_.begin();
  logic_.reset(nowMonoMs);
  lastReadMs_ = nowMonoMs - DHT_READ_INTERVAL_MS;
}

void DhtManager::update(uint32_t nowMonoMs, const SystemSettings& settings) {
  if (static_cast<uint32_t>(nowMonoMs - lastReadMs_) < DHT_READ_INTERVAL_MS) {
    logic_.updateAge(nowMonoMs);
    return;
  }
  lastReadMs_ = nowMonoMs;

  const float hum = dht_.readHumidity();
  const float temp = dht_.readTemperature();
  const bool ok = !isnan(hum) && !isnan(temp);
  logic_.ingest(ok, temp, hum, nowMonoMs, settings, DHT_FAULT_CONSECUTIVE_NAN);
}

}  // namespace w2w
