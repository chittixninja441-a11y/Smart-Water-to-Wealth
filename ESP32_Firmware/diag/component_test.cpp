// Smart Waste-to-Wealth v4.0 — Standalone Component Diagnostic Firmware
// Developer: Code with Akki | LCIT College of Commerce & Science, Dept. of Chemistry
//
// Safe bench utility to test individual hardware components over Serial (115200)
// without Wi-Fi, Firebase, or credentials. Uses OWNER_2026_12 pins from pins.h.
//
// Safety:
// - Every output starts at its configured OFF level in setup().
// - Motors run at 40% PWM for at most 3 s and auto-stop; Stage 1 & Stage 4
//   cannot run simultaneously (HW_POWER_BUDGET_VERIFIED=0).
// - Type 'h' or 'help' in Serial Monitor for commands.

#include <Arduino.h>
#include <DHT.h>
#include <U8g2lib.h>
#include <Wire.h>
#include <math.h>
#include <string.h>

#include "config.h"
#include "pins.h"

namespace {

constexpr uint8_t kMotorPwmChA = 0;
constexpr uint8_t kMotorPwmChB = 1;
constexpr uint32_t kMotorAutoOffMs = 3000u;
constexpr uint32_t kMotorDuty40 = ((1u << MOTOR_PWM_BITS) * 40u) / 100u;

DHT gDht(Pins::DHT11_DATA, DHT11);
U8G2_SH1106_128X64_NONAME_F_HW_I2C gOled(U8G2_R0, U8X8_PIN_NONE);
bool gOledReady = false;
uint8_t gOledAddr = 0;

bool gMotorAOn = false;
bool gMotorBOn = false;
uint32_t gMotorAOffAt = 0;
uint32_t gMotorBOffAt = 0;

char gBuf[64]{};
size_t gLen = 0;

void allOff() {
  ledcWrite(kMotorPwmChA, 0);
  ledcWrite(kMotorPwmChB, 0);
  digitalWrite(Pins::L298N_IN1, LOW);
  digitalWrite(Pins::L298N_IN2, LOW);
  digitalWrite(Pins::L298N_IN3, LOW);
  digitalWrite(Pins::L298N_IN4, LOW);
  gMotorAOn = false;
  gMotorBOn = false;
  digitalWrite(Pins::RELAY_IN1, kRelayOffLevel);
  digitalWrite(Pins::RELAY_IN2, kRelayOffLevel);
  digitalWrite(Pins::BUZZER, kBuzzerOffLevel);
}

void printHelp() {
  Serial.println("\n--- W2W v4.0 COMPONENT DIAGNOSTIC (NO WIFI/CLOUD) ---");
  Serial.printf("Pin profile: %s\n", Pins::kPinProfileName);
  Serial.println("Commands (115200 baud, send with newline):");
  Serial.println("  s / status : Read MQ-2 ADC/voltage, DHT11, and OLED I2C status");
  Serial.println("  b0         : Pulse BUZZER (GPIO23) LOW for 1s (active-LOW test)");
  Serial.println("  b1         : Pulse BUZZER (GPIO23) HIGH for 1s (active-HIGH test)");
  Serial.println("  b0hold     : Hold BUZZER LOW (until 'off')");
  Serial.println("  b1hold     : Hold BUZZER HIGH (until 'off')");
  Serial.println("  r1l / r1h  : Drive RELAY CH1 (GPIO18) LOW / HIGH");
  Serial.println("  r2l / r2h  : Drive RELAY CH2 (GPIO19) LOW / HIGH");
  Serial.println("  m1 / m1off : Test Motor A (ENA=25,IN1=26,IN2=27) 40% PWM for 3s");
  Serial.println("  m4 / m4off : Test Motor B (ENB=33,IN3=14,IN4=13) 40% PWM for 3s");
  Serial.println("  o          : Scan I2C (SDA=21,SCL=22) and draw test pattern on OLED");
  Serial.println("  off        : Force ALL outputs to idle OFF immediately");
  Serial.println("  h / help   : Show this command list\n");
}

void scanOled() {
  uint8_t found = 0;
  Serial.printf("[I2C] Scanning SDA=GPIO%u SCL=GPIO%u...\n", Pins::OLED_SDA,
                Pins::OLED_SCL);
  for (uint8_t addr = 0x08; addr < 0x78; ++addr) {
    Wire.beginTransmission(addr);
    if (Wire.endTransmission() == 0) {
      Serial.printf("[I2C] Found device at 0x%02X\n", addr);
      if (addr == 0x3C || addr == 0x3D) {
        found = addr;
      }
    }
  }
  if (found == 0) {
    gOledReady = false;
    gOledAddr = 0;
    Serial.println("[OLED] No display detected at 0x3C or 0x3D");
    return;
  }
  gOledAddr = found;
  gOled.setI2CAddress(static_cast<uint8_t>(found << 1));
  gOledReady = gOled.begin();
  if (gOledReady) {
    gOled.clearBuffer();
    gOled.setFont(u8g2_font_6x10_tf);
    gOled.drawStr(0, 14, "W2W v4.0 DIAG MODE");
    gOled.drawStr(0, 30, "Code with Akki");
    char buf[32];
    snprintf(buf, sizeof(buf), "OLED OK @ 0x%02X", found);
    gOled.drawStr(0, 46, buf);
    gOled.sendBuffer();
    Serial.printf("[OLED] Test screen drawn at 0x%02X\n", found);
  }
}

void printStatus() {
  uint32_t sumRaw = 0;
  uint32_t sumMv = 0;
  for (int i = 0; i < 8; ++i) {
    sumRaw += static_cast<uint32_t>(analogRead(Pins::MQ2_AO));
    sumMv += analogReadMilliVolts(Pins::MQ2_AO);
    delay(5);
  }
  const uint32_t rawAvg = sumRaw / 8u;
  const float pinV = static_cast<float>(sumMv / 8u) / 1000.0f;
  const float estSensorV = pinV * MQ2_DIVIDER_RATIO;

  const float tempC = gDht.readTemperature();
  const float hum = gDht.readHumidity();

  Serial.println("--- DIAGNOSTIC STATUS ---");
  Serial.printf("MQ-2 (GPIO%u): raw=%lu | GPIO_V=%.2f V | est_AO=%.2f V %s\n",
                Pins::MQ2_AO, static_cast<unsigned long>(rawAvg),
                static_cast<double>(pinV), static_cast<double>(estSensorV),
                rawAvg <= MQ2_STUCK_LOW_RAW
                    ? "[FAULT: STUCK LOW — check 5V/GND/AO]"
                    : (rawAvg >= MQ2_STUCK_HIGH_RAW ? "[FAULT: STUCK HIGH]"
                                                    : "[OK]"));
  if (isnan(tempC) || isnan(hum)) {
    Serial.printf("DHT11 (GPIO%u): NaN [FAULT — check 3V3/GND/DATA/10k pull-up]\n",
                  Pins::DHT11_DATA);
  } else {
    Serial.printf("DHT11 (GPIO%u): %.1f C | %.1f %% [OK]\n", Pins::DHT11_DATA,
                  static_cast<double>(tempC), static_cast<double>(hum));
  }
  Serial.printf("OLED: %s (0x%02X)\n", gOledReady ? "OK" : "NOT FOUND",
                gOledAddr);
  Serial.printf("Pins: BUZZER(G%u)=%d | R1(G%u)=%d | R2(G%u)=%d | M1=%s | M4=%s\n",
                Pins::BUZZER, digitalRead(Pins::BUZZER), Pins::RELAY_IN1,
                digitalRead(Pins::RELAY_IN1), Pins::RELAY_IN2,
                digitalRead(Pins::RELAY_IN2), gMotorAOn ? "ON" : "OFF",
                gMotorBOn ? "ON" : "OFF");
}

void pulseBuzzer(int level) {
  Serial.printf("[BUZZER] GPIO%u -> %s for 1000 ms...\n", Pins::BUZZER,
                level == LOW ? "LOW" : "HIGH");
  digitalWrite(Pins::BUZZER, level);
  delay(1000);
  digitalWrite(Pins::BUZZER, level == LOW ? HIGH : LOW);
  Serial.printf("[BUZZER] Done. Restored GPIO%u -> %s\n", Pins::BUZZER,
                level == LOW ? "HIGH" : "LOW");
}

void handleCmd(const char* cmd) {
  if (!cmd[0]) return;
  if (strcmp(cmd, "h") == 0 || strcmp(cmd, "help") == 0) {
    printHelp();
  } else if (strcmp(cmd, "s") == 0 || strcmp(cmd, "status") == 0) {
    printStatus();
  } else if (strcmp(cmd, "off") == 0) {
    allOff();
    Serial.println("[SAFE] ALL outputs forced to idle OFF");
  } else if (strcmp(cmd, "b0") == 0) {
    pulseBuzzer(LOW);
  } else if (strcmp(cmd, "b1") == 0) {
    pulseBuzzer(HIGH);
  } else if (strcmp(cmd, "b0hold") == 0) {
    digitalWrite(Pins::BUZZER, LOW);
    Serial.printf("[BUZZER] GPIO%u HELD LOW (send 'off' to release)\n",
                  Pins::BUZZER);
  } else if (strcmp(cmd, "b1hold") == 0) {
    digitalWrite(Pins::BUZZER, HIGH);
    Serial.printf("[BUZZER] GPIO%u HELD HIGH (send 'off' to release)\n",
                  Pins::BUZZER);
  } else if (strcmp(cmd, "r1l") == 0) {
    digitalWrite(Pins::RELAY_IN1, LOW);
    Serial.printf("[RELAY1] GPIO%u -> LOW\n", Pins::RELAY_IN1);
  } else if (strcmp(cmd, "r1h") == 0) {
    digitalWrite(Pins::RELAY_IN1, HIGH);
    Serial.printf("[RELAY1] GPIO%u -> HIGH\n", Pins::RELAY_IN1);
  } else if (strcmp(cmd, "r2l") == 0) {
    digitalWrite(Pins::RELAY_IN2, LOW);
    Serial.printf("[RELAY2] GPIO%u -> LOW\n", Pins::RELAY_IN2);
  } else if (strcmp(cmd, "r2h") == 0) {
    digitalWrite(Pins::RELAY_IN2, HIGH);
    Serial.printf("[RELAY2] GPIO%u -> HIGH\n", Pins::RELAY_IN2);
  } else if (strcmp(cmd, "m1") == 0) {
    if (gMotorBOn) {
      Serial.println("[MOTOR] Blocked: Motor B is running (power budget unverified)");
      return;
    }
    digitalWrite(Pins::L298N_IN1, HIGH);
    digitalWrite(Pins::L298N_IN2, LOW);
    ledcWrite(kMotorPwmChA, kMotorDuty40);
    gMotorAOn = true;
    gMotorAOffAt = millis() + kMotorAutoOffMs;
    Serial.println("[MOTOR A] Running 40% PWM (auto-stops in 3s)");
  } else if (strcmp(cmd, "m1off") == 0) {
    ledcWrite(kMotorPwmChA, 0);
    digitalWrite(Pins::L298N_IN1, LOW);
    digitalWrite(Pins::L298N_IN2, LOW);
    gMotorAOn = false;
    Serial.println("[MOTOR A] OFF");
  } else if (strcmp(cmd, "m4") == 0) {
    if (gMotorAOn) {
      Serial.println("[MOTOR] Blocked: Motor A is running (power budget unverified)");
      return;
    }
    digitalWrite(Pins::L298N_IN3, HIGH);
    digitalWrite(Pins::L298N_IN4, LOW);
    ledcWrite(kMotorPwmChB, kMotorDuty40);
    gMotorBOn = true;
    gMotorBOffAt = millis() + kMotorAutoOffMs;
    Serial.println("[MOTOR B] Running 40% PWM (auto-stops in 3s)");
  } else if (strcmp(cmd, "m4off") == 0) {
    ledcWrite(kMotorPwmChB, 0);
    digitalWrite(Pins::L298N_IN3, LOW);
    digitalWrite(Pins::L298N_IN4, LOW);
    gMotorBOn = false;
    Serial.println("[MOTOR B] OFF");
  } else if (strcmp(cmd, "o") == 0) {
    scanOled();
  } else {
    Serial.printf("[DIAG] Unknown '%s'. Send 'h' for help.\n", cmd);
  }
}

}  // namespace

