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

class ControlsScreen extends ConsumerStatefulWidget {
  const ControlsScreen({super.key});

  @override
  ConsumerState<ControlsScreen> createState() => _ControlsScreenState();
}

class _ControlsScreenState extends ConsumerState<ControlsScreen> {
  final Map<int, double> _draftSpeeds = {};
  bool _lastDeviceSilenced = false;
  int _lastDeviceSilenceS = 0;
  DateTime? _silenceSyncedAt;
  Timer? _muteCountdownTimer;

  @override
  void dispose() {
    _muteCountdownTimer?.cancel();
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
    final estopBusy = inFlight.contains(ProtocolActions.emergencyStop);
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
        if (!snap.isLive) const SizedBox(height: 12),

        if (role.isReadOnly) ...[
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.info.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.info.withValues(alpha: 0.45)),
            ),
            child: const Row(
              children: [
                Icon(
                  Icons.visibility_outlined,
                  color: AppColors.info,
                  size: 18,
                ),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Viewer role: read-only mode. Contact an admin to enable operator controls.',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],

        if (locked) ...[
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.emergency.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: AppColors.emergency.withValues(alpha: 0.55),
              ),
            ),
            child: Row(
              children: [
                const Icon(Icons.lock_rounded, color: AppColors.emergency),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Start commands blocked: ${safetyLockLabel(snap.reportedState.safetyLock)}. Stop/ALL OFF remain available.',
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
          const SizedBox(height: 12),
        ],

        // Master Controls Card
        SectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SectionHeader(
                title: 'Master Stage Controls',
                subtitle: 'Each button sends a fresh request to the ESP32. Outputs stay off after a restart until you turn them ON.',
                icon: Icons.tune_rounded,
                accent: AppColors.cyan,
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 10,
                runSpacing: 10,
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
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.play_arrow_rounded),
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
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.power_settings_new_rounded),
                    label: Text(allOffBusy ? 'Sending...' : 'All OFF'),
                  ),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.emergency,
                      side: const BorderSide(color: AppColors.emergency),
                    ),
                    onPressed: estopBusy
                        ? null
                        : () => triggerEmergencyStopFlow(context, ref),
                    icon: estopBusy
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.emergency_rounded),
                    label: Text(estopBusy ? 'Sending...' : 'E-STOP'),
                  ),
                ],
              ),
              if (!powerVerified) ...[
                const SizedBox(height: 10),
                const Text(
                  'Note: Power budget is unverified — ALL ON skips Stage 4 when Stage 1 is enabled and returns PARTIAL.',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: AppColors.warning,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),

        // Buzzer Control & Test Card
        SectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SectionHeader(
                title: 'Buzzer Control & Test',
                subtitle: 'Mute alarm sound temporarily or preview alarm sound patterns (5s max).',
                icon: Icons.volume_up_rounded,
                accent: AppColors.warning,
              ),
              const SizedBox(height: 10),
              // ---- Mute section ----
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text(
                    'Mute Alarms',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
                  ),
                  StatusPill(
                    label: isMuted
                        ? 'Muted: ${silenceLeftS}s left'
                        : 'Sound Armed',
                    color: isMuted ? AppColors.warning : AppColors.running,
                    icon: isMuted
                        ? Icons.volume_off_rounded
                        : Icons.volume_up_rounded,
                    compact: true,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: (canControl && !buzzerBusy)
                        ? () => dispatchCommandWithFeedback(
                            context,
                            ref,
                            action: ProtocolActions.silenceBuzzer,
                            params: const {'durationS': 30},
                          )
                        : null,
                    icon: const Icon(Icons.volume_off_rounded, size: 17),
                    label: const Text('30s'),
                  ),
                  OutlinedButton.icon(
                    onPressed: (canControl && !buzzerBusy)
                        ? () => dispatchCommandWithFeedback(
                            context,
                            ref,
                            action: ProtocolActions.silenceBuzzer,
                            params: const {'durationS': 120},
                          )
                        : null,
                    icon: const Icon(Icons.volume_off_rounded, size: 17),
                    label: const Text('2m'),
                  ),
                  OutlinedButton.icon(
                    onPressed: (canControl && !buzzerBusy)
                        ? () => dispatchCommandWithFeedback(
                            context,
                            ref,
                            action: ProtocolActions.silenceBuzzer,
                            params: const {'durationS': 300},
                          )
                        : null,
                    icon: const Icon(Icons.notifications_off_outlined, size: 17),
                    label: const Text('5m'),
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
                    icon: buzzerBusy
                        ? const SizedBox(
                            width: 15,
                            height: 15,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.volume_up_rounded, size: 17),
                    label: Text(buzzerBusy ? 'Sending...' : 'Unmute'),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Triggering E-STOP automatically unmutes the buzzer.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const Divider(height: 24),
              // ---- Test Buzzer section ----
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text(
                    'Test Buzzer (5s preview)',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
                  ),
                  if (buzzer.isTesting)
                    StatusPill(
                      label: 'Testing: ${buzzer.testPattern}',
                      color: AppColors.cyan,
                      icon: Icons.graphic_eq_rounded,
                      compact: true,
                    ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'Sounds even when muted without changing mute time. Never moves motors, relays, or alarms.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.tonalIcon(
                    key: const Key('buzzer_test_gas_button'),
                    onPressed: (canControl && !locked && !buzzerTestBusy)
                        ? () => dispatchCommandWithFeedback(
                            context,
                            ref,
                            action: ProtocolActions.testBuzzer,
                            params: const {'pattern': 'GAS'},
                          )
                        : null,
                    icon: const Icon(Icons.air_rounded, size: 17),
                    label: const Text('Test Gas'),
                  ),
                  FilledButton.tonalIcon(
                    key: const Key('buzzer_test_temp_button'),
                    onPressed: (canControl && !locked && !buzzerTestBusy)
                        ? () => dispatchCommandWithFeedback(
                            context,
                            ref,
                            action: ProtocolActions.testBuzzer,
                            params: const {'pattern': 'TEMP'},
                          )
                        : null,
                    icon: const Icon(Icons.thermostat_rounded, size: 17),
                    label: const Text('Test Temperature'),
                  ),
                  FilledButton.tonalIcon(
                    key: const Key('buzzer_test_emergency_button'),
                    onPressed: (canControl && !locked && !buzzerTestBusy)
                        ? () => dispatchCommandWithFeedback(
                            context,
                            ref,
                            action: ProtocolActions.testBuzzer,
                            params: const {'pattern': 'EMERGENCY'},
                          )
                        : null,
                    icon: const Icon(Icons.emergency_rounded, size: 17),
                    label: const Text('Test Emergency'),
                  ),
                  OutlinedButton.icon(
                    key: const Key('buzzer_test_stop_button'),
                    onPressed: (canControl && !buzzerTestBusy)
                        ? () => dispatchCommandWithFeedback(
                            context,
                            ref,
                            action: ProtocolActions.testBuzzer,
                            params: const {'pattern': 'STOP'},
                          )
                        : null,
                    icon: buzzerTestBusy
                        ? const SizedBox(
                            width: 15,
                            height: 15,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.stop_rounded, size: 17),
                    label: Text(buzzerTestBusy ? 'Sending...' : 'Stop Test'),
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
        const SizedBox(height: 16),

        // Per-stage cards
        const DemoModeCard(),
        const SizedBox(height: 12),

        ...kStageDescriptors.map((stage) {
          final n = stage.stageNumber;
          final reportedOn = snap.reportedState.isStageOn(n);
          final reportedSpeed = snap.reportedState.stageSpeed(n);
          final rampPct = snap.reportedState.stageRampPct(n);
          final desired = snap.desiredState.forStage(n);
          final pending =
              snap.isStagePending(n) ||
              inFlight.contains('${ProtocolActions.stageSet}:$n') ||
              inFlight.contains('${ProtocolActions.setSpeed}:$n');
          final speedBusy = inFlight.contains('${ProtocolActions.setSpeed}:$n');
          final ack = snap.latestAckForStage(n);
          final sliderValue = (_draftSpeeds[n] ?? reportedSpeed.toDouble())
              .clamp(0.0, 100.0);

          final commandedLabel = !stage.switchable
              ? 'Always active (monitoring only)'
              : (desired?.on == null
                    ? '—'
                    : (desired!.on!
                          ? (stage.supportsSpeed && desired.speed != null
                                ? 'ON (${desired.speed}%)'
                                : 'ON')
                          : 'OFF'));

          final stageGasFault = n == 2 && gasFault;
          final reportedLabel = !stage.switchable
              ? (stageGasFault
                    ? 'Sensor fault: gas protection NOT working'
                    : (snap.reportedState.stage2.monitoring
                          ? 'Active (MQ-2)'
                          : 'Unavailable'))
              : (!snap.isLive
                    ? 'Unknown (not live)'
                    : (reportedOn
                          ? (stage.supportsSpeed
                                ? 'ESP32 output ON • speed $reportedSpeed% (ramp $rampPct%)'
                                : 'ESP32 output ON')
                          : 'ESP32 output OFF'));

          return Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: SectionCard(
              borderColor: stageGasFault
                  ? AppColors.emergency.withValues(alpha: 0.7)
                  : ((stage.switchable && snap.isLive && reportedOn)
                        ? AppColors.running.withValues(alpha: 0.5)
                        : null),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color:
                              (reportedOn && stage.switchable
                                      ? AppColors.running
                                      : AppColors.cyan)
                                  .withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(
                          stage.icon,
                          size: 20,
                          color: reportedOn && stage.switchable
                              ? AppColors.running
                              : AppColors.cyan,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Stage $n — ${stage.title}',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 14.5,
                              ),
                            ),
                            Text(
                              stage.actuatorLabel,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      if (pending) ...[
                        const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        const SizedBox(width: 4),
                        const Text(
                          'Sending...',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: AppColors.cyan,
                          ),
                        ),
                        const SizedBox(width: 6),
                      ],
                      if (stage.switchable)
                        Switch(
                          value: reportedOn,
                          onChanged:
                              (!canControl || pending || (locked && !reportedOn))
                              ? null
                              : (val) => dispatchCommandWithFeedback(
                                  context,
                                  ref,
                                  action: ProtocolActions.stageSet,
                                  params: {
                                    'stage': n,
                                    'on': val,
                                    if (stage.supportsSpeed)
                                      'speed': sliderValue.round(),
                                  },
                                ),
                        )
                      else
                        StatusPill(
                          label: stageGasFault ? 'FAULT' : 'Monitoring',
                          color: stageGasFault
                              ? AppColors.emergency
                              : AppColors.cyan,
                          compact: true,
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  // Explicit 3-row hardware honesty block
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Theme.of(context)
                          .colorScheme
                          .surfaceContainerHighest
                          .withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _StateRow(label: 'Commanded', value: commandedLabel),
                        const SizedBox(height: 4),
                        _StateRow(
                          label: 'ESP32 output (reported)',
                          value: reportedLabel,
                          valueColor: stageGasFault
                              ? AppColors.emergency
                              : ((stage.switchable && snap.isLive && reportedOn)
                                    ? AppColors.running
                                    : null),
                        ),
                        const SizedBox(height: 4),
                        const _StateRow(
                          label: 'Physical operation',
                          value: 'Not verified (no feedback sensor)',
                          valueColor: AppColors.warning,
                        ),
                      ],
                    ),
                  ),
                  if (stage.supportsSpeed) ...[
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        const Text(
                          'Speed',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Expanded(
                          child: Slider(
                            value: sliderValue,
                            min: 0,
                            max: 100,
                            divisions: 20,
                            label: '${sliderValue.round()}%',
                            onChanged: (canControl && !speedBusy)
                                ? (v) => setState(() => _draftSpeeds[n] = v)
                                : null,
                            onChangeEnd: (canControl && !speedBusy)
                                ? (v) async {
                                    setState(() => _draftSpeeds[n] = v);
                                    await dispatchCommandWithFeedback(
                                      context,
                                      ref,
                                      action: ProtocolActions.setSpeed,
                                      params: {'stage': n, 'speed': v.round()},
                                    );
                                    if (mounted) {
                                      setState(() => _draftSpeeds.remove(n));
                                    }
                                  }
                                : null,
                          ),
                        ),
                        SizedBox(
                          width: 42,
                          child: Text(
                            '${sliderValue.round()}%',
                            textAlign: TextAlign.right,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                  if (ack != null) ...[
                    const SizedBox(height: 6),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: StatusPill(
                        label: '${ack.status}: ${ack.displayMessage}',
                        color: ack.isExecuted
                            ? AppColors.running
                            : (ack.isPartial
                                  ? AppColors.warning
                                  : AppColors.emergency),
                        compact: true,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        }),
      ],
    );
  }
}

class _StateRow extends StatelessWidget {
  final String label;
  final String value;
  final Color? valueColor;

  const _StateRow({required this.label, required this.value, this.valueColor});

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          flex: 2,
          child: Text(
            label,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(fontWeight: FontWeight.w600),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          flex: 3,
          child: Text(
            value,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: valueColor,
            ),
          ),
        ),
      ],
    );
  }
}
