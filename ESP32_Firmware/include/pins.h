#pragma once
#include <stdint.h>

// ============================================================================
// pins.h - The ONLY file where ESP32 GPIO numbers are defined.
//
// Active default profile: OWNER_2026_12 (owner-confirmed map; wiring not yet
// physically verified).
// Alternative profile: pass -DPIN_PROFILE_SPEC_PROVISIONAL to select it.
//
// Hardware constraints enforced by static_assert below:
// - Never use SPI flash pins GPIO 6..11.
// - Input-only GPIOs 34..39 may ONLY be used for analog inputs (MQ-2).
// - Avoid strapping pins GPIO 0, 2, 12, 15 to prevent boot failures.
// - Note: GPIO 14 emits a brief PWM signal during ROM boot; L298N IN3 (owner
//   profile) / Buzzer (spec profile) is latched OFF at the start of setup().
// - MQ-2 uses ADC1 only (GPIO 32..39), because ADC2 is unusable with Wi-Fi.
// - Future turbidity sensor placeholder: assign an unused ADC1 pin (e.g.
//   GPIO 32 on OWNER_2026_12 or GPIO 35 on SPEC_PROVISIONAL) when
//   TURBIDITY_SOURCE_SENSOR is enabled.
// ============================================================================

namespace Pins {

#if defined(PIN_PROFILE_SPEC_PROVISIONAL) && PIN_PROFILE_SPEC_PROVISIONAL
inline constexpr const char* kPinProfileName = "SPEC_PROVISIONAL";

// L298N dual H-bridge (Stage 1 = Motor A, Stage 4 = Motor B)
inline constexpr uint8_t L298N_ENA = 25;   // Motor A PWM enable
inline constexpr uint8_t L298N_IN1 = 26;   // Motor A direction
inline constexpr uint8_t L298N_IN2 = 27;   // Motor A direction
inline constexpr uint8_t L298N_ENB = 32;   // Motor B PWM enable
inline constexpr uint8_t L298N_IN3 = 33;   // Motor B direction
inline constexpr uint8_t L298N_IN4 = 23;   // Motor B direction

// 2-channel 5V relay module (active-LOW direct, or via BC547 NPN inverter)
inline constexpr uint8_t RELAY_IN1 = 18;   // Channel 1: Stage 3 water pump
inline constexpr uint8_t RELAY_IN2 = 19;   // Channel 2: Stage 5 heat-sim LED

// Sensors
inline constexpr uint8_t MQ2_AO = 34;      // ADC1_CH6 (input-only) via voltage divider
inline constexpr uint8_t DHT11_DATA = 13;  // DHT11 single-wire data

// Indicators & Display
inline constexpr uint8_t BUZZER = 14;      // Note: emits brief PWM at ROM boot
inline constexpr uint8_t OLED_SDA = 21;    // HW I2C SDA
inline constexpr uint8_t OLED_SCL = 22;    // HW I2C SCL
#else
inline constexpr const char* kPinProfileName = "OWNER_2026_12";

// L298N dual H-bridge (Stage 1 = Motor A, Stage 4 = Motor B)
inline constexpr uint8_t L298N_ENA = 25;   // Motor A PWM enable
inline constexpr uint8_t L298N_IN1 = 26;   // Motor A direction
inline constexpr uint8_t L298N_IN2 = 27;   // Motor A direction
inline constexpr uint8_t L298N_IN3 = 14;   // Motor B direction (emits brief PWM at ROM boot)
inline constexpr uint8_t L298N_IN4 = 13;   // Motor B direction
inline constexpr uint8_t L298N_ENB = 33;   // Motor B PWM enable

// 2-channel 5V relay module (active-LOW direct, or via BC547 NPN inverter)
inline constexpr uint8_t RELAY_IN1 = 18;   // Channel 1: Stage 3 water pump
inline constexpr uint8_t RELAY_IN2 = 19;   // Channel 2: Stage 5 heat-sim LED

// Sensors
inline constexpr uint8_t MQ2_AO = 35;      // ADC1_CH7 (input-only) via 10k/10k divider
inline constexpr uint8_t DHT11_DATA = 4;   // DHT11 single-wire data

// Indicators & Display
inline constexpr uint8_t BUZZER = 23;      // Buzzer driver (via BC547 NPN C-B-E stage)
inline constexpr uint8_t OLED_SDA = 21;    // HW I2C SDA
inline constexpr uint8_t OLED_SCL = 22;    // HW I2C SCL
#endif

// Unassigned placeholder for future real turbidity sensor (see config.h)
inline constexpr int8_t TURBIDITY_ADC_PIN = -1;

// Stage 3 dual-tank water level sensor pins (enabled via WATER_LEVEL_SENSORS_ENABLED in config.h).
#if defined(PIN_PROFILE_SPEC_PROVISIONAL) && PIN_PROFILE_SPEC_PROVISIONAL
inline constexpr uint8_t WATER_LOWER_ADC_PIN = 36;  // ADC1_CH0 (input-only)
inline constexpr uint8_t WATER_UPPER_ADC_PIN = 39;  // ADC1_CH3 (input-only)
inline constexpr int8_t WATER_POWER_PIN = -1;       // Use 3.3V or assign free output pin
#else
inline constexpr uint8_t WATER_LOWER_ADC_PIN = 34;  // ADC1_CH6 (input-only, Lower dry-run)
inline constexpr uint8_t WATER_UPPER_ADC_PIN = 36;  // ADC1_CH0 (input-only, Upper overflow)
inline constexpr int8_t WATER_POWER_PIN = 32;       // Pulsed 3.3V (~20ms) anti-corrosion power
#endif

// Compile-time validation helpers
constexpr bool isFlashPin(uint8_t p) { return p >= 6 && p <= 11; }
constexpr bool isInputOnly(uint8_t p) { return p >= 34 && p <= 39; }
constexpr bool isAdc1Pin(uint8_t p) { return p >= 32 && p <= 39; }
constexpr bool isAvoidedStrappingPin(uint8_t p) {
  return p == 0 || p == 2 || p == 12 || p == 15;
}
constexpr bool isValidOutputPin(uint8_t p) {
  return p <= 33 && !isFlashPin(p) && !isAvoidedStrappingPin(p);
}

constexpr bool allDistinct() {
  constexpr uint8_t list[] = {
      L298N_ENA, L298N_IN1, L298N_IN2, L298N_IN3, L298N_IN4, L298N_ENB,
      RELAY_IN1, RELAY_IN2, MQ2_AO,    DHT11_DATA, BUZZER,   OLED_SDA,
      OLED_SCL};
  for (uint8_t i = 0; i < sizeof(list); ++i) {
    for (uint8_t j = i + 1; j < sizeof(list); ++j) {
      if (list[i] == list[j]) return false;
    }
  }
  return true;
}

static_assert(allDistinct(), "GPIO pin assignment conflict detected in pins.h");
static_assert(isValidOutputPin(L298N_ENA), "L298N_ENA invalid output pin");
static_assert(isValidOutputPin(L298N_IN1), "L298N_IN1 invalid output pin");
static_assert(isValidOutputPin(L298N_IN2), "L298N_IN2 invalid output pin");
static_assert(isValidOutputPin(L298N_IN3), "L298N_IN3 invalid output pin");
static_assert(isValidOutputPin(L298N_IN4), "L298N_IN4 invalid output pin");
static_assert(isValidOutputPin(L298N_ENB), "L298N_ENB invalid output pin");
static_assert(isValidOutputPin(RELAY_IN1), "RELAY_IN1 invalid output pin");
static_assert(isValidOutputPin(RELAY_IN2), "RELAY_IN2 invalid output pin");
static_assert(isValidOutputPin(DHT11_DATA), "DHT11_DATA invalid bidirectional pin");
static_assert(isValidOutputPin(BUZZER), "BUZZER invalid output pin");
static_assert(isValidOutputPin(OLED_SDA), "OLED_SDA invalid I2C pin");
static_assert(isValidOutputPin(OLED_SCL), "OLED_SCL invalid I2C pin");
static_assert(isAdc1Pin(MQ2_AO) && !isFlashPin(MQ2_AO),
              "MQ2_AO must be an ADC1 pin (ADC2 unusable with Wi-Fi)");
static_assert(isAdc1Pin(WATER_LOWER_ADC_PIN) && !isFlashPin(WATER_LOWER_ADC_PIN),
              "WATER_LOWER_ADC_PIN must be an ADC1 pin");
static_assert(isAdc1Pin(WATER_UPPER_ADC_PIN) && !isFlashPin(WATER_UPPER_ADC_PIN),
              "WATER_UPPER_ADC_PIN must be an ADC1 pin");
static_assert(WATER_LOWER_ADC_PIN != WATER_UPPER_ADC_PIN &&
                  WATER_LOWER_ADC_PIN != MQ2_AO &&
                  WATER_UPPER_ADC_PIN != MQ2_AO,
              "Water level ADC pins must be distinct from MQ2_AO");
static_assert(WATER_POWER_PIN < 0 ||
                  isValidOutputPin(static_cast<uint8_t>(WATER_POWER_PIN)),
              "WATER_POWER_PIN invalid output pin");

}  // namespace Pins
