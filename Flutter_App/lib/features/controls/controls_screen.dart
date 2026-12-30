import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/constants/protocol_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/models/device_snapshot.dart';
import '../../shared/widgets/command_helper.dart';
import '../../shared/widgets/connectivity_banner.dart';
import '../../shared/widgets/demo_mode_card.dart';
import '../../shared/widgets/section_card.dart';
import '../../shared/widgets/status_pill.dart';

/// Reorganized Controls screen:
/// 1) Individual Stage Controls (Stage 1–5) RIGHT AT THE TOP
/// 2) Compact Master Controls (All ON / All OFF)
/// 3) 1-Min Auto Test (standalone card)
/// 4) Sensor Simulation Preview (standalone card)
/// 5) Buzzer Control & Test (neatly separated at bottom)
///
/// Motor speed sliders use local [ValueNotifier] + [RepaintBoundary] so
/// dragging updates at 60 FPS without rebuilding the entire list.
class ControlsScreen extends ConsumerStatefulWidget {
  const ControlsScreen({super.key});

  @override
  ConsumerState<ControlsScreen> createState() => _ControlsScreenState();
}

class _ControlsScreenState extends ConsumerState<ControlsScreen> {
  final Map<int, ValueNotifier<double>> _speedDrafts = {};
  final Map<int, bool> _speedDragging = {};
  bool _lastDeviceSilenced = false;
  int _lastDeviceSilenceS = 0;
  DateTime? _silenceSyncedAt;
  Timer? _muteCountdownTimer;

  ValueNotifier<double> _draftFor(int stage, int reportedSpeed) {
    final existing = _speedDrafts[stage];
    if (existing != null) {
      if (_speedDragging[stage] != true &&
          (existing.value - reportedSpeed).abs() >= 1) {
        existing.value = reportedSpeed.toDouble().clamp(0.0, 100.0);
      }
      return existing;
    }
    final created = ValueNotifier<double>(
      reportedSpeed.toDouble().clamp(0.0, 100.0),
    );
    _speedDrafts[stage] = created;
    return created;
  }

  @override
  void dispose() {
    _muteCountdownTimer?.cancel();
    for (final n in _speedDrafts.values) {
      n.dispose();
    }
    super.dispose();
  }

