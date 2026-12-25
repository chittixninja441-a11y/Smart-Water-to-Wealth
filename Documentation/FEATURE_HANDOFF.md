# Smart Waste-to-Wealth: feature implementation brief

## Project and current state

- Repository: https://github.com/chittixninja441-a11y/Smart-Water-to-Wealth
- Local workspace: `E:\Smart Waste-to-Wealth`
- Flutter Android/Windows application: `Flutter_App/`.
- ESP32 Arduino-framework/PlatformIO firmware: `ESP32_Firmware/`.
- Shared command contract: `Documentation/DATABASE_SCHEMA.md`.
- Wiring and constraints: `Documentation/HARDWARE_CONNECTIONS.md` and `PROJECT_MEMORY.md`.
- Windows build and launch succeeded during this session. Flutter analysis found no issues. The 25 existing tests passed.
- One additional diagnostic test fails and reproduces a partial-update bug: `Flutter_App/test/diagnostic_patch_test.dart`.
- The features below have not been implemented during this session. No firmware was flashed, hardware operated, or Firebase rules deployed.

## Requested experience

### 1. Custom image on the physical OLED

The phone/desktop app should offer image selection, a 128 × 64 monochrome preview, and an explicit Send to OLED action. This is a static image display feature; continuous video streaming was not established as a requirement.

Suggested flow: select an image → fit/crop with aspect ratio preserved → adjust monochrome threshold/inversion → inspect preview → send → show device acknowledgement. The college logo already used by the app remains a built-in preset and a Restore College Logo option.

Implementation design:

- Conversion occurs on the app into a bounded 1-bit bitmap. A full 128 × 64 frame is 1,024 bytes before encoding.
- The protocol specifies width, height, row stride, bit order, encoding, exact decoded length, and maximum payload size. App and firmware use the same format.
- A proposed IMAGE display mode and image-transfer command require coordinated schema, Dart model, firmware parser, command validation, and Firebase rule-generator changes.
- Existing HTTP/JSON buffer sizes and FreeRTOS command queue memory must be checked before selecting a single-message or bounded chunked transfer. The current text limit cannot hold a bitmap.
- Malformed, truncated, oversized, and unsupported images are rejected without replacing the last valid image. The UI only reports applied after device acknowledgement.
- Critical alert display overrides remain active over uploaded images and team pages. Expiry returns to AUTO as with existing modes.
- Persistent image storage should use bounded writes only when a new image is applied, not on every refresh.

Relevant existing files: `Flutter_App/lib/features/oled/oled_screen.dart`, `Flutter_App/lib/domain/models/display_state.dart`, `ESP32_Firmware/src/oled_manager.cpp`, `ESP32_Firmware/include/oled_logo_xbm.h`, `ESP32_Firmware/include/types.h`, `ESP32_Firmware/src/command_processor.cpp`.

### 2. Team names and college logo

Confirmed: Ankit Patel and Sagar Lahre remain; Siddhika Tiwari and Jwala Sharma are removed. Whether MD. Kaif, Harsh Jaiswal, and Ebenezer Kshitij Lakra remain is unresolved. Moving the team editor/list entirely out of About versus also keeping it there needs clarification.

Suggested design: a Project Team section under OLED Controls, with an editable list and a Send Team to OLED action. A TEAM display mode paginates long lists/names on the 128 × 64 screen. The college logo preset reuses `assets/images/lcit_logo.png`; firmware already has a built-in logo bitmap and LOGO rendering mode.

Existing locally saved team lists must be considered: changing `AppConfig.defaultTeamMembers` alone does not update already saved preferences. A scoped migration for the previous default list preserves unrelated user-customized lists.

Relevant files: `Flutter_App/lib/core/config/app_config.dart`, `Flutter_App/lib/features/about/about_screen.dart`, `Flutter_App/lib/data/storage/preferences_store.dart`, and OLED files above.

### 3. Buzzer testing and distinct alarms

Verified existing firmware already has distinct GAS, TEMP, EMERGENCY, and FAULT patterns in `ESP32_Firmware/src/buzzer_manager.cpp`. The active buzzer supports distinct on/off timing patterns; different musical pitches are not assumed.

