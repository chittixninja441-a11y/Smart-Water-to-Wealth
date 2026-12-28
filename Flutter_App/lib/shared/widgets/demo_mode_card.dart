import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/services/demo_controller.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/models/device_snapshot.dart';
import 'section_card.dart';
import 'status_pill.dart';

String _formatMmSs(int seconds) {
  final safe = seconds < 0 ? 0 : seconds;
  final m = (safe ~/ 60).toString().padLeft(2, '0');
  final s = (safe % 60).toString().padLeft(2, '0');
  return '$m:$s';
}

/// Standalone 1-minute (60s) sequential 5-stage hardware test card.
/// Stage 1 & Stage 4 NEVER overlap; each stage has its own visible countdown.
class DemoModeCard extends ConsumerWidget {
  const DemoModeCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final demo = ref.watch(demoControllerProvider);
    final ctrl = ref.read(demoControllerProvider.notifier);
    final snap =
        ref.watch(deviceSnapshotProvider).value ?? const DeviceSnapshot();
    final role = ref.watch(authControllerProvider).effectiveRole;
    final locked =
        snap.isEmergencyLatched ||
        snap.reportedState.safetyLock.toUpperCase() != 'NONE';
    final canRunHw =
        role.canControl && snap.isLive && !locked && !demo.sequenceRunning;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = demo.sequenceRunning ? AppColors.cyan : AppColors.running;

    const steps = [
      (1, 'Mix', '12s', Icons.blender_rounded),
      (2, 'Gas', '8s', Icons.air_rounded),
      (3, 'Pump', '12s', Icons.water_drop_rounded),
      (4, 'Bio', '12s', Icons.science_rounded),
      (5, 'Heat', '10s', Icons.thermostat_rounded),
    ];

    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: isDark
              ? [
                  accent.withValues(alpha: 0.13),
                  AppColors.darkCard,
                  AppColors.darkSurface,
                ]
              : [
                  accent.withValues(alpha: 0.08),
                  AppColors.lightCard,
                  AppColors.lightCardSubtle,
                ],
        ),
        borderRadius: BorderRadius.circular(AppSpacing.radius),
        border: Border.all(
          color: demo.sequenceRunning
              ? accent.withValues(alpha: 0.65)
              : (isDark ? AppColors.darkBorder : AppColors.lightBorder),
          width: demo.sequenceRunning ? 1.4 : 1,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(9),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: accent.withValues(alpha: 0.35)),
                  ),
                  child: Icon(
                    demo.sequenceRunning
                        ? Icons.timelapse_rounded
                        : Icons.play_lesson_rounded,
                    size: 19,
                    color: accent,
                  ),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '1-Min Auto Test',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w900,
                          fontSize: 15,
                        ),
                      ),
                      Text(
                        'Sequential 5-stage run • 2s safety pauses',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                StatusPill(
                  label: demo.sequenceRunning
                      ? _formatMmSs(demo.totalSecondsLeft)
                      : '1:00',
                  color: demo.sequenceRunning ? AppColors.cyan : AppColors.gold,
                  icon: Icons.timer_outlined,
                  compact: true,
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final (num, shortName, durLabel, icon) in steps)
                  _StepChip(
                    stepNumber: num,
                    label: shortName,
                    durationLabel: demo.sequenceRunning &&
                            demo.currentStep == num &&
                            !demo.inPause
                        ? '${demo.stepSecondsLeft}s'
                        : durLabel,
                    icon: icon,
                    isActive: demo.sequenceRunning && demo.currentStep == num,
                    isDone: demo.sequenceRunning && demo.currentStep > num,
                    isPaused: demo.sequenceRunning &&
                        demo.currentStep == num &&
                        demo.inPause,
                  ),
              ],
            ),
            if (demo.sequenceRunning) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: LinearProgressIndicator(
                        minHeight: 7,
                        value: demo.progress,
                        color: demo.inPause ? AppColors.warning : AppColors.cyan,
                        backgroundColor:
                            isDark ? AppColors.darkBg : AppColors.lightBorder,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '${(demo.progress * 100).round()}%',
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      color: AppColors.cyan,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                demo.stepLabel,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: demo.inPause ? AppColors.warning : AppColors.cyan,
                ),
              ),
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  key: const Key('demo_start_sequence_button'),
                  onPressed:
                      canRunHw ? () => ctrl.startHardwareSequence() : null,
                  icon: const Icon(Icons.play_arrow_rounded, size: 18),
                  label: const Text('Start 1-Min Test'),
                ),
                OutlinedButton.icon(
                  key: const Key('demo_stop_sequence_button'),
                  onPressed: demo.sequenceRunning
                      ? () => ctrl.stopHardwareSequence()
                      : null,
                  icon: const Icon(Icons.stop_rounded, size: 18),
                  label: const Text('Stop'),
                ),
              ],
            ),
            if (demo.sequenceError != null) ...[
              const SizedBox(height: 8),
              Text(
                demo.sequenceError!,
                style: const TextStyle(
                  fontSize: 11.5,
                  color: AppColors.emergency,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ] else if (!demo.simActive && demo.sequenceMessage != null) ...[
              const SizedBox(height: 8),
              Text(
                demo.sequenceMessage!,
                style: const TextStyle(
                  fontSize: 11.5,
                  color: AppColors.running,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Separate opt-in card for clearly labeled `DEMO / SIMULATION` live graph preview.
class SensorSimulationCard extends ConsumerWidget {
  const SensorSimulationCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final demo = ref.watch(demoControllerProvider);
    final ctrl = ref.read(demoControllerProvider.notifier);

    return SectionCard(
      borderColor: demo.simActive
          ? AppColors.warning.withValues(alpha: 0.65)
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(
            title: 'Sensor Simulation Preview',
            subtitle: 'Preview dummy curves in Monitor only (no Firebase write)',
            icon: Icons.science_rounded,
            accent: AppColors.warning,
            trailing: demo.simActive
                ? StatusPill(
                    label: _formatMmSs(demo.simSecondsLeft),
                    color: AppColors.warning,
                    compact: true,
                  )
                : null,
          ),
          if (demo.simActive) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _MiniSimStat(
                  label: 'Gas',
                  value: '${demo.simGasRaw.round()} ADC',
                  color: AppColors.cyan,
                ),
                _MiniSimStat(
                  label: 'Temp',
                  value: '${demo.simTempC.toStringAsFixed(1)} °C',
                  color: AppColors.running,
                ),
                _MiniSimStat(
                  label: 'Hum',
                  value: '${demo.simHumidity.round()}%',
                  color: AppColors.info,
                ),
                _MiniSimStat(
                  label: 'NTU',
                  value: demo.simTurbidity.toStringAsFixed(1),
                  color: AppColors.warning,
                ),
              ],
            ),
          ],
          const SizedBox(height: 10),
          OutlinedButton.icon(
            key: const Key('demo_toggle_sim_button'),
            style: demo.simActive
                ? OutlinedButton.styleFrom(
                    foregroundColor: AppColors.warning,
                    side: const BorderSide(color: AppColors.warning),
                  )
                : null,
            onPressed: () {
              if (demo.simActive) {
                ctrl.stopSimulationDemo(reason: 'Sensor simulation stopped.');
              } else {
                ctrl.startSimulationDemo();
              }
            },
            icon: Icon(
              demo.simActive
                  ? Icons.stop_circle_outlined
                  : Icons.science_outlined,
              size: 18,
            ),
            label: Text(
              demo.simActive ? 'Stop Simulation' : 'Start Simulation',
            ),
          ),
        ],
      ),
    );
  }
}