  int _syncAndComputeSilenceLeftS(bool silenced, int deviceLeftS) {
    if (silenced != _lastDeviceSilenced || deviceLeftS != _lastDeviceSilenceS) {
      _lastDeviceSilenced = silenced;
      _lastDeviceSilenceS = deviceLeftS;
      _silenceSyncedAt = silenced ? DateTime.now() : null;
    }
    if (!silenced || deviceLeftS <= 0) {
      _muteCountdownTimer?.cancel();
      _muteCountdownTimer = null;
      return 0;
    }
    final elapsedS = _silenceSyncedAt == null
        ? 0
        : DateTime.now().difference(_silenceSyncedAt!).inSeconds;
    final rem = (deviceLeftS - elapsedS).clamp(0, 300);
    if (rem > 0) {
      _muteCountdownTimer ??= Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) {
          _muteCountdownTimer?.cancel();
          _muteCountdownTimer = null;
          return;
        }
        setState(() {});
      });
    } else {
      _muteCountdownTimer?.cancel();
      _muteCountdownTimer = null;
    }
    return rem;
  }

  @override
  Widget build(BuildContext context) {
    final snap =
        ref.watch(deviceSnapshotProvider).value ?? const DeviceSnapshot();
    final inFlight = ref.watch(inFlightCommandsProvider);
    final role = ref.watch(authControllerProvider).effectiveRole;
    final canControl = role.canControl && snap.isLive;
    final locked = snap.isEmergencyLatched || snap.reportedState.hasSafetyLock;
    final powerVerified = snap.reportedState.powerBudgetVerified;
    final gasFault =
        (snap.telemetry?.gas.isFault == true) ||
        snap.activeAlerts.any((a) => a.active && a.type == 'GAS_SENSOR_FAULT');
    final allOnBusy =
        inFlight.contains(ProtocolActions.allOn) ||
        snap.isActionPending(ProtocolActions.allOn);
    final allOffBusy =
        inFlight.contains(ProtocolActions.allOff) ||
        snap.isActionPending(ProtocolActions.allOff);
    final buzzerBusy =
        inFlight.contains(ProtocolActions.silenceBuzzer) ||
        snap.isActionPending(ProtocolActions.silenceBuzzer);
    final buzzerTestBusy =
        inFlight.contains(ProtocolActions.testBuzzer) ||
        snap.isActionPending(ProtocolActions.testBuzzer);
    final buzzer = snap.reportedState.buzzer;
    final silenceLeftS = _syncAndComputeSilenceLeftS(
      buzzer.silenced,
      buzzer.silenceLeftS,
    );
    final isMuted = buzzer.silenced && silenceLeftS > 0;

    return ListView(
      padding: const EdgeInsets.all(AppSpacing.md),
      children: [
        CachedDataBanner(status: snap.connectionStatus),
        if (!snap.isLive) const SizedBox(height: 10),

        if (role.isReadOnly) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: AppColors.info.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.info.withValues(alpha: 0.4)),
            ),
            child: const Row(
              children: [
                Icon(Icons.visibility_outlined, color: AppColors.info, size: 17),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Viewer mode — controls are read-only.',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
        ],

        if (locked) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: AppColors.emergency.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: AppColors.emergency.withValues(alpha: 0.5),
              ),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.lock_rounded,
                  color: AppColors.emergency,
                  size: 18,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Locked: ${safetyLockLabel(snap.reportedState.safetyLock)} — STOP / ALL OFF active.',
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.emergency,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
        ],

        // 1. INDIVIDUAL STAGE CONTROLS RIGHT AT THE TOP
        const SectionHeader(
          title: 'Stage Controls',
          subtitle: 'Live ESP32 output states (no feedback sensors)',
          icon: Icons.tune_rounded,
          accent: AppColors.running,
        ),
        const SizedBox(height: 10),
        ...kStageDescriptors.map((stage) {
          final n = stage.stageNumber;
          final reportedOn = snap.reportedState.isStageOn(n);
          final reportedSpeed = snap.reportedState.stageSpeed(n);
          final rampPct = snap.reportedState.stageRampPct(n);
          final pending =
              snap.isStagePending(n) ||
              inFlight.contains('${ProtocolActions.stageSet}:$n') ||
              inFlight.contains('${ProtocolActions.setSpeed}:$n');
          final speedBusy = inFlight.contains('${ProtocolActions.setSpeed}:$n');
          final ack = snap.latestAckForStage(n);
          final stageGasFault = n == 2 && gasFault;
          final draftNotifier = stage.supportsSpeed
              ? _draftFor(n, reportedSpeed)
              : null;

          final statusColor = stageGasFault
              ? AppColors.emergency
              : (!stage.switchable
                    ? AppColors.cyan
                    : (snap.isLive && reportedOn
                          ? AppColors.running
                          : AppColors.darkTextMuted));

          final reportedLabel = !stage.switchable
              ? (stageGasFault
                    ? 'Sensor fault: gas protection NOT working'
                    : (snap.reportedState.stage2.monitoring
                          ? 'Active monitoring (MQ-2)'
                          : 'Unavailable'))
              : (!snap.isLive
                    ? 'Offline'
                    : (reportedOn
                          ? (stage.supportsSpeed
                                ? 'Output ON • $reportedSpeed% (ramp $rampPct%)'
                                : 'Output ON')
                          : 'Output OFF'));

          return Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: RepaintBoundary(
              child: SectionCard(
                padding: const EdgeInsets.all(14),
                borderColor: stageGasFault
                    ? AppColors.emergency.withValues(alpha: 0.7)
                    : ((stage.switchable && snap.isLive && reportedOn)
                          ? AppColors.running.withValues(alpha: 0.55)
                          : null),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(9),
                          decoration: BoxDecoration(
                            color: statusColor.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(11),
                          ),
                          child: Icon(stage.icon, size: 20, color: statusColor),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Stage $n • ${stage.shortTitle}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 14.5,
                                ),
                              ),
                              Text(
                                reportedLabel,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: statusColor,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (pending)
                          const Padding(
                            padding: EdgeInsets.only(right: 8),
                            child: SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          ),
                        if (stage.switchable)
                          Switch(
                            value: reportedOn,
                            onChanged:
                                (!canControl ||
                                    pending ||
                                    (locked && !reportedOn))
                                ? null
                                : (val) => dispatchCommandWithFeedback(
                                    context,
                                    ref,
                                    action: ProtocolActions.stageSet,
                                    params: {
                                      'stage': n,
                                      'on': val,
                                      if (stage.supportsSpeed &&
                                          draftNotifier != null)
                                        'speed': draftNotifier.value.round(),
                                    },
                                  ),
                          )
                        else
                          StatusPill(
                            label: stageGasFault ? 'FAULT' : 'Live',
                            color: statusColor,
                            compact: true,
                          ),
                      ],
                    ),
                    if (stage.supportsSpeed && draftNotifier != null) ...[
                      const SizedBox(height: 6),
                      _StageSpeedSlider(
                        notifier: draftNotifier,
                        enabled: canControl && !speedBusy,
                        onDragStart: () => _speedDragging[n] = true,
                        onDragEnd: (val) async {
                          _speedDragging[n] = false;
                          await dispatchCommandWithFeedback(
                            context,
                            ref,
                            action: ProtocolActions.setSpeed,
                            params: {'stage': n, 'speed': val.round()},
                          );
                        },
                      ),
                    ] else if (n == 3) ...[
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          const StatusPill(
                            label: 'Relay ON/OFF (fixed speed — no PWM)',
                            color: AppColors.info,
                            icon: Icons.bolt_rounded,
                            compact: true,
                          ),
                          if (snap.isLive &&
                              (snap.telemetry?.waterLevel.enabled ?? false))
                            StatusPill(
                              label: snap.telemetry!.waterLevel.hasFault
                                  ? 'Water sensor FAULT — check wiring'
                                  : 'L:${snap.telemetry!.waterLevel.lowerPct}%  U:${snap.telemetry!.waterLevel.upperPct}% • ${snap.telemetry!.waterLevel.stateLabel}',
                              color: (snap.telemetry!.waterLevel.hasFault ||
                                      snap.telemetry!.waterLevel.lockLow)
                                  ? AppColors.emergency
                                  : (snap.telemetry!.waterLevel.lockOverflow
                                        ? AppColors.warning
                                        : AppColors.cyan),
                              icon: snap.telemetry!.waterLevel.hasFault
                                  ? Icons.error_outline_rounded
                                  : Icons.waves_rounded,
                              compact: true,
                            ),
                        ],
                      ),
                    ],
                    if (ack != null && !ack.isExecuted) ...[
                      const SizedBox(height: 6),
                      StatusPill(
                        label: '${ack.status}: ${ack.displayMessage}',
                        color: ack.isPartial
                            ? AppColors.warning
                            : AppColors.emergency,
                        compact: true,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          );
        }),

        const SizedBox(height: 4),

        // 2. COMPACT MASTER CONTROLS
        SectionCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  const Text(
                    'Master Controls',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  if (!powerVerified)
                    const StatusPill(
                      label: 'Single Motor Safety',
                      color: AppColors.warning,
                      compact: true,
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: (canControl && !locked && !allOnBusy)
                        ? () => dispatchCommandWithFeedback(
                            context,
                            ref,
                            action: ProtocolActions.allOn,
                          )
                        : null,
                    icon: allOnBusy
                        ? const SizedBox(
                            width: 15,
                            height: 15,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.play_arrow_rounded, size: 18),
                    label: Text(allOnBusy ? 'Sending...' : 'All ON'),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: (canControl && !allOffBusy)
                        ? () => dispatchCommandWithFeedback(
                            context,
                            ref,
                            action: ProtocolActions.allOff,
                          )
                        : null,
                    icon: allOffBusy
                        ? const SizedBox(
                            width: 15,
                            height: 15,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(
                            Icons.power_settings_new_rounded,
                            size: 18,
                          ),
                    label: Text(allOffBusy ? 'Sending...' : 'All OFF'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 3. STANDALONE 1-MIN 5-STAGE HARDWARE TEST
        const DemoModeCard(),
        const SizedBox(height: 12),

        // 4. STANDALONE SENSOR SIMULATION PREVIEW
        const SensorSimulationCard(),
        const SizedBox(height: 12),

        // 5. BUZZER CONTROL & TEST (neatly separated at bottom)
        SectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SectionHeader(
                title: 'Buzzer',
                subtitle: 'Mute alarm sound or preview patterns (5s)',
                icon: Icons.volume_up_rounded,
                accent: AppColors.warning,
                trailing: StatusPill(
                  label: isMuted
                      ? 'Muted: ${silenceLeftS}s left'
                      : 'Armed',
                  color: isMuted ? AppColors.warning : AppColors.running,
                  compact: true,
                ),
              ),
              if (buzzer.isTesting) ...[
                const SizedBox(height: 6),
                StatusPill(
                  label: 'Testing: ${buzzer.testPattern}',
                  color: AppColors.cyan,
                  icon: Icons.graphic_eq_rounded,
                  compact: true,
                ),
              ],
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final (label, dur) in [
                    ('Mute 30s', 30),
                    ('2m', 120),
                    ('5m', 300),
                  ])
                    OutlinedButton(
                      onPressed: (canControl && !buzzerBusy)
                          ? () => dispatchCommandWithFeedback(
                              context,
                              ref,
                              action: ProtocolActions.silenceBuzzer,
                              params: {'durationS': dur},
                            )
                          : null,
                      child: Text(label),
                    ),
                  FilledButton.tonalIcon(
                    key: const Key('buzzer_unmute_button'),
                    onPressed: (canControl && !buzzerBusy && isMuted)
                        ? () => dispatchCommandWithFeedback(
                            context,
                            ref,
                            action: ProtocolActions.silenceBuzzer,
                            params: const {'durationS': 0},
                          )
                        : null,
                    icon: const Icon(Icons.volume_up_rounded, size: 16),
                    label: const Text('Unmute'),
                  ),
                ],
              ),
              const Divider(height: 20),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.tonal(
                    key: const Key('buzzer_test_gas_button'),
                    onPressed: (canControl && !locked && !buzzerTestBusy)
                        ? () => dispatchCommandWithFeedback(
                            context,
                            ref,
                            action: ProtocolActions.testBuzzer,
                            params: const {'pattern': 'GAS'},
                          )
                        : null,
                    child: const Text('Gas'),
                  ),
                  FilledButton.tonal(
                    key: const Key('buzzer_test_temp_button'),
                    onPressed: (canControl && !locked && !buzzerTestBusy)
                        ? () => dispatchCommandWithFeedback(
                            context,
                            ref,
                            action: ProtocolActions.testBuzzer,
                            params: const {'pattern': 'TEMP'},
                          )
                        : null,
                    child: const Text('Temp'),
                  ),
                  FilledButton.tonal(
                    key: const Key('buzzer_test_emergency_button'),
                    onPressed: (canControl && !locked && !buzzerTestBusy)
                        ? () => dispatchCommandWithFeedback(
                            context,
                            ref,
                            action: ProtocolActions.testBuzzer,
                            params: const {'pattern': 'EMERGENCY'},
                          )
                        : null,
                    child: const Text('Emergency'),
                  ),
                  OutlinedButton(
                    key: const Key('buzzer_test_stop_button'),
                    onPressed: (canControl && !buzzerTestBusy)
                        ? () => dispatchCommandWithFeedback(
                            context,
                            ref,
                            action: ProtocolActions.testBuzzer,
                            params: const {'pattern': 'STOP'},
                          )
                        : null,
                    child: const Text('Stop'),
                  ),
                ],
              ),
              if (locked) ...[
                const SizedBox(height: 8),
                const Text(
                  'Tests are disabled while a real alarm is active. Real alarms always override tests.',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: AppColors.emergency,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// Isolated slider widget backed by [ValueNotifier] so dragging updates ONLY
/// the slider and numeric badge at 60 FPS (no full ListView rebuilds).
class _StageSpeedSlider extends StatelessWidget {
  final ValueNotifier<double> notifier;
  final bool enabled;
  final VoidCallback onDragStart;
  final ValueChanged<double> onDragEnd;

  const _StageSpeedSlider({
    required this.notifier,
    required this.enabled,
    required this.onDragStart,
    required this.onDragEnd,
  });

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: ValueListenableBuilder<double>(
        valueListenable: notifier,
        builder: (context, val, _) {
          return Row(
            children: [
              const Text(
                'Speed',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
              ),
              Expanded(
                child: Slider(
                  value: val.clamp(0.0, 100.0),
                  min: 0,
                  max: 100,
                  divisions: 20,
                  label: '${val.round()}%',
                  onChangeStart: enabled ? (_) => onDragStart() : null,
                  onChanged: enabled ? (v) => notifier.value = v : null,
                  onChangeEnd: enabled ? onDragEnd : null,
                ),
              ),
              SizedBox(
                width: 40,
                child: Text(
                  '${val.round()}%',
                  textAlign: TextAlign.right,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