Requested addition: a Test Buzzer area offering Gas, Temperature, and Emergency pattern previews on the ESP32 buzzer. Suggested behavior is a short, bounded preview with Stop Test, automatic timeout, authorization checks, and no changes to motor/relay outputs, sensor thresholds, real alarm state, or emergency latch.

A real alarm preempts a test. Test completion restores the real alarm behavior. A proposed TEST_BUZZER command needs the shared contract, Flutter constants/UI, firmware command parsing/validation, and generated Firebase rules updated together. Gas/temperature/emergency priority must remain deliberate and tested.

Relevant files: `ESP32_Firmware/include/buzzer_manager.h`, `ESP32_Firmware/src/buzzer_manager.cpp`, `ESP32_Firmware/src/main.cpp`, `ESP32_Firmware/src/protocol_logic.cpp`, `Firebase/tools/build_rules.js`.

### 4. Phone voice emergency control

Recommended first version: an explicit microphone button on the Emergency screen, with a visible listening state and a short recognition session. Recognized, deliberately chosen Hindi/English emergency-stop phrases use the existing authenticated EMERGENCY_STOP command path. Voice reset/restart is excluded; rearming remains the existing explicit manual flow.

Unresolved: whether the user instead wants continuous listening while the app is open. Continuous or background listening is not yet an agreed requirement and must not be promised without Android platform validation.

Implementation requirements:

- Android microphone permission and denied/unavailable states have clear UI feedback.
- Recognition errors and non-command speech do not issue commands; repeated recognition callbacks do not duplicate commands.
- Explicit command phrases are tested against negation, incidental speech, Hindi/English variants, and repeated results. Recognition should not use a broad substring such as any mention of emergency.
- Feedback distinguishes listening, recognized, sending, acknowledged, and failed/timed out. No success claim before device acknowledgement.
- Recognition stops on navigation/disposal/backgrounding for the push-to-talk design.
- Windows receives a clear supported/unsupported state rather than a plugin crash.
- Offline recognition depends on the actual phone and installed speech service; it remains unverified until tested.
- Voice is an additional convenience; the existing physical cutoff and manual emergency control remain available. No automatic motor restart occurs after reconnection or recognition failure.

Relevant files: `Flutter_App/lib/features/emergency/emergency_screen.dart`, `Flutter_App/lib/shared/widgets/command_helper.dart`, `Flutter_App/android/app/src/main/AndroidManifest.xml`, `Flutter_App/pubspec.yaml`.

## Debugging findings to address

1. **Reproduced:** `CloudDeviceRepository` handles a partial reported-state PATCH as a replacement model. A revision-only update changes an existing ON pump to OFF in the app. The retained diagnostic test demonstrates this. A correct update layer must preserve omitted fields, implement nested paths and deletion semantics, and distinguish PUT from PATCH; alert PATCH handling also needs coverage.
2. **Code-review finding, not runtime-reproduced:** `LocalDeviceRepository.start()` awaits `refresh()` and then creates a periodic timer without checking whether stop/dispose occurred during the await. A lifecycle/generation guard and a delayed-response regression test are needed.
3. **Setup blocker:** the local build has no Firebase defaults and hides configuration UI by default. Cloud login requires appropriate build configuration. This is separate from the application bugs.

## Suggested implementation order and acceptance checks

1. Fix the reproduced state bug and cover local polling lifecycle.
2. Resolve team-list choices, implement team UI and preference migration, preserve college branding.
3. Specify image/team/buzzer protocol additions and update validators across app, firmware, and Firebase together.
4. Implement OLED preview/upload and device rendering with bounds and alert overrides.
5. Implement short buzzer tests that cannot override real alarms.
6. Implement the agreed voice interaction on Android.
7. Run Flutter analysis and tests, both firmware profile builds and host tests, Firebase emulator rule tests, and Android/Windows builds.
8. Hardware/phone acceptance remains separate: actual OLED image orientation and fit, buzzer audible distinction, real-alarm preemption, microphone denial, offline recognition behavior, command acknowledgement, and connectivity loss. These checks require the appropriate devices; compilation is not proof they passed.

The final handoff should distinguish implemented features, passing automated checks, unresolved choices, missing configuration, and physical checks still outstanding.
