#pragma once
#include <stdint.h>

// Optional local secrets (gitignored). Copy secrets.example.h -> secrets.h if desired.
#if defined(__has_include)
#if __has_include("secrets.h")
#include "secrets.h"
#endif
#endif

// ============================================================================
// Electrical Logic (configurable for bench/wiring changes)
// ============================================================================
// 5V active-LOW relay module:
// - Set to 0 when connected directly to GPIO18/19 (LOW = ON, HIGH = OFF) —
//   bench-verified active-LOW on 2026-12-24 ('r1h' turns relay OFF).
// - Set to 1 ONLY if driven via a BC547 NPN open-collector inverter.
// WARNING: Verify relay IN1/IN2 do not backfeed > 3.3 V into GPIO18/19.
#ifndef RELAY_GPIO_ACTIVE_HIGH
#define RELAY_GPIO_ACTIVE_HIGH 0
#endif

// 5V active-LOW buzzer module:
// - Set to 1 when driven via a BC547 NPN open-collector inverter
//   (1k base resistor, 10k base pulldown) -> GPIO23 HIGH turns buzzer ON.
//   Bench-confirmed BC547 NPN on 2026-12-24 (flat face toward you: C-B-E).
// - Set to 0 ONLY if driving a 3.3V-safe active-LOW buzzer directly from GPIO.
#ifndef BUZZER_GPIO_ACTIVE_HIGH
#define BUZZER_GPIO_ACTIVE_HIGH 1
#endif

// Derived logic levels
inline constexpr uint8_t kRelayOnLevel = RELAY_GPIO_ACTIVE_HIGH ? 1 : 0;
inline constexpr uint8_t kRelayOffLevel = RELAY_GPIO_ACTIVE_HIGH ? 0 : 1;
inline constexpr uint8_t kBuzzerOnLevel = BUZZER_GPIO_ACTIVE_HIGH ? 1 : 0;
inline constexpr uint8_t kBuzzerOffLevel = BUZZER_GPIO_ACTIVE_HIGH ? 0 : 1;

// ============================================================================
// Hardware Verification Gates
// ============================================================================
// Exhibition build unlocks Stages 1, 3, 4, 5 individually while keeping
// HW_POWER_BUDGET_VERIFIED = 0 until combined Motor A + Motor B current is
// measured on the actual 12V supply and L298N heatsink.
#ifndef HW_STAGE1_VERIFIED
#define HW_STAGE1_VERIFIED 1
#endif
#ifndef HW_STAGE3_VERIFIED
#define HW_STAGE3_VERIFIED 1
#endif
#ifndef HW_STAGE4_VERIFIED
#define HW_STAGE4_VERIFIED 1
#endif
#ifndef HW_STAGE5_VERIFIED
#define HW_STAGE5_VERIFIED 1
#endif
#ifndef HW_POWER_BUDGET_VERIFIED
#define HW_POWER_BUDGET_VERIFIED 0
#endif

// Turbidity source: 0 = software simulation, 1 = future real ADC sensor.
#ifndef TURBIDITY_SOURCE_SENSOR
#define TURBIDITY_SOURCE_SENSOR 0
#endif

// Stage 3 dual-tank water level sensors (Lower D34/GPIO34 + Upper VP/GPIO36 +
// shared anti-corrosion pulsed 3.3V on D32/GPIO32). Calibrate dry/wet raw via
// Serial 'water' command once probes are mounted in the tanks.
#ifndef WATER_LEVEL_SENSORS_ENABLED
#define WATER_LEVEL_SENSORS_ENABLED 1
#endif
#ifndef WATER_LOWER_DRY_RAW
#define WATER_LOWER_DRY_RAW 100u
#endif
#ifndef WATER_LOWER_WET_RAW
#define WATER_LOWER_WET_RAW 2600u
#endif
#ifndef WATER_UPPER_DRY_RAW
#define WATER_UPPER_DRY_RAW 100u
#endif
#ifndef WATER_UPPER_WET_RAW
#define WATER_UPPER_WET_RAW 2600u
#endif
#ifndef WATER_PULSE_SETTLE_MS
#define WATER_PULSE_SETTLE_MS 20u
#endif
#ifndef WATER_SAMPLE_INTERVAL_MS
#define WATER_SAMPLE_INTERVAL_MS 1000u
#endif

// ============================================================================
// Motor (L298N) & Relay Timing
// ============================================================================
#ifndef MOTOR_PWM_FREQ_HZ
#define MOTOR_PWM_FREQ_HZ 1500
#endif
#ifndef MOTOR_PWM_BITS
#define MOTOR_PWM_BITS 10
#endif
#ifndef MOTOR_RAMP_MS
#define MOTOR_RAMP_MS 2000u
#endif
#ifndef MOTOR_MIN_DUTY_PCT
#define MOTOR_MIN_DUTY_PCT 25
#endif
#ifndef MOTOR_MAX_DUTY_PCT
#define MOTOR_MAX_DUTY_PCT 100
#endif
#ifndef MOTOR_RESTART_COOLDOWN_MS
#define MOTOR_RESTART_COOLDOWN_MS 1000u
#endif
#ifndef RELAY_MIN_SWITCH_INTERVAL_MS
#define RELAY_MIN_SWITCH_INTERVAL_MS 1000u
#endif
#ifndef ALL_ON_STAGGER_MS
#define ALL_ON_STAGGER_MS 1500u
#endif
#ifndef DEFAULT_MOTOR_SPEED_PCT
#define DEFAULT_MOTOR_SPEED_PCT 70
#endif
#ifndef DEFAULT_MOTOR4_SPEED_PCT
#define DEFAULT_MOTOR4_SPEED_PCT 60
#endif