class _StepChip extends StatelessWidget {
  final int stepNumber;
  final String label;
  final String durationLabel;
  final IconData icon;
  final bool isActive;
  final bool isDone;
  final bool isPaused;

  const _StepChip({
    required this.stepNumber,
    required this.label,
    required this.durationLabel,
    required this.icon,
    required this.isActive,
    required this.isDone,
    required this.isPaused,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final color = isDone
        ? AppColors.running
        : (isActive
              ? (isPaused ? AppColors.warning : AppColors.cyan)
              : (isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted));
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: isActive || isDone
            ? color.withValues(alpha: isActive ? 0.22 : 0.14)
            : (isDark ? AppColors.darkBg : AppColors.lightCardSubtle),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isActive
              ? color
              : (isDone
                    ? color.withValues(alpha: 0.45)
                    : (isDark ? AppColors.darkBorder : AppColors.lightBorder)),
          width: isActive ? 1.4 : 1,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            isDone ? Icons.check_circle_rounded : icon,
            size: 13,
            color: color,
          ),
          const SizedBox(width: 4),
          Text(
            'S$stepNumber $label',
            style: TextStyle(
              fontSize: 11,
              fontWeight: isActive ? FontWeight.w800 : FontWeight.w700,
              color: color,
            ),
          ),
          const SizedBox(width: 4),
          Text(
            durationLabel,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w600,
              color: color.withValues(alpha: 0.85),
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniSimStat extends StatelessWidget {
  final String label;
  final String value;
  final Color color;

  const _MiniSimStat({
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Text(
        '$label: $value',
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w800,
          color: color,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}