void setup() {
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

  ledcSetup(kMotorPwmChA, MOTOR_PWM_FREQ_HZ, MOTOR_PWM_BITS);
  ledcAttachPin(Pins::L298N_ENA, kMotorPwmChA);
  ledcWrite(kMotorPwmChA, 0);
  ledcSetup(kMotorPwmChB, MOTOR_PWM_FREQ_HZ, MOTOR_PWM_BITS);
  ledcAttachPin(Pins::L298N_ENB, kMotorPwmChB);
  ledcWrite(kMotorPwmChB, 0);

  Serial.begin(115200);
  delay(200);

  analogReadResolution(12);
  analogSetPinAttenuation(Pins::MQ2_AO, ADC_11db);
  gDht.begin();
  Wire.begin(Pins::OLED_SDA, Pins::OLED_SCL);
  Wire.setClock(400000);

  printHelp();
  scanOled();
  printStatus();
}

void loop() {
  const uint32_t nowMs = millis();
  if (gMotorAOn && static_cast<int32_t>(nowMs - gMotorAOffAt) >= 0) {
    ledcWrite(kMotorPwmChA, 0);
    digitalWrite(Pins::L298N_IN1, LOW);
    digitalWrite(Pins::L298N_IN2, LOW);
    gMotorAOn = false;
    Serial.println("[MOTOR A] Auto-stopped after 3s");
  }
  if (gMotorBOn && static_cast<int32_t>(nowMs - gMotorBOffAt) >= 0) {
    ledcWrite(kMotorPwmChB, 0);
    digitalWrite(Pins::L298N_IN3, LOW);
    digitalWrite(Pins::L298N_IN4, LOW);
    gMotorBOn = false;
    Serial.println("[MOTOR B] Auto-stopped after 3s");
  }

  while (Serial.available() > 0) {
    const unsigned char raw = static_cast<unsigned char>(Serial.read());
    const char c = static_cast<char>(raw);
    if (c == '\r') continue;
    if (c == '\b' || raw == 0x7F) {
      if (gLen > 0) --gLen;
      continue;
    }
    if (c == '\n') {
      gBuf[gLen] = '\0';
      handleCmd(gBuf);
      gLen = 0;
    } else if (raw >= 0x20 && raw <= 0x7E && gLen + 1 < sizeof(gBuf)) {
      gBuf[gLen++] = c;
    }
  }
  delay(5);
}
