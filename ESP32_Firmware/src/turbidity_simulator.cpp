#include "turbidity_simulator.h"

#include <Arduino.h>

#include "config.h"
#include "pins.h"

namespace w2w {

void TurbiditySimulator::begin(uint32_t nowMonoMs) {
#if TURBIDITY_SOURCE_SENSOR
  static_assert(Pins::TURBIDITY_ADC_PIN >= 0,
                "Assign Pins::TURBIDITY_ADC_PIN before enabling TURBIDITY_SOURCE_SENSOR");
  analogSetPinAttenuation(Pins::TURBIDITY_ADC_PIN, ADC_11db);
  reading_ = TurbidityReading{};
  reading_.simulated = false;
  copyStr(reading_.source, sizeof(reading_.source), "SENSOR");
#else
  core_.reset(nowMonoMs, TURBIDITY_MIN_NTU, TURBIDITY_MAX_NTU);
  reading_ = core_.reading();
#endif
}

void TurbiditySimulator::update(bool pumpOn, uint32_t nowMonoMs) {
#if TURBIDITY_SOURCE_SENSOR
  (void)pumpOn;
  (void)nowMonoMs;
  const uint32_t mv = analogReadMilliVolts(Pins::TURBIDITY_ADC_PIN);
  // Placeholder linear mapping for future sensor calibration.
  float ntu = (3300.0f - static_cast<float>(mv)) * 0.03f;
  if (ntu < 0.0f) ntu = 0.0f;
  reading_.ntu = ntu;
  reading_.simulated = false;
  copyStr(reading_.source, sizeof(reading_.source), "SENSOR");
#else
  core_.update(pumpOn, nowMonoMs, TURBIDITY_UPDATE_MS);
  reading_ = core_.reading();
#endif
}

}  // namespace w2w