// ============================================================================
// Sensors (MQ-2, DHT11, Turbidity Simulator)
// ============================================================================
// 10k / 10k voltage divider scales 5V MQ-2 AO down to 2.5V max at GPIO35.
#ifndef MQ2_DIVIDER_RATIO
#define MQ2_DIVIDER_RATIO 2.0f
#endif
#ifndef MQ2_SAMPLE_INTERVAL_MS
#define MQ2_SAMPLE_INTERVAL_MS 250u
#endif
#ifndef MQ2_MOVING_AVG_WINDOW
#define MQ2_MOVING_AVG_WINDOW 8u
#endif
#ifndef MQ2_STUCK_LOW_RAW
#define MQ2_STUCK_LOW_RAW 5u
#endif
#ifndef MQ2_STUCK_HIGH_RAW
#define MQ2_STUCK_HIGH_RAW 4090u
#endif
#ifndef MQ2_FAULT_PERSIST_MS
#define MQ2_FAULT_PERSIST_MS 10000u
#endif

#ifndef DHT_READ_INTERVAL_MS
#define DHT_READ_INTERVAL_MS 2500u
#endif
#ifndef DHT_FAULT_CONSECUTIVE_NAN
#define DHT_FAULT_CONSECUTIVE_NAN 3u
#endif

#ifndef TURBIDITY_UPDATE_MS
#define TURBIDITY_UPDATE_MS 500u
#endif
#ifndef TURBIDITY_MIN_NTU
#define TURBIDITY_MIN_NTU 5.0f
#endif
#ifndef TURBIDITY_MAX_NTU
#define TURBIDITY_MAX_NTU 80.0f
#endif

// ============================================================================
// OLED & Networking
// ============================================================================
#ifndef OLED_REFRESH_MS
#define OLED_REFRESH_MS 300u   // <= 3.3 Hz (spec: <= 4 Hz)
#endif
#ifndef OLED_PAGE_ROTATE_MS
#define OLED_PAGE_ROTATE_MS 4000u
#endif

#ifndef UDP_DISCOVERY_PORT
#define UDP_DISCOVERY_PORT 4210u
#endif
#ifndef LOCAL_HTTP_PORT
#define LOCAL_HTTP_PORT 80u
#endif
#ifndef MAX_PAIRINGS
#define MAX_PAIRINGS 4u
#endif
#ifndef PAIR_CHALLENGE_TTL_S
#define PAIR_CHALLENGE_TTL_S 60u
#endif
#ifndef PAIR_MAX_FAILED_ATTEMPTS
#define PAIR_MAX_FAILED_ATTEMPTS 5u
#endif
#ifndef PAIR_LOCKOUT_S
#define PAIR_LOCKOUT_S 60u
#endif
#ifndef COUNTER_PERSIST_EVERY
#define COUNTER_PERSIST_EVERY 10u
#endif
#ifndef COUNTER_PERSIST_MS
#define COUNTER_PERSIST_MS 5000u
#endif

#ifndef COMMAND_QUEUE_LEN
#define COMMAND_QUEUE_LEN 16u
#endif
#ifndef DUPLICATE_RING_SIZE
#define DUPLICATE_RING_SIZE 64u
#endif
#ifndef TELEMETRY_HISTORY_SIZE
#define TELEMETRY_HISTORY_SIZE 120u
#endif
#ifndef ALERT_LOG_SIZE
#define ALERT_LOG_SIZE 50u
#endif
#ifndef ACK_KEEP_COUNT
#define ACK_KEEP_COUNT 20u
#endif

// Watchdogs & Safe Mode
#ifndef LOOP_WDT_TIMEOUT_S
#define LOOP_WDT_TIMEOUT_S 15u
#endif
#ifndef CLOUD_WDT_TIMEOUT_S
#define CLOUD_WDT_TIMEOUT_S 45u
#endif
#ifndef SAFE_MODE_RESET_THRESHOLD
#define SAFE_MODE_RESET_THRESHOLD 3u
#endif
#ifndef SAFE_MODE_WINDOW_S
#define SAFE_MODE_WINDOW_S 60u
#endif
#ifndef CLOUD_TASK_STACK_BYTES
#define CLOUD_TASK_STACK_BYTES 12288u
#endif
#ifndef CLOUD_TASK_CORE
#define CLOUD_TASK_CORE 0
#endif

// Provisioning defaults (when secrets.h is omitted and NVS is empty).
// SoftAP password is generated/printed on Serial once if empty; change it.
#ifndef DEFAULT_WIFI_SSID
#define DEFAULT_WIFI_SSID ""
#endif
#ifndef DEFAULT_WIFI_PASS
#define DEFAULT_WIFI_PASS ""
#endif
#ifndef DEFAULT_SOFTAP_PASS
#define DEFAULT_SOFTAP_PASS "W2W-Setup-2026"
#endif
#ifndef DEFAULT_DEVICE_PIN
#define DEFAULT_DEVICE_PIN "246810"
#endif
#ifndef DEFAULT_FB_API_KEY
#define DEFAULT_FB_API_KEY ""
#endif
#ifndef DEFAULT_FB_DB_URL
#define DEFAULT_FB_DB_URL ""
#endif
#ifndef DEFAULT_FB_EMAIL
#define DEFAULT_FB_EMAIL ""
#endif
#ifndef DEFAULT_FB_PASS
#define DEFAULT_FB_PASS ""
#endif

// NTP
#ifndef NTP_SERVER_1
#define NTP_SERVER_1 "pool.ntp.org"
#endif
#ifndef NTP_SERVER_2
#define NTP_SERVER_2 "time.google.com"
#endif
#ifndef NTP_VALID_EPOCH_S
#define NTP_VALID_EPOCH_S 1700000000LL  // Nov 2023+ sanity threshold
#endif
